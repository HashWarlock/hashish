module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, render, str_field }
import json2
import os
import time

struct GrantCorpus {
	revision string
	start    i64
	cases    []GrantCase
}

struct GrantCase {
	parents map[string]string
	title   string
	suite   string
	minted  []string
	steps   []GrantStep
}

struct GrantStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

@[heap]
struct GrantClock {
mut:
	now  i64
	step i64
}

fn grant_host(mut clock GrantClock) !Host {
	return grant_tree(mut clock, map[string]string{})!
}

fn grant_tree(mut clock GrantClock, parents map[string]string) !Host {
	mut places := parents.keys()
	places.sort()
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:       'ann'
			parents:    parents
			workspaces: places
			now:        fn [mut clock] () i64 {
				n := clock.now
				clock.now += clock.step
				return n
			}
		})!]
	})!
}

fn grant_replace(data string, ids map[string]string) string {
	mut wire := data
	for ref, id in ids { wire = wire.replace(ref, id) }
	return wire
}

fn grant_step(host Host, t TestThings, method string, raw string, ctx context.Context) !string {
	args := thing_args(raw)!
	actor := str_field(args, 'actor')
	worker := str_field(args, 'worker')
	at := str_field(args, 'workspace')
	header := if worker != '' {
		'Bearer ' + host.token('worker', worker)!
	} else if actor != '' {
		'Bearer ' + host.token('person', actor)!
	} else {
		''
	}
	match method {
		'scope' { return json2.encode(t.scope_access(header, at, ctx)!) }
		'dock' { return json2.encode(t.session_grants(header, str_field(args, 'session'), ctx)!) }
		'workspace' {
			workspace := thing_args(t.read(method, raw, ctx)![0])!
			return encode({
				'private': field(workspace, 'private')
			})
		}
		'rolesAt' {
			mut roles := []json2.Any{}
			for line in t.read(method, raw, ctx)! {
				roles << json2.Any({
					'role': field(thing_args(line)!, 'role')
				})
			}
			return encode(json2.Any(roles))
		}
		'elevationsAt', 'elevationsOf' {
			return '[' + t.read(method, raw, ctx)!.join(',') + ']'
		}
		'takeBack' {
			if header == '' { return t.call(method, raw, ctx)! }
			t.take_back(header, at, encode(field(args, 'party')), ctx)!
			return 'null'
		}
		'moveReport' {
			report := thing_args(t.call(method, raw, ctx)!)!
			return encode({
				'parties': field(report, 'parties')
			})
		}
		'removePerson', 'removeGroup' {
			owner := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
			return t.people_call(owner, method, raw, ctx)!
		}
		'cutWorkspace' {
			t.cut_workspace(at, ctx)!
			return 'null'
		}
		'sweepCuts' {
			// The Pi grant adapter counts detached elevations. The V sweep
			// also removes child tombstones. Check both totals on disk.
			before := chord.read(host.runtime.dirs.state, record_scope, directory_object)!
			total := t.sweep_workspace_cuts(ctx)!
			after := chord.read(host.runtime.dirs.state, record_scope, directory_object)!
			removed := before.docs.keys().filter(it !in after.docs)
			grants := removed.filter(it.starts_with('detached/'))
			lines := removed.filter(it.starts_with('removed/'))
			assert total == grants.len + lines.len
			assert removed.len == grants.len + 2 * lines.len
			for key in lines {
				assert 'workspace/' + key.all_after('/') in removed
			}
			assert after.docs.keys().filter(it.starts_with('detached/')).len == 0
			return grants.len.str()
		}
		'expire' { return t.expire_elevations(ctx)!.str() }
		else { return t.call(method, raw, ctx)! }
	}
}

fn grant_revision(h Host) !int {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!.revision
}

