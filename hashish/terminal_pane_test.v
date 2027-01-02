module hashish

fn test_public_pane_refuses_stale_and_read_only_input() ! {
	room := '3b385249-9a25-411b-bd4d-2bfa341756bc'
	id := '5711508b-ea4b-4cee-a639-36ac79701307'
	text := vroom_terminal_messages('en', [])!
	principal := 'sha256:' + 'f'.repeat(64)
	shell := vroom_terminal_shell(principal, 'billing', room, text)!
	defer { shell.retire() }
	program := new_vroom_terminal(
		product:   'billing'
		room:      room
		terminal:  id
		authorize: fn [principal] (t VroomTerminalTarget) VroomTerminalGrant {
			return VroomTerminalGrant{ read: t.principal == principal, expires: 9007199254740991 }
		}
		apply:     fn (_ VroomTerminalStep) ![]u8 { return []u8{} }
		snapshot:  fn () ![]u8 { return 'ready'.bytes() }
		write:     fn (_ []u8) ! {
			assert false
		}
		resize:    fn (_ int, _ int) ! {
			assert false
		}
		finish:    fn (_ bool) {}
	)!
	defer { program.close() }
	program.connect(0, 0, 80, 24)!
	rows := [VroomToolWindow{ terminal: id, number: 1, machine: 'machine' }]
	first := VroomPaneSnapshot{ sequence: 1, route: 'missing', windows: rows }
	assert shell.update(first)!.state == 'failed'
	second := shell.update(VroomPaneSnapshot{
		...first
		sequence: 2
		machines: [VroomTerminalAccess{ machine: 'machine', access: 'read' }]
	})!
	assert second.note == text.text('noTerminal')! && second.shown == id
	assert second.watching == text.text('watching')! && !second.input
	shell.attach(second.stream, program)!
	assert shell.read(second.stream)!.events.first().data.bytestr() == 'ready'
	assert shell.view()!.state == 'connected'
	event := VroomTerminalEvent{ kind: 'keydown', key: 'k', code: 'KeyK', ctrl: true, command: true }
	assert vroom_terminal_keeps(event)
	assert shell.input(second.stream, event)!.sent == 0
	assert !shell.resize(second.stream, 160, 46)!
	assert shell.update(VroomPaneSnapshot{ ...first, sequence: 3 })!.stream == ''
	if _ := shell.read(second.stream) {
		assert false
	}
	println('PASS public terminal pane recovery, watcher access and retirement')
}
