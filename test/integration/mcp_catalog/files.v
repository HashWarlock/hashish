module main

// One host-owned peer and one temporary work folder. The parent checks
// OS process lifetime independently at each checkpoint.
import hashish
import json2
import os
import time

@[heap]
struct FileProbe {
mut:
	generation i64 = 1
	reads      int
	deny       bool
	lost       bool
}

fn file_access(_ string, product string, action string) i64 {
	if product == 'billing' && action in ['read', 'edit', 'policy'] { return 1 }
	return 0
}

fn (mut q FileProbe) connect(policy hashish.VroomMcpFilePolicy, who string, pin string) !hashish.VroomMcpFileSession {
	peer := hashish.VroomMcpPeer{ id: 'fake', name: 'fake', worker: 'ext.mcp-files', worker_digest: pin }
	key := hashish.vroom_mcp_binding(who, 'billing', peer)!
	return hashish.connect_vroom_mcp_files(policy, [peer], fn [q] () i64 { return q.generation },
		fn [mut q] (machine bool, project bool) !hashish.VroomMcpFileSnapshot {
			q.reads++
			text := if machine { os.read_file('mcp.json')! } else { '' }
			local := if project { os.read_file('project.json')! } else { '' }
			if q.lost { q.generation++ }
			return hashish.VroomMcpFileSnapshot{ machine: text, project: local }
		}, fn [q, who, key] (user string, product string, server string, binding string, raw string) i64 {
			if user != who || product != 'billing' || server != 'fake' || binding != key || q.deny || raw !in ['',
				'echo'] {
				return 0
			}
			return time.now().unix() + 60
		})!
}

fn file_step(name string) ! {
	println(name)
	flush_stdout()
	check(os.get_raw_line().trim_space() == 'continue')!
}

fn file_offer(value json2.Any, count int) !string {
	row := value.as_map()
	tools := row['tools']!.as_array()
	check(tools.len == count && row['refused']!.int() == 0)!
	if count > 0 { check(tools[0].as_map()['name']!.str() == 'mcp__fake__echo')! }
	check(!hashish.compact(value).contains('ext.mcp-files'))!
	return row['revision']!.str()
}

fn file_call(session hashish.VroomMcpFileSession, revision string) ! {
	got := session.call(revision, 'mcp__fake__echo', '{"text":"hi"}')!
	check(got.as_map()['output']!.as_array()[0].as_map()['text']!.str() == 'hi')!
}

fn stalled_call(session hashish.VroomMcpFileSession, revision string) bool {
	session.call(revision, 'mcp__fake__echo', '{"text":"stall"}') or { return false }
	return true
}

fn file_probe() ! {
	// Reopen the original product policy after a crash. Seeding it
	// a second time would hide recovery bugs or fail on the existing row.
	create := os.args.len == 4
	check(create || (os.args.len == 5 && os.args[4] == 'reopen'))!
	who := 'sha256:' + os.args[2]
	pin := os.args[3]
	mut q := &FileProbe{}
	root := os.getwd()
	original := '{"mcpServers":{"fake":{"command":"ext.mcp-files"}}}'
	check(os.read_file('mcp.json')! == original)!
	policy := hashish.open_vroom_mcp_file_policy(root, who, 'billing', create, file_access)!
	session := q.connect(policy, who, pin)!
	defer { session.close() }
	initial := file_offer(session.refresh()!, 1)!
	file_call(session, initial)!
	file_step('echo')!
	sw := policy.read()!
	disabled := policy.apply(sw.revision, '{"value":{"machineFile":false},"lock":true}')!
	file_step('off')!
	if _ := session.call(initial, 'mcp__fake__echo', '{"text":"stale"}') {
		return error('old offer')
	}
	before := q.reads
	off := file_offer(session.reload()!, 0)!
	session.close()
	live := hashish.open_vroom_mcp_file_policy(root, who, 'billing', false, file_access)!
	next := q.connect(live, who, pin)!
	defer { next.close() }
	check(file_offer(next.refresh()!, 0)! != off && q.reads == before)!
	if _ := policy.edit(disabled.revision, '{"machineFile":true}') { return error('held edit') }
	file_step('reload')!
	on := live.apply(disabled.revision, '{"value":{"machineFile":true},"lock":true}')!
	fresh := file_offer(next.refresh()!, 1)!
	check(fresh != initial && on.machine_file)!
	if _ := next.call(initial, 'mcp__fake__echo', '{"text":"stale"}') { return error('old call') }
	file_call(next, fresh)!
	file_step('on')!
	local := live.apply(on.revision, '{"value":{"projectFile":true},"lock":false}')!
	check(local.project_file)!
	file_offer(next.refresh()!, 0)!
	file_step('project-off')!
	live.edit(local.revision, '{"projectFile":false}')!
	start := file_offer(next.refresh()!, 1)!
	file_call(next, start)!
	file_step('project-release')!
	q.generation = 0
	if _ := next.call(start, 'mcp__fake__echo', '{"text":"lost"}') { return error('work') }
	file_step('lost-work')!
	q.generation = 3
	q.lost = true
	if _ := next.refresh() { return error('stale read') }
	q.lost = false
	file_step('late-read')!
	q.deny = true
	file_offer(next.refresh()!, 0)!
	file_step('denied')!
	q.deny = false
	reissued := file_offer(next.refresh()!, 1)!
	file_call(next, reissued)!
	file_step('reissued')!
	if _ := next.call(reissued, 'mcp__fake__echo', '{"text":"exit"}') { return error('exit') }
	if _ := next.call(reissued, 'mcp__fake__echo', '{"text":"retry"}') { return error('replay') }
	file_step('exit')!
	repaired := file_offer(next.refresh()!, 1)!
	check(repaired != reissued)!
	file_call(next, repaired)!
	file_step('recovery')!
	// Wait until the worker has received the request before revoking.
	pending := spawn stalled_call(next, repaired)
	deadline := time.new_stopwatch()
	for !os.exists('stalled') && deadline.elapsed() < 3 * time.second {
		time.sleep(time.millisecond)
	}
	check(os.exists('stalled'))!
	live.apply(live.read()!.revision, '{"value":{"machineFile":false},"lock":true}')!
	check(!pending.wait() && deadline.elapsed() < 4 * time.second)!
	file_step('cancelled')!
	next.close()
	if _ := next.refresh() { return error('retired') }
	file_step('close')!
}
