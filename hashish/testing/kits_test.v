module testing

import crypto.sha256
import json2
import time

struct Scenario {
	fault   string
	passed  []string
	skipped []string
	failed  []string
}

struct KitSuite {
	name   string
	labels []string
	rows   []Scenario
}

struct KitReference {
	revision string
	suites   []KitSuite
}

struct Activity {
mut:
	starts   int
	cleanups int
	holds    int
	releases int
	files    int
}

fn test_match_pinned_interface_suites() ! {
	data := $embed_file('@VMODROOT/hashish/testing/testdata/pi-interface-kits.json').to_string()
	ref := json2.decode[KitReference](data)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.suites.map(it.rows.len) == [13, 10, 27]
	mut count := 0
	mut faults := 0
	mut skips := 0
	for suite in ref.suites {
		for row in suite.rows {
			mut log := &Activity{}
			report := exercise_suite(suite.name, row.fault, mut log) or {
				assert err is CaseFailure
				if err is CaseFailure {
					assert err.name == suite.name
					assert err.report.failed.len > 0
					faults++
					err.report
				} else {
					return err
				}
			}
			assert report.passed == row.passed, row.fault
			assert report.skipped == row.skipped, row.fault
			assert report.failed == row.failed, row.fault
			assert log.starts == suite.labels.len
			assert log.starts == log.cleanups
			assert log.releases == log.holds
			assert log.files == 0
			count += log.starts
			skips += report.skipped.len
		}
	}
	assert count == 368
	assert faults == 42
	assert skips == 1
	println('Matched 368 Pi outcomes across 50 adapters. All 42 faulty adapters failed the expected cases.')
}

fn exercise_suite(name string, fault string, mut log Activity) !CaseReport {
	match name {
		'machine' {
			return machine_connector_cases(name, fn [fault, mut log] () !MachineUnderTest {
				log.starts++
				return model_machine(fault, mut log)
			})
		}
		'vault' {
			return vault_backend_cases(name, fn [fault, mut log] () !VaultUnderTest {
				log.starts++
				return model_vault(fault, mut log)
			})
		}
		'model-provider' {
			return model_provider_cases(name, fn [fault, mut log] () !ModelProviderUnderTest {
				log.starts++
				return model_provider(fault, mut log)
			})
		}
		else { return error('Unknown suite') }
	}
}

struct Connections {
mut:
	count int
}

fn model_machine(fault string, mut log Activity) MachineUnderTest {
	windows := fault in ['windows', 'share', 'drive-relative', 'bad-share']
	home := match fault {
		'windows' { 'C:/test' }
		'share' { '\\\\server\\test' }
		'drive-relative' { 'C:local' }
		'bad-share' { '\\\\server\\' }
		'relative' { 'home' }
		else { '/test' }
	}
	mut state := &Connections{}
	return MachineUnderTest{
		machine: 'test'
		cleanup: fn [mut log] () ! { log.cleanups++ }
		connect: fn [mut state, mut log, fault, windows, home] (id string) !MachineConnection {
			assert id == 'test'
			state.count++
			if state.count == 2 && fault == 'reconnect' { return error('unavailable') }
			log.holds++
			return MachineConnection{
				windows: windows
				home:    home
				hidden:  [if fault == 'hidden' { 'C:\\private' } else { home }]
				kind:    fn [fault, home] (path string) !string {
					assert path == home
					return if fault == 'folder' { 'file' } else { 'directory' }
				}
				exec:    fn [fault, home, windows] (cmd []string, cwd string) !CommandResult {
					assert cwd == home
					if windows {
						assert cmd == ['cmd', '/c', 'echo pi']
					} else {
						assert cmd == ['sh', '-c', 'echo pi; exit 3']
					}
					code := if fault == 'exit' {
						1
					} else if windows {
						0
					} else {
						3
					}
					return CommandResult{code, if fault == 'output' { 'px' } else { 'pi\r\n' }}
				}
				temp:    fn [mut log] (prefix string) !string {
					assert prefix == 'pi-roam-machine-kit-'
					log.files++
					return prefix + 'test'
				}
				join:    fn (dir string, file string) !string { return dir + '/' + file }
				write:   fn (path string, text string) ! {
					assert path.ends_with('/note.txt') && text == 'π on a machine\n'
				}
				read:    fn [fault] (_ string) !string {
					if fault == 'read' { return error('unreadable') }
					return 'π on a machine\n'
				}
				remove:  fn [mut log, fault] (_ string) ! {
					log.files--
					if fault == 'remove' { return error('busy') }
				}
				close:   fn [mut log] () ! { log.releases++ }
			}
		}
	}
}