fn replay_grant_case(trace GrantCase, start i64) ! {
	mut clock := &GrantClock{ now: start }
	mut host := grant_tree(mut clock, trace.parents)!
	defer { host.close() or {} }
	ctx := context.background()
	mut t := host.things_store(ctx)!
	mut ids := {
		trace.minted[0]: t.owner(ctx)!.person
	}
	mut sites := []string{}
	mut scopes := map[string]ScopeWatch{}
	mut pages := map[string]HeldWorkspace{}
	mut watches := map[string]SessionWatch{}
	defer {
		for _, watch in watches { watch.close() }
		for _, scope in scopes { scope.close() }
	}
	for i, step in trace.steps {
		raw := grant_replace(step.args, ids)
		where := trace.title + ' / ' + i.str() + ' / ' + step.method
		before := grant_revision(host)!
		if step.refused {
			if _ := grant_step(host, t, step.method, raw, ctx) {
				assert false, where
			}
			assert grant_revision(host)! == before, where
			continue
		}
		if step.method in ['clock', 'expire', 'restart'] {
			clock.now = people_time(field(thing_args(raw)!, 'now'))!
		}
		reply := match step.method {
			'clock' { 'null' }
			'shareRows', 'locatePerson', 'childCounts' {
				ask := thing_args(raw)!
				if raw !in pages {
					header := 'Bearer ' + host.token('person', str_field(ask, 'actor'))!
					pages[raw] = host.hold_workspace(header, str_field(ask, 'workspace'), ctx)!
				}
				w := pages[raw] or { return error(where) }
				match step.method {
					'shareRows' { '[' + w.share_rows(ctx)!.join(',') + ']' }
					'childCounts' { json2.encode(w.child_elevations(ctx)!) }
					else { w.locate_person(str_field(ask, 'person'), ctx)! }
				}
			}
			'holdScope', 'offered' {
				ask := thing_args(raw)!
				header := 'Bearer ' + host.token('person', str_field(ask, 'actor'))!
				if step.method == 'offered' {
					json2.encode(t.offered_workspaces(header, ctx)!)
				} else {
					at := str_field(ask, 'workspace')
					sites << at
					holder := t.watch_scope(header, at, ctx)!
					scopes[at] = holder
					json2.encode(holder.poll(ctx)!.role)
				}
			}
			'changedScopes' {
				mut events := []json2.Any{}
				mut walks := 0
				for site in sites {
					holder := scopes[site] or { return error(where) }
					update := holder.poll(ctx)!
					walks += update.walks
					for role in update.changes {
						events << json2.Any({
							'workspace': json2.Any(site)
							'role':      role
						})
					}
				}
				assert walks <= field(thing_args(raw)!, 'maxWalks').int()
				println('Scope change | ' + walks.str() + ' walks for ' + events.len.str() + ' changed roles among ' + sites.len.str() + ' observers')
				encode(json2.Any(events))
			}
			'elevated' {
				ask := thing_args(raw)!
				at := str_field(ask, 'at')
				rows := t.read('elevationsOf', encode({
					'party': field(ask, 'party')
				}), ctx)!
				json2.encode(rows.any(str_field(thing_args(it)!, 'at') == at))
			}
			'hold' {
				ask := thing_args(raw)!
				header := 'Bearer ' + host.token('person', str_field(ask, 'actor'))!
				watches[raw] = t.watch_session(header, str_field(ask, 'session'), ctx)!
				'null'
			}
			'dock' {
				holder := watches[raw] or { return error(where) }
				json2.encode(holder.poll(ctx)!)
			}
			'asks' {
				assert watches.len == 25
				t.session_refreshes().str()
			}
			'restart' {
				host.crash()!
				host = host.restart()!
				t = host.things_store(ctx)!
				snap := chord.read(host.runtime.dirs.state, record_scope, directory_object)!
				assert !snap.docs.keys().any(it.starts_with('elevation/'))
				'[]'
			}
			else {
				grant_step(host, t, step.method, raw, ctx) or { return error(where + ' / ' + err.msg()) }
			}
		}
		if step.method in ['makeWorkspace', 'makeGroup', 'createPerson', 'make'] {
			id := thing_json(reply)!.str()
			assert directory_id(id) && id !in ids.values()
			ids[trace.minted[ids.len]] = id
		}
		assert step.minted == ids.len, where
		expected := grant_replace(step.answer, ids)
		assert render(thing_json(reply)!, .canonical) == render(thing_json(expected)!, .canonical), where
		if step.method in ['moveReport', 'holdScope', 'offered', 'changedScopes', 'elevated',
			'shareRows', 'childCounts', 'locatePerson', 'scope', 'dock', 'hold', 'asks', 'workspace',
			'rolesAt', 'elevationsAt', 'elevationsOf'] {
			assert grant_revision(host)! == before, where
		}
	}
	assert ids.len == trace.minted.len
}

