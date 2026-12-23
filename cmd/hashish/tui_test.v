module main

import term.ui

fn test_terminal_keys_handle_case_and_modifiers() {
	for code, key in {
		ui.KeyCode.up:        'up'
		ui.KeyCode.down:      'down'
		ui.KeyCode.left:      'left'
		ui.KeyCode.right:     'right'
		ui.KeyCode.page_up:   'pageup'
		ui.KeyCode.page_down: 'pagedown'
		ui.KeyCode.enter:     'enter'
		ui.KeyCode.escape:    'escape'
		ui.KeyCode.backspace: 'escape'
		ui.KeyCode.home:      'home'
		ui.KeyCode.end:       'end'
		ui.KeyCode.q:         'q'
		ui.KeyCode.r:         'r'
		ui.KeyCode.h:         'left'
		ui.KeyCode.j:         'down'
		ui.KeyCode.k:         'up'
		ui.KeyCode.l:         'right'
	} {
		assert terminal_key(&ui.Event{ typ: .key_down, code: code }) == key
		assert terminal_key(&ui.Event{ typ: .key_up, code: code }) == ''
		assert terminal_key(&ui.Event{ typ: .key_down, code: code, modifiers: .alt }) == ''
		assert terminal_key(&ui.Event{ typ: .key_down, code: code, modifiers: .ctrl }) == ''
	}
	assert terminal_key(&ui.Event{ typ: .key_down, code: .c, modifiers: .ctrl }) == 'ctrl+c'
	assert terminal_key(&ui.Event{ typ: .key_down, code: .q, modifiers: .shift }) == 'q'
	assert terminal_key(&ui.Event{ typ: .key_down, code: .r, modifiers: .shift }) == 'r'
	assert terminal_key(&ui.Event{ typ: .resized }) == ''
}
