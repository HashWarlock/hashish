module main

// Private Pi test bridge. Each process owns a new temporary workspace.
// The application has no stdin, HTTP or model command for launching this.
import encoding.base64
import hashish
import json2
import os

struct Call {
	op      string
	id      int
	path    string
	dest    string
	data    string
	flag    bool
	aborted bool
	first   i64
	last    i64
	limit   int
	targets []hashish.VroomEnvironmentTarget
	options hashish.VroomEnvironmentList
	command hashish.VroomEnvironmentCommand
}

struct Signal {
mut:
	aborted bool
}

struct Host {
	env hashish.VroomEnvironment
mut:
	next      int
	readers   map[int]&hashish.VroomEnvironmentReader
	dirs      map[int]&hashish.VroomEnvironmentDirectory
	watches   map[int]&hashish.VroomEnvironmentWatch
	processes map[int]&hashish.VroomEnvironmentProcess
}

fn (mut h Host) call(q Call) !string {
	match q.op {
		'resolve' { return json2.encode(h.env.absolute(q.path)!) }
		'write' { h.env.write_file(q.path, base64.decode(q.data))! }
		'rename' { h.env.rename_file(q.path, q.dest)! }
		'mkdir' { h.env.create_dir(q.path)! }
		'remove' { h.env.remove(q.path, q.flag)! }
		'exists' { return json2.encode(h.env.exists(q.path)!) }
		'text' { return json2.encode(h.env.read_text(q.path)!) }
		'list' { return json2.encode(h.env.list_files(q.path, q.options)!) }
		'open', 'dir', 'watch', 'exec' {
			h.next++
			match q.op {
				'open' { h.readers[h.next] = h.env.open_binary(q.path, q.flag)! }
				'dir' { h.dirs[h.next] = h.env.open_dir(q.path)! }
				'watch' { h.watches[h.next] = h.env.watch(q.targets, q.limit)! }
				else { h.processes[h.next] = h.env.start(q.command)! }
			}
			return h.next.str()
		}
		'info', 'read', 'scan', 'close' {
			mut reader := h.readers[q.id] or { return error('invalid') }
			match q.op {
				'info' { return json2.encode(reader.info()!) }
				'read' {
					return json2.encode(base64.encode(reader.read(q.first, q.last, q.aborted)!))
				}
				'scan' { return json2.encode(reader.scan_lines(q.first, q.last)!) }
				else { reader.close() }
			}
		}
		'page', 'close_dir' {
			mut dir := h.dirs[q.id] or { return error('invalid') }
			if q.op == 'page' { return json2.encode(dir.next(q.limit)!) }
			dir.close()
		}
		'changes', 'stop' {
			mut watch := h.watches[q.id] or { return error('invalid') }
			if q.op == 'changes' { return json2.encode(watch.poll()) }
			watch.stop()
		}
		'poll', 'kill' {
			mut child := h.processes[q.id] or { return error('invalid') }
			if q.op == 'poll' { return json2.encode(child.poll(q.aborted)!) }
			child.close()
		}
		else { return error('invalid') }
	}
	return 'null'
}

fn allow(_ hashish.VroomMachineRequest) hashish.VroomMachineGrant {
	return hashish.VroomMachineGrant{
		member:     true
		live:       true
		machine:    true
		work:       true
		approved:   true
		shell:      true
		generation: 1
		expires_ms: 4102444800000
	}
}

fn main() {
	if os.args.len != 3 { exit(2) }
	root := os.args[1]
	if !os.base(root).starts_with('hashish-env-') || os.ls(root)!.len != 0 { exit(2) }
	shell := os.args[2]
	mut signal := &Signal{}
	mut host := Host{
		env: hashish.select_vroom_machine(hashish.VroomMachineSelection{
			cancelled: fn [signal] () bool { return signal.aborted }
			product:   'inventory'
			room:      '00000000-0000-0000-0000-000000000001'
			principal: 'sha256:' + 'a'.repeat(64)
			machine:   'this-device'
			root:      root
			programs:  {
				'sh': shell
			}
			shell:     'sh'
			variables: {
				'PATH': if os.user_os() == 'windows' { os.dir(shell) } else { '/usr/bin:/bin' }
			}
		}, allow)!
	}
	defer {
		for _, mut proc in host.processes { proc.close() }
	}
	for {
		line := os.get_line()
		if line == '' { break }
		q := json2.decode[Call](line) or { exit(3) }
		signal.aborted = q.aborted
		value := host.call(q) or {
			println('{"ok":false,"error":{"code":' + json2.encode(err.msg()) + '}}')
			continue
		}
		println('{"ok":true,"value":' + value + '}')
	}
}