fn test_pinned_session_grants() ! {
	ref := json2.decode[GrantCorpus]($embed_file('testdata/session_grants.json').to_string(),
		strict: true
	)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.cases.filter(it.suite == 'world').len == 4
	assert ref.cases.filter(it.suite == 'store').len == 16
	assert ref.cases.filter(it.suite == 'dock').len == 8
	assert ref.cases.filter(it.suite == 'share').len == 6 && ref.cases.filter(it.suite == 'rail').len == 1
	mut steps, mut refused := 0, 0
	for trace in ref.cases {
		replay_grant_case(trace, ref.start)!
		steps += trace.steps.len
		refused += trace.steps.filter(it.refused).len
	}
	assert steps == 586 && refused == 10
	println('Session grants | 4 World, 16 store, 8 dock, 1 rail and 6 Share/Locate cases, 586 steps and 10 refusals matched')
}

fn grant_agent(session string) string {
	return '{"kind":"agent","session":"' + session + '"}'
}

fn grant_at(t TestThings, session string, at string, end i64) ! {
	t.call('elevate', '{"workspace":"' + at + '","party":' + grant_agent(session) + ',"by":{"kind":"manual"},"until":' + end.str() + '}', context.background())!
}

fn test_grant_timer_removes_only_due_rows_after_renewal() ! {
	host := test_server(Options{
		plugins: [people_plugin(PeopleConfig{ user: 'ann', workspaces: ['room', 'team', 'project'] })!]
	})!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	now := time.now().unix_milli()
	grant_at(t, 'room', 'team', now + 1000)!
	grant_at(t, 'room', 'team', now + 3600000)!
	grant_at(t, 'room', 'project', now + 1300)!
	// Read the actual Chord snapshot to avoid triggering on-demand expiry.
	mut swept := false
	for time.now().unix_milli() < now + 8000 {
		time.sleep(25 * time.millisecond)
		snap := chord.read(host.runtime.dirs.state, record_scope, directory_object)!
		assert 'elevation/team/agent/room' in snap.docs
		if 'elevation/project/agent/room' !in snap.docs {
			assert time.now().unix_milli() >= now + 1300
			swept = true
			break
		}
	}
	assert swept
	assert t.read('elevationsOf', '{"party":' + grant_agent('room') + '}', ctx)!.len == 1
	println('Live deadline worker removed the nearer grant and preserved the renewal.')
}

fn make_grant_space(t TestThings, at string, name string) !string {
	return thing_json(t.call('makeWorkspace', '{"kind":"test.area","workspace":"' + at + '","name":"' + name + '","input":{},"by":{"kind":"manual"}}', context.background())!)!.str()
}