struct TestKeys {
mut:
	keys map[string][]u8
}

fn model_vault(fault string, mut log Activity) VaultUnderTest {
	mut v := &TestKeys{}
	return VaultUnderTest{
		vaults:    ['one', 'two']!
		cleanup:   fn [mut log, mut v] () ! {
			log.cleanups++
			for _, mut key in v.keys { clear_key(mut key) }
		}
		provision: fn [mut v, fault] (id string) !string {
			if id !in v.keys || fault == 'replace' {
				n := if id in v.keys {
					3
				} else if id == 'one' || fault == 'shared' {
					1
				} else {
					2
				}
				size := if fault == 'size' { 31 } else { 32 }
				v.keys[id] = []u8{len: size, init: u8(n)}
			}
			key := v.keys[id] or { return error('missing') }
			fp := sha256.sum(key).hex()
			return if fault == 'uppercase' { fp.to_upper() } else { fp }
		}
		load:      fn [mut v, fault] (id string, fp string) ![]u8 {
			if key := v.keys[id] {
				if fault == 'ignore-fingerprint' || sha256.sum(key).hex() == fp {
					if fault == 'corrupt' { return []u8{len: 32, init: 7} }
					if fault == 'alias' { return key[..] }
					return key.clone()
				}
			} else if fault == 'provision-on-load' {
				return []u8{len: 32}
			}
			if fault == 'untyped' { return error('pi.secrets.key-missing') }
			return Refusal{ kind: .key_missing }
		}
	}
}

struct TestModel {
mut:
	status string = 'signedIn'
	live   CatalogTime
	cache  CacheSettings = default_cache
}

fn model_rows(fault string) []ModelRow {
	levels := match fault {
		'thinking' { ['low', 'off'] }
		'repeated' { ['off', 'off'] }
		'unknown' { ['fast'] }
		else { ['off', 'low', 'max'] }
	}
	mut rows := [ModelRow{'a', 'Alpha', levels},
		ModelRow{if fault == 'duplicate' { 'a' } else { 'b' }, 'Alpha', []},
		ModelRow{'c', '🙂', ['high']}, ModelRow{'d', '\ue000', []}]
	match fault {
		'order' { rows.reverse_in_place() }
		'tie' { rows[0], rows[1] = rows[1], rows[0] }
		'unicode' { rows[2], rows[3] = rows[3], rows[2] }
		else {}
	}
	return rows
}

fn model_provider(fault string, mut log Activity) ModelProviderUnderTest {
	bound := fault != 'unbound'
	live := fault !in ['static', 'static-accept']
	mut p := &TestModel{ live: if live { .pending } else { .absent } }
	return ModelProviderUnderTest{
		request: if bound { ModelRequest{'a', 'v1'} } else { none }
		cleanup: fn [mut log] () ! { log.cleanups++ }
		hold:    fn [mut p, fault, bound, live, mut log] (role ProviderRole) !ProviderHandle {
			if role == .outsider && fault != 'outsider' { return error('denied') }
			log.holds++
			owner := role == .maker
			reader := role == .reader
			agent := role == .agent
			auth := fn [fault, bound] (req ModelRequest) !AuthFields {
				if bound && req.model == '' && fault != 'missing' {
					return Refusal{ kind: .needs_model }
				}
				if bound && req.model != '' && req.revision != 'v1' && fault != 'stale' {
					return Refusal{ kind: .stale }
				}
				return AuthFields{ env: fault == 'env', headers: fault !in ['empty', 'env'] }
			}
			login := fn [mut p, fault] (attempt string) ! {
				assert attempt == 'no-such-attempt'
				if fault == 'fake-sign' { return }
				if fault == 'signed-out' { p.status = 'signedOut' }
				return error('invalid')
			}
			refresh := fn [mut p, fault, live] () ! {
				if !live && fault != 'static-accept' { return error('nothing to refresh') }
				if fault != 'pending' { p.live = .refreshed }
			}
			change := fn [mut p, fault] (patch CachePatch) !CacheSettings {
				prior := if fault == 'reset' { default_cache } else { p.cache }
				p.cache = CacheSettings{
					retention: patch.retention or { prior.retention }
					warm:      patch.warm or { prior.warm }
				}
				return p.cache
			}
			return ProviderHandle{
				observe:   fn [mut p, fault, reader, agent] (_ Observation) !ProviderState {
					return ProviderState{
						provider_type: 'test'
						provider_name: 'Test'
						catalog:       'listed'
						status:        p.status
						more_after:    fault == 'pages'
						rows:          model_rows(fault)
						refreshed_at:  if agent && fault == 'visibility' { .absent } else { p.live }
						cache:         if reader && fault == 'stale-cache' {
							default_cache
						} else {
							p.cache
						}
					}
				}
				authorize: if agent || (reader && fault == 'reader-auth') { auth } else { none }
				sign_in:   if owner || (reader && fault == 'reader-sign') { login } else { none }
				refresh:   if owner || (agent && fault == 'agent-refresh') { refresh } else { none }
				set_cache: if owner || (reader && fault == 'reader-cache') { change } else { none }
				release:   fn [mut log] () ! { log.releases++ }
			}
		}
	}
}

