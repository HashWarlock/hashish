module main

// Synthetic keystrokes and recording adapters. No clipboard or browser
// is used. A real host displays each prompt and takes keys from its TTY.
import encoding.binary
import hashish
import json2
import os
import rand
import time

fn demo(root string) ! {
	path := os.join_path(root, 'review.txt')
	os.write_file(path, 'hold')!
	events := chan string{cap: 16}
	host := hashish.VroomActionHost{
		principal: 'sha256:' + '1'.repeat(64)
		product:   'billing'
		room:      '3b385249-9a25-411b-bd4d-2bfa341756bc'
		root:      root
		authorize: fn [path] (_ string, _ string, _ string, kind string, value string) i64 {
			if (kind == 'open' && value == 'https://billing.example/review')
				|| (kind == 'copy' && value == 'Ready for review') || (kind == 'attach' && value == path) {
				return time.now().unix_milli() + 60000
			}
			return 0
		}
		display:   fn (_ string) ! {}
		post:      fn [events] (packet []u8) ! {
			n := int(binary.big_endian_u32_at(packet, 4))
			header := json2.decode[json2.Any](packet[8..8 + n].bytestr(), strict: true)!.as_map()
			match header['kind']!.str() {
				'refused' { events <- 'refused' }
				'reply' { events <- header['value']!.str() }
				'resize' {}
				else { return error('Unexpected attachment') }
			}
		}
		clipboard: fn [events] (text string) ! { events <- 'copy ' + text }
		opener:    fn [events] (url string) ! { events <- 'open ' + url }
	}
	session := hashish.new_vroom_actions(host)!
	defer { session.close() }
	for i, kind in ['copy', 'open', 'attach'] {
		value := ['Ready for review', 'https://billing.example/review', path][i]
		question := session.request(i + 1, kind, value)!
		if question.status != 'asking' { return error('Missing confirmation') }
		time.sleep(330 * time.millisecond)
		answer := session.key(question.ticket, if i == 1 { 'n' } else { 'y' })!
		if i == 2 {
			os.rename(path, path + '.saved')!
			os.write_file(path, 'ship')!
		}
		if answer.status == 'ready' { session.dispatch(answer.ticket)! }
	}
	if events.len != 4 { return error('Wrong number of effects') }
	for expected in ['copy Ready for review', 'true', 'false', 'refused'] {
		actual := <-events
		if actual != expected { return error('Unexpected action') }
	}
	println('Billing  |  Review text copied')
	println('Billing  |  Link declined')
	println('Billing  |  Changed attachment blocked')
}

fn main() {
	root := os.join_path(os.temp_dir(), 'vroom-actions-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	demo(os.real_path(root)) or { panic(err) }
}