fn test_workspace_system_rows_stale_moves_and_committed_expiry() ! {
	mut clock := &GrantClock{ now: 100 }
	host := grant_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	root := make_grant_space(t, 'pi', 'Team')!
	project := make_grant_space(t, root, 'Project')!
	maker := t.person('Ada', [], '', ctx)!.person
	who := encode(directory_party(maker))
	base := '{"kind":"test.session","workspace":"' + project + '","name":"Session","input":{},"by":' + who + '}'
	rev := grant_revision(host)!
	session := thing_json(t.call('makeWorkspace', base, ctx)!)!.str()
	assert grant_revision(host)! == rev + 1
	q := '{"workspace":"' + session + '"}'
	line := thing_args(t.read('workspace', q, ctx)![0])!
	assert field(line, 'showsThings') == json2.Any(false) && str_field(field(line, 'opensWith').as_map(), 'view') == 'test.view'
	roles := t.read('rolesAt', '{"at":"' + session + '"}', ctx)!
	assert roles.len == 2
	for i, raw in roles {
		role := thing_args(raw)!
		assert field(role, 'source') == field(role, 'by')
		assert thing_key(field(role, 'source'), false)! == ['system/own-agents', 'system/maker'][i]
		assert str_field(role, 'role') == ['editor', 'admin'][i]
		assert thing_key(field(role, 'party'), true)! == ['agent/' + session, 'person/' + maker][i]
	}
	retry := '{"workspace":"' + project + '","parent":"' + root + '","to":"' + root + '"}'
	assert field(thing_args(t.call('moveWorkspace', retry, ctx)!)!, 'roles').int() == 0
	for invalid in [retry.replace('"to":"' + root + '"', '"to":"' + project + '"'),
		retry.replace('"parent":"' + root + '"', '"parent":"pi"'),
		retry.replace('"to":"' + root + '"', '"to":"' + session + '"')] {
		if _ := t.call('moveWorkspace', invalid, ctx) {
			assert false
		}
	}
	if _ := make_grant_space(t, session, 'Nested') {
		assert false
	}
	for origin in ['owner', 'maker', 'own-agents'] {
		if _ := t.call('setRole', '{"workspace":"' + project + '","party":' + who + ',"role":"admin","source":{"kind":"system","as":"' + origin + '"},"by":{"kind":"manual"}}', ctx) {
			assert false
		}
	}
	assert grant_revision(host)! == rev + 1
	grant_at(t, session, root, 0)!
	t.call('elevate', '{"workspace":"' + root + '","party":' + who + ',"until":200,"by":{"kind":"manual"}}', ctx)!
	key := 'Bearer ' + host.token('person', maker)!
	before := grant_revision(host)!
	clock.now = 199
	clock.step = 1
	if _ := t.take_back(key, root, grant_agent(session), ctx) {
		assert false
	}
	clock.step = 0
	assert clock.now == 201 && grant_revision(host)! == before
	assert t.expire_elevations(ctx)! == 1
	assert t.read('elevationsAt', '{"at":"' + root + '"}', ctx)!.len == 1
	other := make_grant_space(t, 'pi', 'Other')!
	t.call('moveWorkspace', retry.replace('"to":"' + root + '"', '"to":"' + other + '"'), ctx)!
	next := host.restart()!
	defer { next.close() or {} }
	r := next.things_store(ctx)!
	assert r.read('children', '{"parent":"' + root + '"}', ctx)!.len == 0
	assert str_field(thing_args(r.read('children', '{"parent":"' + other + '"}', ctx)![0])!, 'workspace') == project
	if _ := r.session_grants(key, session, ctx) {
		assert false
	}
	new_key := 'Bearer ' + next.token('person', maker)!
	held := r.session_grants(new_key, session, ctx)!
	assert held.len == 1 && held[0].place == '' && !held[0].take_back
	println('System roles, move retries, expiry at commit and stale sign-ins passed.')
}

fn test_dock_missed_expiry_rechecks_access_and_redacts_cut_places() ! {
	mut clock := &GrantClock{ now: 100 }
	host := grant_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	area := make_grant_space(t, 'pi', 'Area')!
	external := make_grant_space(t, area, 'External')!
	s := make_grant_space(t, 'pi', 'Session')!
	ann := t.person('Ann', [s], 'admin', ctx)!.person
	leo := t.person('Leo', [], '', ctx)!.person
	grant_at(t, s, external, 0)!
	actor := encode(directory_party(ann))
	t.call('elevate', '{"workspace":"' + external + '","party":' + actor + ',"by":{"kind":"manual"},"until":200}', ctx)!
	key := 'Bearer ' + host.token('person', ann)!
	w := t.watch_session(key, s, ctx)!
	assert w.poll(ctx)![0].take_back
	clock.now = 200
	redacted := w.poll(ctx)!
	assert redacted[0].place == '' && !redacted[0].take_back
	assert t.session_refreshes() == 1
	clock.now = 99
	assert w.poll(ctx)!.len == 0
	clock.now = 150
	assert w.poll(ctx)![0].place == 'External'
	t.call('removeWorkspace', '{"workspace":"' + area + '"}', ctx)!
	assert w.poll(ctx)!.len == 0
	grant_at(t, s, 'pi', 0)!
	t.call('elevate', '{"workspace":"' + s + '","party":' + encode(directory_party(leo)) + ',"by":{"kind":"manual"},"until":250}', ctx)!
	limited := t.watch_session('Bearer ' + host.token('person', leo)!, s, ctx)!
	assert limited.poll(ctx)!.len == 1
	clock.now = 250
	if _ := limited.poll(ctx) {
		assert false
	}
	clock.now = 200
	if _ := limited.poll(ctx) {
		assert false
	}
	limited.close()
	w.close()
	w.close()
	if _ := w.poll(ctx) {
		assert false
	}
	println('Held session dock rechecked clock changes, cut subtree and reader expiry.')
}

