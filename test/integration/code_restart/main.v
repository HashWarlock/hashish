module main

// Test host for the two pinned Pi scripts. Only the parent process can
// choose a kill point. The host never loads code or tools from a store.
import hashish
import json2
import os
import time

fn mark(point string) {
	println(point)
	if point == os.args[4] {
		println('held')
		flush_stdout()
		time.sleep(60 * time.second)
		exit(2)
	}
}

fn tool(name string) hashish.VroomCodeTool {
	return hashish.VroomCodeTool{
		name:        name
		version:     1
		script:      true
		gated:       name != 'fast'
		replay_safe: name == 'gated'
		accept:      fn [name] (args json2.Any) bool {
			if args.as_map().len != 1 { return false }
			label := args.as_map()['label'] or { return false }
			return (name == 'gated' && label.str() in ['a', 'b'])
				|| (name == 'fast' && label.str() == 'p') || (name == 'charge' && label.str() == 'c')
		}
		execute:     fn [name] (id string, args json2.Any) !json2.Any {
			label := args.as_map()['label']!.str()
			println('dispatch ' + label + ' ' + id)
			mark('effect-' + label)
			return json2.Any(name + ' ' + label)
		}
	}
}

fn run() ! {
	data := json2.decode[json2.Any]($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-codemode.json').to_string())!.as_map()
	if os.args[3] !in ['script', 'unsafe'] { return error('Unknown script') }
	source := data[os.args[3]]!
	host := hashish.VroomCodeHost{
		principal: 'sha256:' + '3'.repeat(64)
		product:   'billing'
		room:      '3b385249-9a25-411b-bd4d-2bfa341756bc'
		authorize: fn (kind string, name string) bool {
			return (kind in ['session', 'model'] && name == 'codemode')
				|| (kind == 'script' && name in ['fast', 'gated', 'charge'])
				|| (kind == 'answer' && name in ['gated', 'charge'])
		}
	}
	tools := [tool('fast'), tool('gated'), tool('charge')]
	root := os.args[1]
	s := hashish.open_vroom_code(root, 'code', os.args[2], 'test', host, tools)!
	defer { s.close() }
	before := s.status()!.as_map()
	println('open ' + before['sequence']!.str() + ' ' + before['status']!.str())
	mut view := s.submit('billing', 'codemode', {
		'code': source
	})!
	if os.args[2] == 'create' {
		mark('commit-3')
	} else if view.as_map()['sequence']!.int() != before['sequence']!.int() {
		return error('Duplicate submission advanced history')
	}
	for _ in 0 .. 20 {
		state := view.as_map()
		seq := state['sequence']!.int()
		status := state['status']!.str()
		if status in ['completed', 'failed'] {
			println(view.json_str())
			break
		}
		if status == 'waiting' {
			if s.run()!.as_map()['sequence']!.int() != seq {
				return error('Wait advanced on its own')
			}
			view = s.answer('billing', state['key']!.str(), true)!
		} else {
			view = s.step()!
		}
		if view.as_map()['sequence']!.int() != seq + 1 { return error('Unexpected sequence') }
		mark('commit-' + (seq + 1).str())
	}
	s.close()
	if os.args[4] == 'measure' {
		mut ns := []i64{}
		for i in 0 .. 110 {
			watch := time.new_stopwatch()
			resumed := hashish.open_vroom_code(root, 'code', 'write', 'test', host, tools)!
			after := resumed.run()!
			resumed.close()
			elapsed := watch.elapsed().nanoseconds()
			if after.json_str() != view.json_str() { return error('Reopen changed a result') }
			if i >= 10 { ns << elapsed }
		}
		println(ns)
	}
}

fn main() {
	if os.args.len != 5 { exit(1) }
	run() or {
		eprintln('Code restart failed: ' + err.msg())
		exit(1)
	}
}
