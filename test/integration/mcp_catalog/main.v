module main

// Two private, read-only fixture servers. Only the test parent chooses ports.
// Every other part of each endpoint is fixed here in trusted V code.
import hashish
import json2
import net.http
import os
import time

fn local_server(id string, port string) !hashish.VroomMcpServer {
	if port.int() !in 1 .. 65536 || port.int().str() != port { return error('Invalid port') }
	return hashish.VroomMcpServer{
		id:       id
		name:     id
		alias:    'Product API'
		exchange: fn [port] (wire string) !string {
			mut headers := http.new_header(key: .content_type, value: 'application/json')
			headers.add(.accept, 'application/json, text/event-stream')
			headers.add_custom('MCP-Protocol-Version', '2025-11-25')!
			request := http.Request{
				method:                       .post
				url:                          'http://127.0.0.1:' + port + '/mcp'
				header:                       headers
				data:                         wire
				allow_redirect:               false
				max_retries:                  0
				disable_connection_reuse:     true
				write_timeout:                5 * time.second
				read_timeout:                 5 * time.second
				stop_receiving_limit:         270336
				stop_copying_limit:           262145
				max_total_decompressed_bytes: 262144
			}
			response := request.do()!
			if response.status_code !in [200, 202] { return error('Peer rejected request') }
			return response.body
		}
	}
}

fn check(condition bool) ! {
	if !condition { return error('Catalog test failed') }
}

fn reader(catalog hashish.VroomMcpCatalog) hashish.VroomTurnTool {
	return hashish.VroomTurnTool{
		name:        'read'
		version:     1
		replay_safe: true
		sequential:  true
		accept:      fn (value json2.Any) bool {
			row := value.as_map()
			name := row['name'] or { return false }
			return row.len == 2 && name.str() in ['mcp__Product_API__lookup',
				'mcp__Product_API__release']
				&& (row['revision'] or { return false }).str().len == 36
		}
		execute:     fn [catalog] (_ string, value json2.Any) !json2.Any {
			args := value.as_map()
			answer := catalog.call(args['revision']!.str(), args['name']!.str(), '{"product":"Billing"}')!
			check(!answer.as_map()['isError']!.bool() && !hashish.compact(answer).contains('private'))!
			text := answer.as_map()['output']!.as_array()[0].as_map()['text']!.str()
			return {
				'text': json2.Any(text)
			}
		}
	}
}

fn review(catalog hashish.VroomMcpCatalog) hashish.VroomTurnHost {
	return hashish.VroomTurnHost{
		model:      'review'
		version:    1
		sequential: true
		authorize:  fn (kind string, target string) bool {
			return (kind == 'model' && target == 'review') || (kind == 'tool' && target == 'read')
		}
		generate:   fn [catalog] (request json2.Any) !json2.Any {
			last := request.as_map()['messages']!.as_array().last().as_map()
			if last['role']!.str() == 'toolResult' {
				return {
					'answer': last['content']!.as_array()[0].as_map()['text']!
				}
			}
			target := last['content']!.str()
			snapshot := catalog.refresh()!.as_map()
			ticket := snapshot['revision']!.str()
			found := catalog.search(ticket, 'mcp__Product_API__' + target, 8)!
			names := found.as_map()['details']!.as_map()['loaded']!.as_array()
			wanted := 'mcp__Product_API__' + target
			check(names.any(it.str() == wanted))!
			return {
				'calls': json2.Any([json2.Any({
					'id':        json2.Any(target)
					'name':      'read'
					'arguments': {
						'name':     json2.Any(wanted)
						'revision': ticket
					}
				})])
			}
		}
	}
}

fn turn(s hashish.VroomTurns, key string, expected string) ! {
	s.submit(key, key, 'reject')!
	for phase in ['model', 'read', 'answer'] {
		s.step() or { return error(key + ' failed at ' + phase) }
	}
	answer := s.answer(key)!
	message := answer.as_map()['model']!.as_array()[0]
	text := message.as_map()['content']!.as_array()[0].as_map()['text']!.str()
	check(text == expected)!
	println(text)
}

