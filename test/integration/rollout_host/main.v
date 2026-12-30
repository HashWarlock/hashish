module main

import hashish
import json2
import os
import time

const actor = 'sha256:' + '7'.repeat(64)
const billing = 'billing'
const room_a = '3b385249-9a25-411b-bd4d-2bfa341756bc'
const room_b = 'eabd6ad3-447a-4019-a5a8-e6d559ecf570'
const hidden_room = '55555555-0000-0000-0000-333333333333'
const denied = 'Private Vroom plugin unavailable'

fn require(ok bool, msg string) ! {
	if !ok { return error('Unexpected ' + msg) }
}

fn checkpoint(message string) ! {
	println(message)
	flush_stdout()
	if os.get_raw_line().trim_space() != 'resume' { return error('No acknowledgment') }
}

fn reject_update(host hashish.VroomPluginHost, revision int, spec hashish.VroomPluginSpec) ! {
	before := host.revision()
	if _ := host.apply(revision, spec) {
		return error('Update accepted')
	} else {
		require(err.msg() == denied && host.revision() == before, 'update disclosure')!
	}
}

fn reject_call(host hashish.VroomPluginHost, room string, member string) ! {
	if _ := host.call(room, member, billing) {
		return error('Call accepted')
	} else {
		require(err.msg() == denied, 'call disclosure')!
	}
}

fn snapshot(host hashish.VroomPluginHost, revision int, tag string, count int) ! {
	require(host.revision() == revision, 'revision')!
	mut pids := []string{}
	for room in [room_a, room_b] {
		require(host.call(room, 'version', billing)! == tag, 'version')!
		member := if tag == 'v1' { 'legacy' } else { 'details' }
		require(host.call(room, member, billing)! == member, 'active method')!
		reject_call(host, room, if tag == 'v1' { 'details' } else { 'legacy' })!
		require(host.call(room, 'check', billing)! == tag + '/' + count.str(), 'dispatch count')!
		pids << host.call(room, 'process', billing)!
	}
	require(pids[0] != pids[1], 'shared process')!
	checkpoint(tag + ' ' + pids.join(' '))!
}

// Pause a grant callback before admission or the final disclosure. The
// second room can call during a reader, never during an update.
fn interleave(mode string, host hashish.VroomPluginHost, second hashish.VroomPluginSpec,
	barrier chan bool, resume chan bool) ! {
	answers := chan int{cap: 1}
	if mode == 'close-update' {
		spawn fn [answers, host, second] () {
			next := host.apply(1, second) or {
				answers <- if err.msg() == denied { 0 } else { -1 }
				return
			}
			answers <- next
		}()
	} else {
		spawn fn [answers, host] () {
			value := host.call(room_a, 'check', billing) or {
				answers <- if err.msg() == denied { 0 } else { -1 }
				return
			}
			answers <- if value == 'v1/1' { 1 } else { -1 }
		}()
	}
	select {
		_ := <-barrier {
		}
		12 * time.second {
			return error('Missing grant check')
		}
	}
	reject_update(host, 1, second)!
	reject_call(host, room_a, 'version')!
	if mode == 'close-update' {
		reject_call(host, room_b, 'version')!
	} else {
		require(host.call(room_b, 'check', billing)! == 'v1/1', 'independent room')!
	}
	if mode != 'overlap' {
		host.close()
		host.close()
		reject_call(host, room_b, 'version')!
	}
	resume <- true
	select {
		value := <-answers {
			require(value == if mode == 'overlap' { 1 } else { 0 }, 'late answer')!
		}
		18 * time.second {
			return error('Pending operation lost')
		}
	}
	if mode == 'overlap' {
		require(host.apply(1, second)! == 2, 'retry')!
		require(host.call(room_b, 'version', billing)! == 'v2', 'retry delivery')!
	} else {
		require(host.revision() == 1, 'closed revision')!
	}
}

