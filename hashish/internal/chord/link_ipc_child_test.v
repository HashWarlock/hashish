module chord

import encoding.base64
import os
import time

// Test-only proxy for ChildProcess IPC. The bridge reports the real send
// callbacks and disconnect event. Each flush submits one burst in Node.
struct IpcChildPort {
mut:
	bridge       &os.Process @[required]
	receive      ?fn (?[]u8)
	disconnected ?fn ()
	callbacks    map[int]fn (bool)
	sends        int
	live         bool = true
	detaches     int
	applications int
}

fn (p &IpcChildPort) connected() bool {
	return p.live
}

fn (mut p IpcChildPort) attach(receive fn (?[]u8), disconnected fn ()) u64 {
	p.receive = receive
	p.disconnected = disconnected
	p.bridge.stdin_write('attach\n')
	return 1
}

fn (mut p IpcChildPort) detach(token u64) {
	assert token == 1
	p.detaches++
	p.receive = none
	p.disconnected = none
	p.bridge.stdin_write('detach\n')
}

fn (mut p IpcChildPort) send(data []u8, complete fn (bool)) !bool {
	p.callbacks[p.sends] = complete
	p.sends++
	p.bridge.stdin_write('send ' + base64.encode(data) + '\n')
	return true
}

fn (mut p IpcChildPort) disconnect() {
	panic('The echo child should exit before local disconnect')
}

fn (mut p IpcChildPort) event(line string) ! {
	kind := line.all_before(' ')
	value := line.all_after(' ')
	match kind {
		'application', 'bytes' {
			receive := p.receive or { return error('message after detach') }
			if kind == 'application' {
				p.applications++
				receive(none)
			} else {
				receive(base64.decode(value))
			}
		}
		'sent', 'failed' {
			id := value.int()
			callback := p.callbacks[id] or { return error('unexpected completion') }
			p.callbacks.delete(id)
			callback(kind == 'sent')
		}
		'disconnected' {
			// A send failure can detach the V listener while this event
			// is already in the control pipe.
			assert p.live
			p.live = false
			if disconnected := p.disconnected { disconnected() }
		}
		else { return error('unexpected IPC event ' + line) }
	}
}

struct IpcChildLog {
mut:
	frames [][]u8
	closes int
}

// Mirrors packages/chord/test/link/ipc.test.ts race 27 with an additional
// non-byte application message. No child process starts in ordinary tests.
fn test_ipc_real_fork_echo_and_mid_send_exit() ! {
	if os.getenv('HASHISH_LINK_IPC_TEST') != '1' { return }
	mut bridge := os.new_process(os.find_abs_path_of_executable('node')!)
	bridge.set_args([os.join_path(@VMODROOT, 'test', 'integration', 'transport-ipc.mjs')])
	mut env := map[string]string{}
	$if windows {
		env['SystemRoot'] = os.getenv('SystemRoot')
	}
	bridge.set_environment(env)
	bridge.set_redirect_stdio()
	bridge.run()
	defer {
		if bridge.is_alive() { bridge.signal_kill() }
		bridge.wait()
		bridge.close()
	}
	assert bridge.pid > 0
	mut port := &IpcChildPort{ bridge: bridge }
	mut link := ipc_link(mut port)
	mut log := &IpcChildLog{}
	link.on_message(fn [mut log] (data []u8) {
		log.frames << data.clone()
	})
	link.on_close(fn [mut log] () {
		log.closes++
	})
	link.send([u8(1), 2, 3])
	bridge.stdin_write('flush\n')
	mut pending := ''
	mut done := false
	timer := time.new_stopwatch()
	for {
		if timer.elapsed() > 20 * time.second { return error('IPC child failed to finish') }
		chunk := bridge.stdout_read()
		if chunk == '' {
			if !bridge.is_alive() && !bridge.is_pending(.stdout) { break }
			time.sleep(time.millisecond)
			continue
		}
		pending += chunk
		for pending.contains('\n') {
			line := pending.all_before('\n').trim_right('\r')
			pending = pending.all_after('\n')
			assert !done
			if line == 'done' {
				done = true
				continue
			}
			port.event(line)!
			if log.frames.len == 1 && port.sends == 1 {
				assert log.frames[0] == [u8(1), 2, 3]
				assert port.applications == 1 && log.closes == 0
				link.send([u8(255)])
				for _ in 0 .. 20 { link.send([]u8{len: 1024}) }
				bridge.stdin_write('flush\n')
			}
		}
	}
	bridge.wait()
	assert bridge.code == 0, bridge.stderr_slurp()
	assert done && pending == ''
	assert link.is_closed()
	link.close()
	link.send([u8(9)])
	assert log.closes == 1 && log.frames.len == 1
	assert port.sends == 22 && port.callbacks.len == 0
	assert port.detaches == 1 && port.receive == none && port.disconnected == none
}