fn test_cleanup_and_error_boundaries() ! {
	mut log := &Activity{}
	if _ := model_provider_cases('Cleanup', fn [mut log] () !ModelProviderUnderTest {
		log.starts++
		p := model_provider('unbound', mut log)
		return ModelProviderUnderTest{
			...p
			cleanup: fn [mut log] () ! {
				log.cleanups++
				return error('private cleanup detail')
			}
		}
	}) {
		assert false
	} else {
		assert !err.msg().contains('private')
		assert err is CaseFailure
		if err is CaseFailure {
			assert err.report.skipped.len == 0 && err.report.passed.len == 0
			assert err.report.failed.len == 9 && err.report.failed.last() == 'revision'
		}
	}
	assert log.starts == 9 && log.cleanups == 9
	assert log.releases == log.holds
	if _ := machine_connector_cases('Machine', fn () !MachineUnderTest {
		return error('private host path')
	}) {
		assert false
	} else {
		assert err.msg() == 'Machine failed [home, command, file, hidden, reconnect]'
	}
}

struct KeyObserver {
mut:
	buffer []u8
}

fn test_rejected_loads_clear_bytes_and_check_error_kind() ! {
	mut observer := &KeyObserver{ buffer: []u8{len: 33, init: 9} }
	v := VaultUnderTest{
		vaults:    ['one', 'two']!
		provision: fn (_ string) !string { return '' }
		load:      fn [mut observer] (id string, _ string) ![]u8 {
			if id == 'two' { return Refusal{ kind: .stale } }
			return observer.buffer[..]
		}
	}
	assert !v.matches('one', '')!
	assert observer.buffer.all(it == 0)
	observer.buffer = []u8{len: 32, init: 8}
	assert !v.missing('one', '')
	assert observer.buffer.all(it == 0)
	assert !v.missing('two', '')
}

fn test_invalid_observations_release_the_hold() ! {
	mut log := &Activity{}
	p := ModelProviderUnderTest{
		hold: fn [mut log] (_ ProviderRole) !ProviderHandle {
			log.holds++
			return ProviderHandle{
				observe: fn (_ Observation) !ProviderState { return error('offline') }
				release: fn [mut log] () ! { log.releases++ }
			}
		}
	}
	if _ := p.state(.reader, .current) {
		assert false
	}
	assert !p.inspect(.maker, refresh_case)!
	assert !p.cache_case()!
	assert log.holds == 5
	assert log.holds == log.releases
}

fn test_suite_cost() ! {
	mut samples := map[string][]i64{}
	for name in ['machine', 'vault', 'model-provider'] {
		mut times := []i64{}
		for i in 0 .. 33 {
			mut log := &Activity{}
			clock := time.new_stopwatch()
			report := exercise_suite(name, 'normal', mut log)!
			ns := clock.elapsed().nanoseconds()
			assert report.passed.len > 0 && report.skipped.len == 0
			assert log.starts == log.cleanups && log.releases == log.holds
			if i >= 3 { times << ns }
		}
		samples[name] = times
	}
	println(json2.encode(samples))
}
