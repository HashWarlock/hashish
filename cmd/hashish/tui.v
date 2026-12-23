module main

import hashish
import os
import term
import term.ui
import time

fn terminal_key(event &ui.Event) string {
	if event.typ != .key_down { return '' }
	if event.modifiers.has(.ctrl) && event.code == .c { return 'ctrl+c' }
	if event.modifiers.has(.ctrl) || event.modifiers.has(.alt) { return '' }
	if event.modifiers.has(.shift) && event.code !in [.q, .r, .j, .k, .h, .l] { return '' }
	return match event.code {
		.up, .k { 'up' }
		.down, .j { 'down' }
		.left, .h { 'left' }
		.right, .l { 'right' }
		.page_up { 'pageup' }
		.page_down { 'pagedown' }
		.home { 'home' }
		.end { 'end' }
		.enter { 'enter' }
		.escape, .backspace { 'escape' }
		.q { 'q' }
		.r { 'r' }
		else { '' }
	}
}

@[noreturn]
fn terminal_exit(status int) {
	// term.ui restores keyboard modes, cursor and the previous buffer at exit.
	print('\x1b[2J\x1b[H\x1b[0m\x1b[?25h')
	flush_stdout()
	if rex_enabled('vroom') {
		eprint(rex_status(true, if status == 1 { 'error' } else { 'done' }))
	}
	if status == 1 { eprintln('Vroom session closed. Check your connection and access.') }
	exit(status)
}

// Keep terminal I/O on the CLI side. No callback receives the identity,
// policy contents or credentials. The main loop reads at most one key per
// frame and checks the poll timer even while keys are being held.
fn terminal_loop(cmd Arguments) ! {
	if os.is_atty(0) <= 0 || os.is_atty(1) <= 0 || os.getenv('TERM') == 'dumb' {
		return error('Use an interactive terminal or run hashish vroom terminal for a snapshot.')
	}
	mut browser := hashish.open_terminal(cmd.root, cmd.values['policy'], cmd.args[1] or { '' }) or {
		return error('Cannot open Vroom. Check your sign-in, product and room access.')
	}
	choice := os.getenv('HASHISH_VROOM_LOCALE')
	if choice != '' {
		mut preferred := []string{}
		for name in ['LC_ALL', 'LC_MESSAGES', 'LANG'] {
			value := os.getenv(name)
			if value == '' { continue }
			preferred << value.all_before('.').all_before('@').replace('_', '-')
			break
		}
		browser.localize(if choice == 'system' { '' } else { choice }, preferred)!
	}
	color := os.getenv('NO_COLOR') == ''
	rgb := os.getenv('COLORTERM') in ['truecolor', '24bit']
	keys := chan string{cap: 32}
	mut poll := time.new_stopwatch()
	mut previous := ''
	mut width := -1
	mut height := -1
	mut context := ui.init(
		capture_events:   true
		hide_cursor:      true
		skip_init_checks: true
		frame_rate:       30
		event_fn:         fn [keys] (event &ui.Event, _ voidptr) {
			key := terminal_key(event)
			if key == '' { return }
			if key == 'ctrl+c' { terminal_exit(130) }
			if key == 'q' { terminal_exit(0) }
			select {
				keys <- key {
				}
				else {
				}
			}
		}
		frame_fn:         fn [keys, color, rgb, mut browser, mut poll, mut previous, mut width, mut height] (_ voidptr) {
			w, h := term.get_terminal_size()
			mut dirty := width != w || height != h
			if poll.elapsed() >= 5 * time.second {
				browser.handle('poll', w, h) or { terminal_exit(1) }
				poll.restart()
				dirty = true
			}
			select {
				key := <-keys {
					keep := browser.handle(key, w, h) or { terminal_exit(1) }
					if !keep { terminal_exit(0) }
					dirty = true
				}
				else {
				}
			}
			if !dirty { return }
			screen := browser.screen(w, h, color, rgb) or { terminal_exit(1) }
			if width != w || height != h || previous != screen {
				print(screen)
				flush_stdout()
				previous = screen
				width, height = w, h
			}
		}
	)
	context.run()!
}
