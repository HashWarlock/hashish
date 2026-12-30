module roomplugins

import hashish.internal.model
import json2
import os
import rand

// Duplex test-only channel. The same compiled panel that applications
// open owns the lifecycle, admission, reads, switches and restart fence.
fn panel_wire(op string, payload string, issued i64) !string {
	println(model.encode({
		'base':   json2.Any(op)
		'args':   source_body(payload)!
		'issued': issued
	}))
	flush_stdout()
	line := os.get_raw_line()
	if line.len == 0 || line.trim_space() == 'null' { return error(owner_unavailable) }
	return line.trim_space()
}

fn test_owner_api_bridge() ! {
	if os.getenv('HASHISH_OWNER_TEST') != '1' {
		dir := os.join_path(os.temp_dir(), 'vroom-live-' + rand.uuid_v4())
		os.mkdir(dir, mode: 0o700)!
		defer { os.rmdir_all(dir) or {} }
		panel := owner_panel(dir, model.sha('owner'), fn () i64 { return 1 }, fn (op string, _ string, _ i64) !string {
			if op == 'recordBases' { return '{}' }
			if op == 'snapshot' {
				return '{"revision":0,"discovery":{"plugins":[]},"supervised":false}'
			}
			return error(owner_unavailable)
		})!
		defer { panel.close() }
		ref := panel.hold('person', model.sha('owner'))!
		initial := source_body(ref.poll()!)!
		assert source_kind(source_value(initial, 'status')) == 'none'
		assert ref.poll()! == '{}'
		ref.release()
		assert panel.interests().len == 0
		return
	}
	root := os.getenv('HASHISH_OWNER_ROOT')
	mut demo := &OwnerFolders{ root: root }
	folders := os.getenv('HASHISH_OWNER_FOLDERS') == '1'
	panel := owner_panel(root, model.sha('owner'), fn () i64 { return 1 }, fn [mut demo, folders] (op string, payload string, issued i64) !string {
		if folders { return demo.request(op, payload, issued)! }
		return panel_wire(op, payload, issued)!
	})!
	defer { panel.close() }
	mut holders := map[string]OwnerView{}
	println('{"ready":true}')
	flush_stdout()
	for {
		line := os.get_raw_line()
		if line.len == 0 { break }
		value := owner_wire_step(panel, mut holders, source_body(line)!) or {
			println(model.encode({
				'error': json2.Any(err.msg())
			}))
			flush_stdout()
			continue
		}
		println('{"reply":' + value + ',"interests":' + json2.encode(panel.interests()) + '}')
		flush_stdout()
	}
}

fn owner_wire_step(panel OwnerPanel, mut holders map[string]OwnerView, args json2.Any) !string {
	name := source_text(args, 'op')
	id := source_text(args, 'id')
	if name == 'hold' {
		if id in holders { return error(owner_invalid) }
		holders[id] = panel.hold(source_text(args, 'kind'), model.sha(source_text(args, 'who')))!
		return '{}'
	}
	view := holders[id] or { return error(owner_forbidden) }
	member := source_text(args, 'name')
	match name {
		'watch' { view.watch(member, true)! }
		'release' {
			view.release()
			holders.delete(id)
		}
		'more' { view.more()! }
		'prepare' {
			ticket := view.prepare_restart()!
			return ticket.str()
		}
		'sent' { view.finish_restart(source_value(args, 'token').i64(), true)! }
		'bindings' { return view.bindings()! }
		'poll' { return view.poll()! }
		'call' { return view.call(member, model.encode(source_value(args, 'args')))! }
		else { return error(owner_invalid) }
	}
	return '{}'
}

// Pi's switches test writes folders and edits them between operations.
// The V scanner and maker reader inspect those files. This stand-in
// records commands and registry declarations from the test's literal
// source patterns. It never loads or runs the TypeScript.
@[heap]
struct OwnerFolders {
	root string
mut:
	rev     int
	seq     int
	last    string
	enabled map[string]bool
	claims  map[string]string
	applied map[string]string
}

