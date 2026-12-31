module hashish

fn test_public_terminal_palette() ! {
	fg := vroom_terminal_color('rgb(246 246 246)')
	bg := vroom_terminal_color('rgb(20, 26, 23)')
	assert fg == 0xf6f6f6 && bg == 0x141a17
	colors := vroom_terminal_palette(fg, bg)!
	assert colors.scheme == 'dark' && colors.selection == 0x1e313b
	assert colors.foreground == fg && colors.ansi[1] == 0xec656b
	if _ := vroom_terminal_palette(-1, bg) {
		assert false
	}
	mut pane := VroomTerminalPane{}
	pane.visit_terminal('app')!
	visit := pane.screen_visit()!
	pane.observe_screens(visit, 1, [VroomToolWindow{ terminal: 'app' }], [], 0)!
	view := pane.bind_display(visit, 'app')!
	reply := view.theme(view.stream(), 1, 'rgb(246 246 246)', 'rgb(20 26 23)')!
	assert reply.palette.ansi == colors.ansi && reply.version == 1
	pane.retire()
	if _ := view.theme(view.stream(), 2, 'rgb(1 2 3)', 'rgb(20 26 23)') {
		assert false
	}
	println('PASS public Vroom palette and stream retirement')
}
