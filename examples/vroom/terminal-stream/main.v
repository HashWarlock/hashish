module main

// A private, read-only pipeline query behind a single Vroom terminal.
// A tiny text renderer accepts printable ASCII and line breaks only.
// No commands are passed to a shell.
import hashish
import os
import rand
import time

struct Billing {
mut:
	active    bool = true
	window    hashish.VroomTerminalWindow
	command   string
	submitted bool
	screen    []u8
	visible   string
	width     int
}

fn (mut app Billing) receive(bytes []u8) ! {
	for ch in bytes {
		if app.submitted { return error('Already submitted') }
		if ch == 127 && app.command.len > 0 {
			app.command = app.command[..app.command.len - 1]
		} else if ch == 13 && app.command == 'status' {
			app.submitted = true
		} else if ch >= `a` && ch <= `z` && app.command.len < 12 {
			app.command += ch.ascii_str()
		} else {
			return error('Unknown input')
		}
	}
}

fn (mut app Billing) parse(step hashish.VroomTerminalStep) ! {
	match step.kind {
		'reset', 'size' {
			if step.kind == 'reset' { app.screen.clear() }
			app.width = step.columns
		}
		'bytes' {
			for ch in step.bytes {
				if ch != 10 && (ch < 32 || ch > 126) { return error('Unsupported text') }
			}
			app.screen << step.bytes
		}
		'restored' {}
		else { return error('Unknown event') }
	}
}

fn report(root string) !string {
	data := hashish.pipeline(root, ['latest'])!.as_map()['delivery']!.as_map()
	summary := data['summary']!.as_map()
	total, ready := summary['services']!.int(), summary['ready']!.int()
	for service in data['services']!.as_array() {
		if service.as_map()['id']!.str() != 'billing' { continue }
		for stage in service.as_map()['stages']!.as_array() {
			if stage.as_map()['id']!.str() != 'security' { continue }
			count := stage.as_map()['result']!.as_map()['critical']!.int()
			return 'Billing  |  ${count} critical findings\nPipeline  |  ${ready} of ${total} services ready'
		}
	}
	return error('Missing Billing report')
}

fn demo(root string) ! {
	hashish.pipeline(root, ['run', os.join_path(@VMODROOT, 'products', 'fixtures', 'ready.json')])!
	mut app := &Billing{}
	scope := hashish.VroomTerminalTarget{
		principal: 'sha256:' + '1'.repeat(64)
		product:   'billing'
		room:      '3b385249-9a25-411b-bd4d-2bfa341756bc'
		terminal:  '5711508b-ea4b-4cee-a639-36ac79701307'
	}
	expires := time.now().unix_milli() + 60000
	session := hashish.attach_vroom_terminal(
		target:      scope
		authorize:   fn [mut app, scope, expires] (target hashish.VroomTerminalTarget) hashish.VroomTerminalGrant {
			return hashish.VroomTerminalGrant{ read: app.active && target == scope, use: true, expires: expires }
		}
		apply:       fn [mut app] (step hashish.VroomTerminalStep) ! { app.parse(step)! }
		draw:        fn [mut app] () ! { app.visible = app.screen.bytestr() }
		acknowledge: fn [mut app] (n int) ! {
			if app.window.acknowledge(n)! { return error('Resync required') }
		}
		send:        fn [mut app] (data []u8) ! { app.receive(data)! }
		clear:       fn [mut app] () {
			app.screen.clear()
			app.visible = ''
		}
	)!
	defer { session.close() }
	prompt := 'billing > '
	app.window.snapshot(prompt.len)!
	session.snapshot(80, 24, prompt.bytes())!
	if session.frame(false)!.drawn { return error('Drew before ready') }
	for session.frame(true)!.queued {
	}
	if app.visible != prompt { return error('Incomplete screen') }
	session.input(kind: 'input', value: 'statuz')!
	session.input(kind: 'input', value: 'status')!
	session.input(kind: 'key', key: 'Enter')!
	if !app.submitted { return error('Expected status query') }
	session.resize(100, 28)!
	reply := app.command + '\n' + report(root)!
	if !app.window.output(reply.len)! { return error('Viewer paused') }
	session.output(reply.bytes())!
	for session.frame(true)!.queued {
	}
	time.sleep(55 * time.millisecond)
	session.frame(true)!
	if app.window.outstanding() != 0 || app.width != 100 || app.visible != prompt + reply {
		return error('Incomplete reply')
	}
	println(app.visible)
	app.active = false
	if _ := session.input(kind: 'key', key: 'Enter') { return error('Grant revoked') }
	if !session.closed() || app.visible != '' { return error('Screen still visible') }
	println('Billing  |  Access revoked and screen cleared')
}

fn main() {
	root := os.join_path(os.temp_dir(), 'vroom-terminal-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	demo(root) or { panic(err) }
}
