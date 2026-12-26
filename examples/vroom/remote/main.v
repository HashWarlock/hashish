// Read one Vroom page through the signed-in map's opt-in loopback relay.
// Print only counts and revisions. No URL or bearer key in argv or logs.
module main

import json2
import net.http
import os
import rand
import time

struct Reader {
	origin string
	map_key string
mut:
	key string
	sequence int
}

fn valid_key(text string) bool {
	return text.len == 64 && text.bytes().all(it.is_hex_digit()) && text == text.to_lower()
}

fn reader(url string) !Reader {
	prefix := 'http://127.0.0.1:'
	if !url.starts_with(prefix) { return error('Local map URL required') }
	port, key := url[prefix.len..].split_once('/#') or { return error('Missing map key') }
	if port.len == 0 || port.len > 5 || port[0] == `0` || !port.bytes().all(it.is_digit())
		|| port.int() > 65535 || !valid_key(key) { return error('Invalid map URL') }
	return Reader{origin: prefix + port, map_key: key}
}

fn (mut r Reader) exchange(frames string, closing bool) ![]json2.Any {
	mut headers := {
		'Origin': r.origin
		'Content-Type': 'application/json'
		'X-Hashish-Map': r.map_key
	}
	if r.key != '' { headers['X-Hashish-Link'] = r.key }
	request := http.Request{
		method: .post
		url: r.origin + '/link'
		header: http.new_custom_header_from_map(headers)!
		data: '{"sequence":' + r.sequence.str() + ',"frames":[' + frames + ']}'
		allow_redirect: false
		max_retries: 0
		disable_connection_reuse: true
		stop_receiving_limit: 5 * 1024 * 1024
		max_total_decompressed_bytes: 5 * 1024 * 1024
	}
	response := request.do()!
	if response.status_code != 200 { return error('Link denied') }
	result := json2.decode[map[string]json2.Any](response.body)!
	if result['next']!.int() != r.sequence + 1 || result['closed']!.bool() != closing {
		return error('Link out of sequence')
	}
	if r.sequence == 0 {
		r.key = result['link']!.str()
		if !valid_key(r.key) { return error('Invalid link key') }
	}
	r.sequence++
	return result['frames']!.as_array()
}

fn read_page(args []string) ! {
	if args.len != 3 { return error('Expected product and room') }
	product := args[1]
	room := args[2]
	if product.len == 0 || product.len > 256 || room.len != 36 { return error('Invalid address') }
	url := if os.is_atty(0) > 0 {
		os.input_password('Paste the private map URL and press Enter  ')!
	} else {
		os.get_raw_line().trim_right('\r\n')
	}
	mut client := reader(url)!
	address := json2.encode({'product':product, 'room':room})
	mut pending := '["h",5,"' + rand.uuid_v4() + '",1],["H",1,"hashish.vroom.watch",2,'
		+ '"1f2270ae50d2c9df",[0,{"since":0}],["hashish",' + address + ']]'
	clock := time.new_stopwatch()
	mut greeted := false
	mut through := 0
	mut revision := 0
	for clock.elapsed() < 30 * time.second {
		events := client.exchange(pending, false)!
		mut commands := []string{}
		for event in events {
			f := event.as_array()
			if f.len == 0 { return error('Missing frame') }
			match f[0].str() {
				'h' {
					if greeted || f.len != 4 || f[1].int() != 5 || f[3].int() < 1 {
						return error('Unexpected greeting')
					}
					greeted = true
				}
				'b' {
					if !greeted || through != 0 || f.len != 2 { return error('Unexpected binding') }
					records := f[1].as_array()
					if records.len != 1 { return error('Unexpected batch') }
					record := records[0].as_array()
					if record.len != 3 || record[0].int() != 1 || record[2].as_array().len != 1 {
						return error('Unexpected hold')
					}
					member := record[2].as_array()[0].as_array()
					if member.len != 2 || member[0].int() != 0 { return error('Unexpected member') }
					part := member[1].as_array()
					if part.len != 2 || part[0].int() != 0 { return error('Expected a plain page') }
					page := part[1].as_map()
					entries := page['entries']!.as_array()
					if page['id']!.str() != room || page['product']!.str() != product
						|| page['since']!.int() != 0 || entries.len < 1 || entries.len > 16
						|| page['revision']!.int() != entries.len { return error('Page mismatch') }
					for i, entry in entries {
						if entry.as_map()['revision']!.int() != i + 1 { return error('Missing revision') }
					}
					through = entries.len
					commands << '["c",1,1,0]'
				}
				'r' {
					if through == 0 || revision != 0 || f.len != 3 || f[1].int() != 1 {
						return error('Unexpected result')
					}
					part := f[2].as_array()
					if part.len != 2 || part[0].int() != 0 || part[1].int() < through {
						return error('Invalid revision')
					}
					revision = part[1].int()
				}
				'p' { commands << '["P"]' }
				else { return error('Unexpected frame') }
			}
		}
		if revision > 0 {
			client.exchange('["a"],["R",1]', true)!
			println('First page  |  ' + through.str() + ' entries')
			println('Current revision  |  ' + revision.str())
			println('Link released')
			return
		}
		pending = commands.join(',')
		if pending == '' { time.sleep(200 * time.millisecond) }
	}
	return error('Link timeout')
}

fn main() {
	read_page(os.args) or {
		eprintln('Could not read the Vroom. Check the private map URL, product, room and access.')
		exit(1)
	}
}
