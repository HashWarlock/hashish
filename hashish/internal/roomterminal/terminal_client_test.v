module roomterminal

import encoding.binary
import encoding.hex
import hashish.internal.chord
import json2

struct ClientEvent {
	kind string
	data string
	x    int
	y    int
}

struct ClientTrace {
	events []ClientEvent
	code   int
	posts  []string
	writes []string
	modes  []bool
}

struct ClientReference {
	revision string
	traces   []ClientTrace
}

struct ClientLog {
mut:
	now     i64 = 1000
	mono    i64
	expires i64 = 9000
	key     string
	opened  int
	closed  int
	writes  []string
	posts   []string
	modes   []bool
	fail    string
}

fn client_fixture(mut p ClientLog) !TerminalClient {
	host := ClientHost{
		terminal:   '5711508b-ea4b-4cee-a639-36ac79701307'
		actions:    ActionHost{
			principal: 'sha256:' + '1'.repeat(64)
			product:   'billing'
			room:      '3b385249-9a25-411b-bd4d-2bfa341756bc'
			authorize: fn [mut p] (_ string, product string, _ string, k string, t string) i64 {
				assert product == 'billing'
				if (k == 'terminal' && t == '5711508b-ea4b-4cee-a639-36ac79701307')
					|| (k == 'copy' && t == 'sample') {
					return p.expires
				}
				return 0
			}
			display:   fn [mut p] (data string) ! {
				p.writes << data.bytes().hex()
				if p.fail == 'display' { return error('private output') }
			}
			post:      fn [mut p] (data []u8) ! {
				if p.fail == 'post' { return error('private pipe') }
				size := int(binary.big_endian_u32_at(data, 4))
				m := json2.decode[json2.Any](data[8..8 + size].bytestr(), strict: true)!.as_map()
				kind := m['kind']!.str()
				match kind {
					'input' { p.posts << 'input/' + data[8 + size..].hex() }
					'resize' { p.posts << 'resize/' + m['columns']!.str() + '/' + m['rows']!.str() }
					else { p.posts << kind }
				}
			}
			clipboard: fn [mut p] (data string) ! { p.key = data }
			opener:    fn (_ string) ! { return error('No opener') }
		}
		connect:    fn [mut p] () ! {
			p.opened++
			if p.fail == 'connect' { return error('private connection') }
			if p.fail == 'revoked_after_connect' { p.expires = 0 }
		}
		disconnect: fn [mut p] () { p.closed++ }
		raw:        fn [mut p] (enable bool) ! {
			if enable && p.fail == 'raw' { return error('private console') }
			p.modes << enable
			if enable && p.fail == 'revoked_after_raw' { p.expires = 0 }
			if !enable && p.fail == 'restore' { return error('private restore') }
		}
	}
	return start_client(host, 0, 0, fn [mut p] () i64 { return p.now }, fn [mut p] () i64 {
		return p.mono
	})!
}

fn client_packet(header string, bytes []u8) []u8 {
	mut frame := []u8{len: 8}
	binary.big_endian_put_u32(mut frame, u32(header.len + bytes.len + 4))
	binary.big_endian_put_u32_at(mut frame, u32(header.len), 4)
	frame << header.bytes()
	frame << bytes
	return frame
}

fn test_client_frames_input_resize_and_shutdown_match_pinned_launcher() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/client.json').to_string()
	fixture := json2.decode[ClientReference](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.traces.len == 3
	for trace in fixture.traces {
		mut p := &ClientLog{}
		s := client_fixture(mut p)!
		for e in trace.events {
			data := hex.decode(e.data)!
			match e.kind {
				'input' {
					p.mono = e.x
					s.input(data.bytestr())!
				}
				'resize' { s.resize(e.x, e.y)! }
				'write', 'exit' {
					packet := client_packet('{"kind":"${e.kind}","code":${e.x}}', data)
					for b in packet { s.receive([b])! }
				}
				'stop' { s.stop() }
				else {
					assert false
				}
			}
		}
		assert s.exited()? == trace.code
		assert s.stop() == trace.code && s.stop() == trace.code
		assert p.opened == 1 && p.closed == 1
		assert p.modes == trace.modes
		assert p.writes == trace.writes
		assert p.posts == trace.posts
	}
}

fn test_client_keeps_consent_input_local_and_rechecks_expiry() ! {
	mut p := &ClientLog{}
	s := client_fixture(mut p)!
	request := client_packet('{"kind":"request","id":1,"request":{"kind":"copy","text":"sample"}}', [])
	s.receive(request)!
	p.mono = 299
	s.input('y')!
	assert p.posts == ['resize/80/24'] && p.key == ''
	p.mono = 300
	s.input('y')!
	assert p.key == 'sample' && p.posts.last() == 'reply'
	assert !p.posts.any(it.starts_with('input/'))
	p.now = p.expires
	s.tick() or { assert err.msg() == terminal_unavailable }
	assert s.stop() == 1 && p.closed == 1 && p.modes == [true, false]
	assert p.writes.last() == chord.prompt_reset.bytes().hex()
}

fn test_client_undoes_partial_launch_and_never_sends_on_a_lost_grant() {
	for failure in ['revoked_after_connect', 'raw', 'revoked_after_raw', 'post'] {
		mut p := &ClientLog{ fail: failure }
		if _ := client_fixture(mut p) {
			assert false
		} else {
			assert err.msg() == terminal_unavailable
		}
		assert p.opened == 1 && p.closed == 1 && p.posts.len == 0
		if failure in ['revoked_after_raw', 'post'] {
			assert p.writes == [chord.prompt_reset.bytes().hex()]
			assert p.modes == [true, false]
		} else {
			assert p.writes.len == 0 && p.modes.len == 0
		}
	}
}

fn test_client_restores_after_loss_and_invalid_peer_data() ! {
	for reason in ['denied', 'connect', 'display', 'post', 'revoke', 'rollback', 'length', 'socket',
		'restore', 'oversize', 'later'] {
		mut p := &ClientLog{}
		if reason in ['denied', 'connect'] {
			p.fail = reason
			if reason == 'denied' { p.expires = p.now }
			if _ := client_fixture(mut p) {
				assert false
			}
			assert p.modes.len == 0 && p.closed == int(reason == 'connect')
			continue
		}
		s := client_fixture(mut p)!
		p.fail = reason
		match reason {
			'restore' {
				assert s.stop() == 1
			}
			'display' {
				s.receive(client_packet('{"kind":"write"}', 'hello'.bytes())) or { assert err.msg() == terminal_unavailable }
			}
			'length' { s.receive([u8(0), 0, 0, 0]) or { assert err.msg() == terminal_unavailable } }
			'socket' {
				s.receive(client_packet('{"kind":"socket_open","socket":1}', [])) or { assert err.msg() == terminal_unavailable }
			}
			'oversize' { s.resize(10000, 20) or { assert err.msg() == terminal_unavailable } }
			'later' {
				mut bytes := client_packet('{"kind":"exit","code":0}', [])
				bytes << client_packet('{"kind":"write"}', 'late'.bytes())
				s.receive(bytes)!
			}
			else {
				if reason == 'revoke' { p.expires = 0 }
				if reason == 'rollback' { p.now-- }
				s.input('data') or { assert err.msg() == terminal_unavailable }
			}
		}
		assert s.exited()? == int(reason != 'later')
		s.stop()
		assert p.modes == [true, false] && p.closed == 1
		assert p.writes.last() == chord.prompt_reset.bytes().hex()
		assert p.writes.len == 1 + int(reason == 'display')
		assert p.posts.len == 1
	}
}