fn run() ! {
	mode := os.args[1]
	root := os.getwd()
	scratch := os.join_path(root, 'scratch')
	one := hashish.VroomPluginSpec{
		name:    'ext.release'
		members: ['version', 'process', 'check', 'legacy']
		digest:  os.args[2]
	}
	two := hashish.VroomPluginSpec{ ...one, members: ['version', 'process', 'check', 'details'], digest: os.args[3] }
	bad := hashish.VroomPluginSpec{ ...two, members: ['version'] }
	rooms := [room_a, room_b]
	origin := hashish.VroomPluginOrigin{
		source: 'git:git.example.test/org/release'
		allow:  ['git:git.example.test/org/*']
	}
	mut grants := map[string]string{}
	for room in rooms {
		for spec in [one, two, bad] {
			grants[hashish.vroom_plugin_binding(actor, billing, room, spec)!] = room
			grants[hashish.vroom_plugin_host_binding(origin, actor, billing, room, spec)!] = room
		}
	}
	new_key := hashish.vroom_plugin_host_binding(origin, actor, billing, room_a, two)!
	counters := chan int{cap: 1}
	publishing := chan bool{cap: 1}
	barrier := chan bool{cap: 1}
	resume := chan bool{cap: 1}
	revoke := chan bool{cap: 1}
	access := fn [grants, new_key, mode, counters, publishing, barrier, resume, revoke] (user string,
		product string, room string, name string, key string, method string) i64 {
		if user != actor || product != billing || name != 'ext.release' || grants[key] != room
			|| method !in ['', 'version', 'process', 'check', 'legacy', 'details'] {
			return 0
		}
		if revoke.len > 0 && room == room_a { return 0 }
		mut wait := false
		if key == new_key && method == '' && counters.len > 0 {
			left := <-counters
			if left == 1 {
				if mode == 'close-update' {
					wait = true
				} else {
					return 0
				}
			} else {
				counters <- left - 1
			}
		}
		if room == room_a && method == 'check' && mode in ['overlap', 'close-call'] {
			if publishing.len == 0 { publishing <- true } else { wait = true }
		}
		if wait {
			barrier <- true
			select {
				_ := <-resume {
				}
				10 * time.second {
					return 0
				}
			}
		}
		return time.now().unix() + 120
	}
	if mode == 'scope' {
		// An invalid origin must be refused before the grant callback, a
		// child launch or even a worker lock file in the product.
		wrong := hashish.VroomPluginOrigin{ ...origin, source: 'git:git.example.test/other/release' }
		unexpected := fn (u string, p string, r string, n string, k string, m string) i64 {
			panic('Untrusted source reached grant lookup')
		}
		if extra := hashish.open_vroom_plugin_host(root, scratch, actor, billing, rooms, wrong, one, unexpected) {
			extra.close()
			return error('Untrusted source')
		}
		require(!os.exists(os.join_path(root, '.hashstack')), 'early lock')!
		different := hashish.VroomPluginOrigin{ ...origin, source: 'git:git.example.test/org/other' }
		if extra := hashish.open_vroom_plugin_host(root, scratch, actor, billing, rooms, different, one, access) {
			extra.close()
			return error('Another source reused a grant')
		}
		for invalid in [[]string{}, [room_a, room_a], [room_a, hidden_room]] {
			if extra := hashish.open_vroom_plugin_host(root, scratch, actor, billing, invalid, origin, one, access) {
				extra.close()
				return error('Invalid scope')
			}
		}
		block := hashish.start_vroom_plugin(root, actor, billing, room_b, one, access)!
		if extra := hashish.open_vroom_plugin_host(root, scratch, actor, billing, rooms, origin, one, access) {
			extra.close()
			return error('Contested group')
		}
		require(block.call('version', billing)! == 'v1', 'other owner')!
		block.close()
	}
	host := hashish.open_vroom_plugin_host(root, scratch, actor, billing, rooms, origin, one, access)!
	defer { host.close() }
	alias_host := host
	reject_call(host, hidden_room, 'version')!
	if extra := hashish.start_vroom_plugin(root, actor, billing, room_a, one, access) {
		extra.close()
		return error('Lost address')
	}
	match mode {
		'deployment' { panel_deployment(root, host, one, two)! }
		'apply' {
			base := hashish.vroom_server_base()
			snapshot(host, 1, 'v1', 1)!
			reject_update(host, 1, two)! // no matching installation
			snapshot(host, 1, 'v1', 2)!
			reject_update(host, 1, bad)! // child reports different methods
			snapshot(host, 1, 'v1', 3)!
			counters <- 4 // final publication check, after both rooms started
			reject_update(host, 1, two)!
			require(counters.len == 0, 'missing late check')!
			snapshot(host, 1, 'v1', 4)!
			updated := base.apply(host, 1, two)!
			require(updated.revision == 2 && updated.reloaded && !updated.restart_needed, 'live edit')!
			snapshot(alias_host, 2, 'v2', 1)!
			reject_update(host, 1, one)!
			same := base.apply(host, 2, two)!
			require(same.revision == 2 && !same.reloaded && !same.restart_needed, 'idempotent change')!
			snapshot(host, 2, 'v2', 2)!
			require(host.apply(2, one)! == 3, 'switch back')!
			snapshot(host, 3, 'v1', 1)!
			require(host.apply(3, two)! == 4, 'fourth revision')!
			snapshot(alias_host, 4, 'v2', 1)!
		}
		'close-update', 'close-call', 'overlap' {
			if mode == 'close-update' { counters <- 4 }
			checkpoint('install')!
			interleave(mode, host, two, barrier, resume)!
		}
		'scope' {
			revoke <- true
			reject_update(host, 1, one)!
			reject_call(host, room_a, 'version')!
			require(host.call(room_b, 'version', billing)! == 'v1', 'unrelated grant')!
			_ := <-revoke
			require(host.apply(1, one)! == 2, 'repair retired child')!
			require(host.call(room_a, 'version', billing)! == 'v1', 'repaired')!
		}
		'loss' {
			if _ := host.call(room_a, 'check', 'exit-during-check') {
				return error('Unexpected reply')
			} else {
				require(err.msg() == denied, 'lost child error')!
			}
			reject_call(host, room_a, 'check')!
			if extra := hashish.start_vroom_plugin(root, actor, billing, room_a, one, access) {
				extra.close()
				return error('Dead child surrendered group address')
			}
			require(host.call(room_b, 'version', billing)! == 'v1', 'peer after exit')!
			require(host.apply(1, one)! == 2, 'explicit recovery')!
			require(host.call(room_a, 'check', billing)! == 'v1/1', 'previous request replayed')!
		}
		'switches' {
			mut times := []i64{}
			for i in 0 .. 10 {
				tag := if i % 2 == 0 { 'v2' } else { 'v1' }
				checkpoint('swap ' + tag)!
				next := if tag == 'v2' { two } else { one }
				timer := time.new_stopwatch()
				require(host.apply(i + 1, next)! == i + 2, 'fresh revision')!
				times << timer.elapsed().nanoseconds()
				for id in rooms {
					require(host.call(id, 'check', billing)! == tag + '/1', 'duplicate activation')!
				}
			}
			checkpoint('changed ' + json2.encode(times))!
		}
		'timing' {
			mut times := []i64{}
			for i in 0 .. 110 {
				timer := time.new_stopwatch()
				require(host.apply(1, one)! == 1, 'steady revision')!
				if i >= 10 { times << timer.elapsed().nanoseconds() }
			}
			checkpoint('timing ' + json2.encode(times))!
		}
		else { return error('Unknown scenario') }
	}
	host.close()
	alias_host.close()
	reject_call(alias_host, room_a, 'version')!
	installed := if mode in ['scope', 'timing', 'loss', 'switches'] { one } else { two }
	again := hashish.start_vroom_plugin(root, actor, billing, room_a, installed, access)!
	again.close()
	checkpoint('closed')!
}

fn main() {
	run() or {
		eprintln(err.msg())
		exit(1)
	}
}
