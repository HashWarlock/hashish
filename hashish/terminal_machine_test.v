module hashish

import encoding.binary

fn test_machine_reader_public_contract() ! {
	principal := 'sha256:' + 'a'.repeat(64)
	scope := '33333333-3333-4333-8333-333333333333'
	host := vroom_kept_host(VroomKeptConfig{
		product:   'catalog'
		workspace: scope
		machine:   'device'
		exchange:  fn [scope] (request []u8) ![]u8 {
			assert request[4] == 1
			list := request[13..].bytestr().contains('"ptyList"')
			if list {
				assert request[13..].bytestr().contains('pi.terminals.kept:' + scope)
			}
			reply := if list { '{"terminals":[]}' } else { '{"protocol":1,"features":["keptPty"]}' }
			mut frame := binary.big_endian_get_u32(u32(9 + reply.len))
			frame << u8(2)
			frame << request[5..9]
			frame << binary.big_endian_get_u32(u32(reply.len))
			frame << reply.bytes()
			return frame
		}
		authorize: fn [principal, scope] (q VroomKeptCheck) VroomKeptGrant {
			assert q.workspace == scope && q.machine == 'device' && q.product == 'catalog'
			return VroomKeptGrant{true, true, q.principal == principal, false, 1, 9007199254740991}
		}
		live:      fn (_ string) !bool { return false }
		name:      fn (_ string, _ string) !string { return '' }
	}, [])!
	if _ := host.follow('sha256:' + 'b'.repeat(64)) {
		assert false
	}
	reader := host.follow(principal)!
	t := vroom_terminal_messages('en', [])!
	initial := reader.poll(t)!
	assert initial.kind == 'replace' && initial.rows.len == 0
	assert reader.poll(t)!.kind == 'unchanged'
	assert reader.next_read()! == initial.next_ms
	if _ := reader.ask('missing', t) {
		assert false
	}
	host.stop()
	if _ := reader.poll(t) {
		assert false
	}
	reader.detach()
	println('PASS Vroom public machine subscription, workspace, permissions and shutdown')
}
