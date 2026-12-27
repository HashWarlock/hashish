module main

import hashish
import json2
import os
import time

const principal = 'sha256:' + '1'.repeat(64)
const product = 'billing'
const first_room = '3b385249-9a25-411b-bd4d-2bfa341756bc'
const other_room = 'eabd6ad3-447a-4019-a5a8-e6d559ecf570'

fn checkpoint(value string) ! {
	println(value)
	flush_stdout()
	if os.get_raw_line().trim_space() != 'resume' { return error('Expected confirmation') }
}

fn run() ! {
	mode := os.args[1]
	root := os.getwd()
	scratch := os.join_path(root, 'scratch')
	spec := hashish.VroomPluginSpec{
		name:    'ext.release'
		digest:  os.args[2]
		members: ['version']
	}
	one := hashish.vroom_plugin_binding(principal, product, first_room, spec)!
	two := hashish.vroom_plugin_binding(principal, product, other_room, spec)!
	grant := fn [one, two] (who string, source string, room string, name string, binding string, member string) i64 {
		if who == principal && source == product && name == 'ext.release' && member in ['', 'version']
			&& ((room == first_room && binding == one) || (room == other_room && binding == two)) {
			return time.now().unix() + 120
		}
		return 0
	}
	build := time.new_stopwatch()
	base := hashish.build_vroom_plugin_base(scratch, spec) or {
		if mode == 'invalid' && err.msg() == 'Private Vroom plugin unavailable' {
			checkpoint('refused')!
			return
		}
		return err
	}
	build_ns := build.elapsed().nanoseconds()
	defer { base.close() or {} }
	if mode == 'invalid' { return error('Unexpected build') }
	filename := $if windows { 'ext.release.exe' } $else { 'ext.release' }
	mut inputs := base.inputs()
	if inputs.len != 1 || inputs[filename] != spec.digest { return error('Missing input') }
	inputs[filename] = 'changed'
	if base.inputs()[filename] != spec.digest { return error('Leaked manifest') }
	if unapproved := base.start(root, principal, 'other', first_room, grant) {
		unapproved.close()
		return error('Missing product check')
	}
	checkpoint('built')!
	if mode == 'timing' {
		mut laps := [build_ns]
		for _ in 0 .. 11 {
			timer := time.new_stopwatch()
			probe := base.start(root, principal, product, first_room, grant)!
			elapsed := timer.elapsed().nanoseconds()
			result := probe.call('version', 'billing')!
			probe.close()
			if result != 'v1' { return error('Unexpected benchmark version') }
			laps << elapsed
		}
		checkpoint('timing ' + json2.encode(laps))!
		base.close()!
		checkpoint('closed')!
		return
	}
	if mode == 'unused' {
		base.close()!
		checkpoint('closed')!
		return
	}
	first := base.start(root, principal, product, first_room, grant)!
	defer { first.close() }
	checkpoint('initial ' + first.call('version', 'billing')!)!
	first.close()
	if mode == 'substitute' {
		checkpoint('replace')!
		if other := base.start(root, principal, product, first_room, grant) {
			other.close()
			return error('Substitute accepted')
		}
		checkpoint('refused')!
	} else if mode == 'snapshot' {
		next := base.start(root, principal, product, first_room, grant)!
		defer { next.close() }
		checkpoint('installed ' + next.call('version', 'billing')!)!
		next.close()
		checkpoint('clean')!
		restored := base.start(root, principal, product, first_room, grant)!
		defer { restored.close() }
		second := base.start(root, principal, product, other_room, grant)!
		defer { second.close() }
		checkpoint('restored ' + restored.call('version', 'billing')!)!
		alias_base := base
		base.close()!
		restored.close()
		if late := alias_base.start(root, principal, product, first_room, grant) {
			late.close()
			return error('Closed base admitted worker')
		}
		checkpoint('held ' + second.call('version', 'billing')!)!
		second.close()
	}
	base.close()!
	base.close()!
	checkpoint('closed')!
}

fn main() {
	run() or {
		eprintln(err.msg())
		exit(1)
	}
}
