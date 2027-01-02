module hashish

import os
import rand
import time

@[heap]
struct ToolProgramLog {
mut:
	writes []string
	read   bool = true
}

// The public adapter uses Vroom's live program, ring and permission
// checks. The device is inert and records bytes instead of running them.
fn test_vroom_terminal_tools_recover_an_answer_from_the_bound_machine() ! {
	root := os.join_path(os.temp_dir(), 'vroom-tools-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	terminal := rand.uuid_v4()
	user := 'sha256:' + 'a'.repeat(64)
	mut state := &ToolProgramLog{}
	program := new_vroom_terminal(VroomTerminalMachine{
		product:   'catalog'
		room:      room
		terminal:  terminal
		authorize: fn [mut state, user, terminal, room] (t VroomTerminalTarget) VroomTerminalGrant {
			allowed := state.read && t.terminal == terminal && t.principal == user && t.room == room
			return VroomTerminalGrant{allowed, allowed, time.now().unix_milli() + 60000}
		}
		apply:     fn (_ VroomTerminalStep) ![]u8 { return []u8{} }
		snapshot:  fn () ![]u8 { return 'page'.bytes() }
		write:     fn [mut state] (data []u8) ! { state.writes << data.bytestr() }
		resize:    fn (_ int, _ int) ! {}
		finish:    fn (_ bool) {}
	})!
	defer { program.release() }
	feed := program.connect(0, 0, 120, 40)!
	viewer := program.watch(user)!
	defer { viewer.disconnect() }
	store := open_vroom_terminal_store(VroomTerminalScope{root, 'catalog', room, user},
		fn [user, room, terminal] (c VroomTerminalCheck) VroomTerminalApproval {
			ok := c.product == 'catalog' && c.room == room && c.principal == user
			return VroomTerminalApproval{
				own_worker: ok
				live:       true
				permit:     c.action in ['connect', 'register', 'resolve', 'read', 'send', 'list',
					'inspect', 'capture']
				work:       c.terminal == terminal && c.machine == 'device'
				epoch:      1
				expires_ms: time.now().unix_milli() + 60000
			}
		})!
	store.register_window(terminal, 'device', '/w', 'build', 'device-42')!
	tools := vroom_terminal_tools(store, fn [viewer, terminal] (e VroomTerminalEffect) !VroomTerminalOutcome {
		if e.kind != 'send' || e.window.terminal != terminal || e.kept != 'device-42' {
			return VroomTerminalOutcome{ token: e.token, refused: true }
		}
		ok := viewer.input(e.input)!
		return VroomTerminalOutcome{ token: e.token, applied: ok, refused: !ok }
	}, fn [viewer, terminal] (s VroomTerminalSource) !VroomTerminalSample {
		if s.window.terminal != terminal || s.kept != 'device-42' {
			return error('Unknown terminal')
		}
		if s.mode == 'capture' { return VroomTerminalSample{ screen: 'screen' } }
		if s.mode == 'inspect' { return VroomTerminalSample{ foreground: 'test' } }
		return VroomTerminalSample{ history: viewer.history(s.offset)! }
	})
	request := VroomTerminalCall{ kind: 'send', task: 'case-12', number: 1, input: 'review'.bytes() }
	assert tools.run(request)!.output == ''
	feed.output(0, '\x1b[32mready\x1b[0m'.bytes())!
	assert tools.listing()! == '1: build · /w · opened by a person · running test'
	assert tools.capture(terminal, 0)!.output == 'screen'
	answer := tools.run(request)!
	assert answer.replay && answer.output == 'ready'
	assert state.writes == ['review']
	assert tools.run(VroomTerminalCall{ kind: 'read', task: 'case-13', terminal: terminal })!.output == ''
	state.read = false
	if _ := tools.run(request) {
		assert false
	}
	assert state.writes == ['review']
	mut splitter := vroom_terminal_splitter(200, fn (_ int) ! {})!
	assert splitter.arrow('ArrowLeft', 200)! && splitter.width() == 216
	assert vroom_terminal_range(200, 800, 100)!.now == 25
	assert vroom_terminal_route(vroom_terminal_parts(terminal)!)! == terminal
	println('PASS public terminal transport, one send, replay from program ring, fresh cursor and live revocation')
}