fn fixture_declarations(mut row map[string]json2.Any, body string, folder string) {
	if body.contains('name: "${folder}-ping"') {
		row['commands'] = json2.Any(model.strings_any([folder + '-ping']))
	}
	if body.contains('.registry<') {
		plugin := body.all_before('.registry<').all_after_last('plugin("').all_before('"')
		member := body.all_after('>("').all_before('"')
		key := if body.contains('host.serve(') { 'provides' } else { 'contributes' }
		row[key] = json2.Any(model.strings_any([plugin + '.' + member]))
	}
}

fn (mut demo OwnerFolders) read_snapshot(apply bool) !string {
	folders := read_folders(demo.root, 'plugins', 'own')!
	mut candidates := []Candidate{}
	for folder in folders {
		candidates << observe(Folder{ ...folder, last_claim: demo.claims[folder.name] })
	}
	verdicts := judge_folders(candidates, stacked(folders))
	mut rows := []json2.Any{}
	mut dirty := []string{}
	for i, candidate in candidates {
		f := candidate.folder
		location := 'plugins/' + f.name
		verdict := local_verdict(f, verdicts[i])
		claim := verdict.claim
		info := candidate.manifest
		if claim == '' { return error(owner_invalid) }
		raw := source_file(demo.root, location + '/server.ts', 65536)!
		digest := model.sha(model.sha(raw) + model.sha(f.manifest) + model.sha(f.maker))
		if apply {
			demo.applied[f.name] = digest
			demo.claims[f.name] = claim
		}
		if demo.applied[f.name] != digest { dirty << f.name }
		mut manifest := json2.Any(json2.null)
		if info.problem == '' {
			manifest = json2.Any({
				'name':        json2.Any(info.name)
				'title':       info.title
				'version':     info.version
				'description': info.description
				'requires':    model.strings_any(info.requires)
				'icon':        json2.Any(json2.null)
			})
		}
		mut row := {
			'plugin':   json2.Any(f.name)
			'root':     json2.Any('fixture')
			'dir':      json2.Any(location)
			'location': json2.Any(location)
			'origin':   json2.Any('yours')
			'claim':    json2.Any(claim)
			'manifest': manifest
			'warnings': json2.Any(model.strings_any(info.warnings))
			'verdict':  json2.Any({
				'kind':   json2.Any(verdict.kind)
				'reason': verdict.reason
			})
			'switch':   json2.Any({
				'kind': json2.Any('free')
				'on':   demo.enabled[claim] or { info.default_on }
				'from': if claim in demo.enabled { 'app' } else { 'default' }
			})
		}
		fixture_declarations(mut row, raw, f.name)
		rows << json2.Any(row)
	}
	record := if demo.seq == 0 {
		json2.Any(json2.null)
	} else {
		json2.Any({
			'seq': json2.Any(demo.seq)
		})
	}
	mut snap := {
		'supervised': json2.Any(false)
		'lastApply':  record
		'discovery':  json2.Any({
			'plugins':  json2.Any(rows)
			'problems': []json2.Any{}
		})
		'marks':      json2.Any({
			'dirty': json2.Any(model.strings_any(dirty))
		})
	}
	next := model.digest(snap)
	if next != demo.last {
		demo.rev++
		demo.last = next
	}
	snap['revision'] = json2.Any(demo.rev)
	return model.encode(snap)
}

fn (mut demo OwnerFolders) request(op string, payload string, issued i64) !string {
	if issued != 1 { return error(owner_forbidden) }
	if op == 'recordBases' { return '{}' }
	if op == 'snapshot' { return demo.read_snapshot(false)! }
	input := source_body(payload)!
	demo.read_snapshot(false)!
	if source_value(input, 'revision').int() != demo.rev { return error(owner_invalid) }
	if op == 'apply' {
		demo.seq++
		demo.read_snapshot(true)!
		return model.encode({
			'seq': json2.Any(demo.seq)
		})
	}
	if op != 'switch' { return error(owner_invalid) }
	on := source_flag(input, 'on')
	mut items := []json2.Any{}
	for name in source_names(source_value(input, 'plugins'))! {
		demo.enabled[name] = on
		items << json2.Any({
			'plugin': json2.Any(name)
			'on':     on
		})
	}
	return model.encode({
		'kind':     json2.Any('delivered')
		'switched': items
		'record':   json2.Any(json2.null)
	})
}