fn test_crash_at_cut_never_restores_authority_or_a_private_label() ! {
	mut clock := &GrantClock{ now: 500 }
	host := grant_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	root := make_grant_space(t, 'pi', 'Root')!
	away := make_grant_space(t, root, 'Restricted')!
	session := make_grant_space(t, 'pi', 'My room')!
	owner := t.owner(ctx)!.person
	key := 'Bearer ' + host.token('person', owner)!
	grant_at(t, session, away, 600)!
	w := t.watch_session(key, session, ctx)!
	assert w.poll(ctx)![0].take_back
	clock.now = 499
	if _ := t.call('setPrivate', '{"workspace":"' + session + '","private":false}', ctx) {
		assert false
	}
	clock.now = 550
	t.cut_workspace(root, ctx)!
	pending := w.poll(ctx)!
	assert pending.len == 1 && pending[0].place == '' && !pending[0].take_back
	assert t.read('elevationsOf', '{"party":' + grant_agent(session) + '}', ctx)!.len == 0
	assert t.read('workspace', '{"workspace":"' + away + '"}', ctx)!.len == 0
	if _ := t.scope_access('Bearer ' + host.token('worker', session)!, away, ctx) {
		assert false
	}
	interrupted := chord.read(host.runtime.dirs.state, record_scope, directory_object)!
	assert 'detached/' + away + '/agent/' + session in interrupted.docs
	assert !interrupted.docs.keys().any(it.starts_with('elevation/'))
	host.crash()!
	next := host.restart()!
	defer { next.close() or {} }
	r := next.things_store(ctx)!
	after := chord.read(next.runtime.dirs.state, record_scope, directory_object)!
	assert !after.docs.keys().any(it.starts_with('detached/'))
	if _ := w.poll(ctx) {
		assert false
	}
	assert r.session_grants('Bearer ' + next.token('person', owner)!, session, ctx)!.len == 0
	assert r.sweep_workspace_cuts(ctx)! == 0
	println('Cut removed authority immediately. Restart drained the remaining redacted reference.')
}

fn test_signed_share_read_revocation_and_unknown_path_privacy() ! {
	mut clock := &GrantClock{ now: 500 }
	host := grant_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	visible := make_grant_space(t, 'pi', 'Seen')!
	secret := make_grant_space(t, 'pi', 'Hidden')!
	child := make_grant_space(t, visible, 'Restricted')!
	t.call('setPrivate', '{"workspace":"' + child + '","private":true}', ctx)!
	user := t.person('Bob', [visible], 'editor', ctx)!.person
	principal := 'Bearer ' + host.token('person', user)!
	reader := host.hold_workspace(principal, visible, ctx)!
	grant_at(t, secret, visible, 0)!
	assert reader.child_elevations(ctx)!.len == 0
	rows := reader.share_rows(ctx)!
	assert rows.any(it.contains('"unnamed":true'))
	assert !rows.any(it.contains('Hidden'))
	if _ := reader.locate_person('nobody', ctx) {
		assert false
	}
	t.call('unsetRole', '{"workspace":"' + visible + '","party":' + encode(directory_party(user)) + '}', ctx)!
	if _ := reader.share_rows(ctx) {
		assert false
	}
	if _ := reader.locate_person(user, ctx) {
		assert false
	}
	if _ := reader.child_elevations(ctx) {
		assert false
	}
	println('Share, Locate and child counts rejected a stale holder and hid the private label.')
}

fn test_grant_watch_cost_at_25_sessions() ! {
	if os.getenv('HASHISH_SESSION_BENCH') != '1' { return }
	mut clock := &GrantClock{ now: 1700000000000 }
	host := grant_host(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	owner := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	area := make_grant_space(t, 'pi', 'Team')!
	mut sites := []string{}
	for i in 0 .. 25 { sites << make_grant_space(t, area, 'Room ' + i.str())! }
	grant_at(t, sites[0], area, 0)!
	mut watches := []SessionWatch{}
	defer {
		for w in watches { w.close() }
	}
	for site in sites { watches << t.watch_session(owner, site, ctx)! }
	mut renew := []i64{}
	mut read := []i64{}
	mut timer := time.new_stopwatch()
	for i in 0 .. 35 {
		prior := t.session_refreshes()
		end := clock.now + 3600000 + i
		timer.restart()
		grant_at(t, sites[0], area, end)!
		write_us := timer.elapsed().microseconds()
		timer.restart()
		rows := watches[0].poll(ctx)!
		read_us := timer.elapsed().microseconds()
		assert rows.len == 1 && rows[0].until == end
		assert t.session_refreshes() == prior + 1
		if i >= 5 {
			renew << write_us
			read << read_us
		}
	}
	println('25 sessions | renew us ' + json2.encode(renew))
	println('25 sessions | poll us ' + json2.encode(read))
}
