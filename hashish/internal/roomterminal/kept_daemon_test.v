module roomterminal

// Opt-in interoperability with a locally built, pinned pi-env binary.
// The only child programs are this test executable in two fixture modes.
// A private temporary directory and two random workspaces isolate holders.
import encoding.binary
import hashish.internal.model
import json2
import os
import rand
import time

fn testsuite_begin() {
	if os.args.len != 2 { return }
	if os.args[1] == '--kept-short-fixture' {
		println('job complete')
		exit(7)
	}
	if os.args[1] == '--kept-wait-fixture' {
		println('running')
		time.sleep(30 * time.second)
		exit(0)
	}
}

@[heap]
struct KeptDaemon {
	root string
	path string
mut:
	child   &os.Process @[required]
	running bool
	buffer  []u8
	extra   i64 = 1000000
}

fn (mut d KeptDaemon) halt() {
	if !d.running { return }
	if d.child.is_alive() { d.child.signal_kill() }
	d.child.wait()
	d.child.close()
	d.running = false
	d.buffer = []
}

fn (mut d KeptDaemon) fill(n int) ! {
	sw := time.new_stopwatch()
	for d.buffer.len < n {
		if sw.elapsed() > 10 * time.second { return error('Daemon read deadline') }
		if piece := d.child.pipe_read(.stdout) {
			d.buffer << piece.bytes()
		} else if !d.child.is_alive() {
			return error('Fixture daemon exited early')
		} else {
			time.sleep(time.millisecond)
		}
	}
}

fn (mut d KeptDaemon) launch() ! {
	d.halt()
	d.child = os.new_process(d.path)
	d.child.set_work_folder(d.root)
	d.child.set_environment({
		'HOME':   d.root
		'TMPDIR': d.root
		'TEMP':   d.root
		'TMP':    d.root
		'PATH':   os.getenv('PATH')
	})
	nonce := rand.uuid_v4().replace('-', '')
	d.child.set_args(['serve', '--token', nonce])
	d.child.set_redirect_stdio()
	d.child.run()
	d.running = true
	expected := 'PI-ENV ' + nonce + '\n'
	d.fill(expected.len)!
	if d.buffer[..expected.len].bytestr() != expected { return error('Unexpected daemon sync') }
	d.buffer = d.buffer[expected.len..].clone()
}

fn (mut d KeptDaemon) receive(id i64) ![]u8 {
	for _ in 0 .. 512 {
		d.fill(4)!
		n := binary.big_endian_u32(d.buffer)
		if n < 11 || n > 16777216 { return error('Unexpected daemon length') }
		total := int(n) + 4
		d.fill(total)!
		frame := d.buffer[..total].clone()
		d.buffer = d.buffer[total..].clone()
		if i64(binary.big_endian_u32_at(frame, 5)) == id { return frame }
	}
	return error('Fixture event limit')
}

fn (mut d KeptDaemon) exchange(data []u8) ![]u8 {
	d.child.stdin_write(data.bytestr())
	return d.receive(i64(binary.big_endian_u32_at(data, 5)))!
}

fn (mut d KeptDaemon) raw(obj map[string]json2.Any) !KeptPacket {
	d.extra++
	return kept_packet(d.exchange(kept_encode(1, d.extra, obj, [])!)!, d.extra)!
}

fn (mut d KeptDaemon) create(scope string, tag string, short bool) !string {
	arg := if short { '--kept-short-fixture' } else { '--kept-wait-fixture' }
	opened := d.raw({
		'op':   json2.Any('pty')
		'cwd':  json2.Any(d.root)
		'argv': json2.Any(model.strings_any([os.executable(), arg]))
		'cols': json2.Any(80)
		'rows': json2.Any(24)
		'keep': json2.Any({
			'scope': json2.Any(scope)
			'tag':   model.parse_json(tag)!
		})
	})!
	if opened.kind != 4 || model.str_field(opened.body, 'kind') != 'started' {
		return error('Fixture program failed to start: ' + model.str_field(opened.body, 'code'))
	}
	if short {
		for {
			reply := kept_packet(d.receive(d.extra)!, d.extra)!
			if reply.kind == 4 { continue }
			if reply.kind != 2 || kept_int(reply.body, 'exitCode', 7, 7)! != 7 {
				return error('Fixture did not exit normally')
			}
			break
		}
	}
	return model.str_field(opened.body, 'kept')
}

fn (mut d KeptDaemon) cleanup(scopes []string) ! {
	d.launch()!
	d.raw({
		'op':       json2.Any('hello')
		'protocol': json2.Any(1)
	})!
	for scope in scopes {
		reply := d.raw({
			'op':    json2.Any('ptyList')
			'scope': json2.Any(scope)
		})!
		if reply.kind != 2 { return error('Fixture listing failed') }
		for entry in model.field(reply.body, 'terminals').as_array() {
			key := model.str_field(entry.as_map(), 'id')
			d.raw({
				'op':    json2.Any('ptyClose')
				'scope': json2.Any(scope)
				'id':    json2.Any(key)
			})!
		}
		last := d.raw({
			'op':    json2.Any('ptyList')
			'scope': json2.Any(scope)
		})!
		if last.kind != 2 || model.field(last.body, 'terminals').as_array().len != 0 {
			return error('Fixture holder remains')
		}
	}
}