struct Access {
mut:
	release bool
}

fn run() ! {
	check(os.args.len == 4)!
	principal := 'sha256:' + 'a'.repeat(64)
	mut access := &Access{}
	catalog := hashish.open_vroom_mcp(principal, [local_server('billing', os.args[1])!,
		local_server('gateway', os.args[2])!], fn [principal, mut access] (who string, id string, raw string) bool {
		return who == principal && id in ['billing', 'gateway'] && (raw in ['', 'lookup', 'a-b',
			'a_b']
			|| (id == 'gateway' && raw == 'release' && access.release))
	})!
	defer { catalog.close() }
	first := catalog.refresh()!.as_map()
	second := catalog.refresh()!.as_map()
	check(hashish.compact(first) == hashish.compact(second))!
	ticket := first['revision']!.str()
	rows := first['tools']!.as_array()
	check(rows.len == 4 && !hashish.compact(first).contains('blocked'))!
	println(hashish.compact(first['tools']!))
	earlier := rows.filter((it.as_map()['description'] or { json2.Any('') }) == json2.Any('Verify a component'))
	check(earlier.len == 1)!
	billing := earlier[0].as_map()['name']!.str()
	worker_script(catalog, os.args[3], principal, ticket, billing)!
	value := catalog.call(ticket, billing, '{"id":7}')!
	check(value.as_map()['output']!.as_array()[0].as_map()['text']!.str() == 'Component ready')!
	session := hashish.open_vroom_turns(os.args[3], 'review', 'create', 'demo', review(catalog), [reader(catalog)])!
	defer { session.close() }
	turn(session, 'lookup', 'Billing in review')!
	// The gateway changed its catalog silently after the first read.
	// The old name must fail before the transport sees a second call.
	if _ := catalog.call(ticket, 'mcp__Product_API__lookup', '{"product":"Billing"}') {
		return error('Withdrawn tool executed')
	}
	limited := catalog.refresh()!.as_map()
	check(limited['tools']!.as_array().len == 3 && !hashish.compact(limited).contains('release'))!
	access.release = true
	turn(session, 'release', 'Billing approved')!
	catalog.close()
	// The two recorded answers remain readable after closing both peers.
	check(hashish.compact(session.answer('lookup')!).contains('Billing in review'))!
	check(hashish.compact(session.answer('release')!).contains('Billing approved'))!
}

fn main() {
	if os.args.len > 1 && os.args[1] == '--source' {
		source_probe() or { eprintln('Source probe failed'); exit(1) }
		println('checked')
		return
	}
	if os.args.len > 1 && os.args[1] in ['--route', '--kept'] {
		route_probe() or { eprintln('Route probe failed'); exit(1) }
		println('checked')
		return
	}
	if os.args.len > 1 && os.args[1] == '--settings' {
		settings_probe() or {
			eprintln('Settings fixture failed')
			exit(1)
		}
		return
	}
	if os.args.len > 1 && os.args[1] == '--oauth' {
		oauth_probe() or {
			eprintln('MCP OAuth check failed')
			exit(1)
		}
		println('Checked OAuth')
		return
	}
	if os.args.len > 1 && os.args[1] == '--workspace' {
		login_probe() or {
			eprintln('Workspace account probe failed')
			exit(1)
		}
		return
	}
	if os.args.len > 1 && os.args[1] == '--file-view' {
		file_view_probe() or { eprintln('File status probe failed'); exit(1) }
		return
	}
	if os.args.len > 1 && os.args[1] == '--files' {
		file_probe() or {
			eprintln('File peer probe failed')
			exit(1)
		}
		return
	}
	if os.args.len > 1 && os.args[1] == '--peers' {
		transport_probe() or {
			eprintln('Transport probe failed')
			exit(1)
		}
		return
	}
	run() or {
		eprintln(err.msg())
		exit(1)
	}
}
