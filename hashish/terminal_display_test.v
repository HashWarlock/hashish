module hashish

fn test_vroom_terminal_display() ! {
	mut pane := VroomTerminalPane{}
	pane.visit_terminal('build')!
	visit := pane.screen_visit()!
	windows := [VroomToolWindow{ terminal: 'build', number: 1 }]
	screens := [VroomPaneScreen{ terminal: 'build', title: 'Build', output_at: 12 }]
	info := pane.observe_screens(visit, 1, windows, screens, 100)!
	assert info.shown == 'build' && info.titles['build'] == 'Build'
	view := pane.bind_display(visit, info.shown)!
	area := VroomScreenBox{ width: 400, height: 320 }
	assert vroom_screen_grid(area)!.cols == 50
	update := VroomScreenFrame{
		sequence: 1
		full:     true
		cols:     3
		rows:     1
		box:      area
		changed:  [VroomScreenRow{
			cells: [VroomScreenCell{ text: 'V' }, VroomScreenCell{ text: '<' },
				VroomScreenCell{ text: '&' }]
		}]
		cursor:   VroomScreenCursor{ visible: true, x: 1 }
	}
	result := view.draw(update, 100)!
	assert result.patches.len == 1 && result.left == 8
	assert result.patches[0].spans.len == 1 && result.patches[0].spans[0].text == 'V<&'
	assert result.stream == view.stream() && result.base == 0
	assert view.text_at(1, 1) && view.copy_text(0, 0, 0, -1)! == 'V<&'
	view.selection(105, true)!
	assert !view.ready(107)!
	pane.visit_terminal('build')!
	assert !view.live() && !view.text_at(1, 1)
	if _ := view.copy_text(0, 0, 0, -1) {
		assert false
	}
	if _ := pane.observe_screens(visit, 2, windows, screens, 200) {
		assert false
	}
	next := pane.screen_visit()!
	pane.observe_screens(next, 1, windows, screens, 201)!
	fresh := pane.bind_display(next, 'build')!
	fresh.draw(update, 202)!
	pane.retire()
	assert !fresh.live()
	println('PASS public Vroom screen, literal output, selection, revisits and retirement')
}

fn test_vroom_terminal_view_actions() ! {
	words := vroom_terminal_messages('en-US', [])!
	card := words.card(VroomCardCall{
		tool:    'open'
		args:    '{"name":"Build"}'
		details: '{"terminal":"dev","window":3}'
	}, true)!
	assert card.label == 'Open Terminal 3'
	mut p := VroomTerminalPane{}
	p.visit_terminal(card.terminal)!
	v := p.screen_visit()!
	side := VroomTerminalSide{
		held:     true
		machine:  'dev'
		folder:   '/project'
		machines: [VroomTerminalAccess{ machine: 'dev', access: 'use' }]
		epoch:    1
	}
	assert p.side_commands(v, side, words)![1].key == 'mod+shift+t'
	start := p.start_side(v, side, 'dark')!
	assert p.finish_side(start, side, true, 'build')!.terminal == 'build'
	mut settings := VroomKeptPanel{}
	snapshot := VroomKeptSnapshot{
		machine:  'dev'
		epoch:    1
		editable: true
		programs: [VroomKeptProgram{ id: 'r1', name: 'Build', session: 'session' }]
	}
	settings.ask_kept(snapshot, 'r1')!
	view := settings.kept_view(snapshot, words)!
	assert view.items[0].session == '' && view.title == 'Kill Build?'
	settings.cancel_kept()
	if _ := settings.confirm_kept(view.ticket, snapshot) {
		assert false
	}
	println('PASS public Vroom card, side command, undisclosed session and cancellation')
}