fn daemon_store(root string, room string) !TerminalStore {
	return terminal_store(TerminalScope{root, 'catalog', room, model.sha('worker')},
		fn (_ TerminalCheck) TerminalApproval {
			return TerminalApproval{true, true, true, true, true, 1, 9007199254740991}
		})!
}

fn daemon_sample(q TerminalSource) !TerminalSample {
	return TerminalSample{ history: TerminalHistory{ next: q.offset } }
}

fn test_kept_daemon_recovery() ! {
	path := os.getenv('HASHISH_TEST_PI_ENV')
	if path == '' { return }
	if !os.is_abs_path(path) || !os.is_executable(path) {
		return error('Use an absolute path to the pinned daemon')
	}
	root := os.join_path(os.temp_dir(), 't' + rand.uuid_v4()[..8])
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	workspace := rand.uuid_v4()
	scope := 'pi.terminals.kept:' + workspace
	foreign := 'pi.terminals.kept:' + rand.uuid_v4()
	mut d := &KeptDaemon{ root: root, path: path, child: os.new_process(path) }
	defer { d.halt() }
	d.launch()!
	defer {
		d.cleanup([scope, foreign]) or { panic(err) }
	}
	config := KeptHostConfig{
		product:   'catalog'
		workspace: workspace
		machine:   'device'
		exchange:  fn [mut d] (request []u8) ![]u8 { return d.exchange(request)! }
		authorize: fn (_ KeptCheck) KeptGrant {
			return KeptGrant{true, true, true, true, 1, 9007199254740991}
		}
		live:      fn (_ string) !bool { return true }
		name:      fn (_ string, _ string) !string { return 'Catalog' }
	}
	s := daemon_store(root, room)!
	h := kept_host(config, [s])!
	task := TerminalCall{ kind: 'open', task: 'lost-open', machine: 'device', folder: root, name: 'Build' }
	tools := s.tools(fn [mut d, scope, s] (effect TerminalEffect) !TerminalOutcome {
		d.create(scope, s.open_tag(effect)!, true)!
		// The machine accepted the job. Its receipt never reached SQLite.
		return error('interrupted')
	}, daemon_sample)
	if _ := tools.execute(task) {
		assert false
	} else {
		assert err.msg() == store_uncertain
	}
	tag := '{"owner":{"kind":"session","session":"gone"},"terminal":"gone","number":8,"name":"Detached"}'
	d.create(scope, tag, false)!
	other := d.create(foreign, tag, false)!
	h.stop()
	// Kill this test's daemon connection. Its holders survive. Reopen
	// with a new host, protocol session, worker, and SQLite connection.
	d.launch()!
	next := daemon_store(root, room)!
	active := kept_host(config, [next])!
	found := active.recover_open(room, task)!
	retry := next.tools(fn (_ TerminalEffect) !TerminalOutcome {
		return error('duplicate dispatch')
	}, daemon_sample).execute(task)!
	assert retry.replay && retry.terminal == found
	reader := active.follow(model.sha('owner'))!
	words := terminal_messages('en', [])!
	list := reader.poll(words)!
	assert list.view.items.len == 2 && list.view.items[0].session == room
	assert list.view.items[1].group == 'lost'
	assert list.view.items[0].state.contains('exited 7')
	println('PASS pi-env restart, adoption of the interrupted open, durable replay, held and detached rows')
	program := terminal_program(TerminalMachine{
		product:   'catalog'
		room:      room
		terminal:  found
		authorize: fn (_ TerminalTarget) TerminalGrant {
			return TerminalGrant{true, true, 9007199254740991}
		}
		apply:     fn (_ TerminalStep) ![]u8 { return []u8{} }
		snapshot:  fn () ![]u8 { return []u8{} }
		write:     fn (_ []u8) ! { return error('unexpected write') }
		resize:    fn (_ int, _ int) ! {}
		finish:    fn (_ bool) {}
	})!
	defer { program.release() }
	stream := active.recovery(room, found, program)!
	req := stream.request()!
	id := i64(binary.big_endian_u32_at(req, 5))
	assert stream.accept(d.exchange(req)!)! == 'attached'
	mut ended := false
	for _ in 0 .. 32 {
		if stream.accept(d.receive(id)!)! == 'ended' {
			ended = true
			break
		}
	}
	assert ended
	assert program.state.ring.since(0)!.data.bytestr().trim_space() == 'job complete'
	assert next.restore_window(found)!.window.code? == 7
	println('PASS pi-env reattach, retained terminal output, exit 7 and persistent status')
	for item in list.view.items {
		question := reader.ask(item.id, words)!
		reader.confirm(question.ticket)!
	}
	assert reader.poll(words)!.rows.len == 0
	assert next.list_windows()!.len == 0
	reply := d.raw({
		'op':    json2.Any('ptyList')
		'scope': json2.Any(foreign)
	})!
	check := kept_entries(reply.body)!
	assert check.len == 1 && check[0].id == other
	reader.detach()
	active.stop()
	d.cleanup([scope, foreign])!
	println('PASS pi-env confirmed closes, SQLite retirement, foreign scope preserved and both test scopes drained')
}
