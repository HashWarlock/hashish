module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, render, str_field }
import json2
import time

struct ArchiveTrace {
	revision string
	start    i64
	cases    []CutCase
}

struct CutCase {
	line   int
	title  string
	minted []string
	steps  []CutStep
}

struct CutStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

struct ArchiveReplay {
	host    Host
	store   TestThings
	entered chan bool   = chan bool{cap: 1}
	release chan bool   = chan bool{cap: 1}
	done    chan string = chan string{cap: 1}
mut:
	ids     map[string]string
	holds   map[int]HeldWorkspace
	headers map[int]string
	boards  map[int]HeldBoard
	delayed bool
}

fn archive_host() !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:       'ann'
			workspaces: ['s1']
			now:        fn () i64 { return 1700000000000 }
		})!]
	})!
}

fn archive_state(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn (r &ArchiveReplay) bind_archive(raw string) string {
	mut out := raw
	for placeholder, id in r.ids { out = out.replace(placeholder, id) }
	return out
}

fn (r &ArchiveReplay) archive_header(args map[string]json2.Any) !string {
	kind := if 'worker' in args { 'worker' } else { 'person' }
	return 'Bearer ' + r.host.token(kind, str_field(args, kind))!
}

fn (r &ArchiveReplay) pause_seed(raw string, after bool) {
	t := r.store
	entered := r.entered
	release := r.release
	done := r.done
	spawn fn [t, entered, release, done, raw, after] () {
		ctx := context.background()
		stop := fn [entered, release] (_ context.Context) ! {
			entered <- true
			select {
				_ := <-release {
				}
				30 * time.second {
					return error('missing release')
				}
			}
		}
		if after {
			t.deliver_made(raw, fn [stop] (_ MadeTask, c context.Context) ! { stop(c)! }, ctx) or {
				done <- err.msg()
				return
			}
		} else {
			t.seed_item('initial', raw, stop, ctx) or {
				done <- err.msg()
				return
			}
		}
		done <- ''
	}()
}

fn (r &ArchiveReplay) await_pause() ! {
	select {
		_ := <-r.entered {
			return
		}
		reason := <-r.done {
			return error('hook failed before entering ' + reason)
		}
		30 * time.second {
			return error('hook entry timeout')
		}
	}
}

fn (r &ArchiveReplay) resume_seed() ! {
	r.release <- true
	select {
		reason := <-r.done {
			if reason != '' { return error(reason) }
		}
		30 * time.second {
			return error('hook completion timeout')
		}
	}
}

fn (r &ArchiveReplay) archive_rows(method string) !string {
	docs := archive_state(r.host)!.docs
	mut rows := []json2.Any{}
	mut names := docs.keys()
	names.sort()
	for key in names {
		if method == 'places' && key.starts_with('thing/') {
			value := docs[key] or { return error('missing item') }
			doc := value.as_map()
			rows << json2.Any({
				'thing':     field(doc, 'thing')
				'workspace': field(doc, 'workspace')
			})
		} else if method == 'workspaceIds' && key.starts_with('workspace/') {
			rows << json2.Any({
				'workspace': json2.Any(key.all_after('/'))
			})
		}
	}
	if method == 'workspaceIds' {
		rows << json2.Any({
			'workspace': json2.Any('pi')
		})
	}
	return encode(json2.Any(rows))
}

fn (mut r ArchiveReplay) archive_step(s CutStep, raw string, ctx context.Context) !string {
	args := thing_args(raw)!
	id := field(args, 'id').int()
	at := str_field(args, 'workspace')
	thing := str_field(args, 'thing')
	t := r.store
	match s.method {
		'hold' {
			header := r.archive_header(args)!
			h := r.host.hold_workspace(header, at, ctx)!
			r.holds[id] = h
			r.headers[id] = header
			if thing != '' { r.boards[id] = h.hold_board(thing, ctx)! }
			return 'true'
		}
		'heldState', 'heldName', 'canMove', 'archiveWorkspace', 'staged' {
			h := r.holds[id] or { return error('unbound handle') }
			if s.method == 'heldState' {
				allowed := if board := r.boards[id] { board.present(ctx) } else { h.present(ctx) }
				return if allowed { '"live"' } else { '"failed"' }
			}
			if s.method == 'heldName' {
				info := thing_args(t.workspace_info(r.headers[id], h.at, ctx)!)!
				return encode(field(info, 'name'))
			}
			if s.method == 'canMove' { return h.rights(ctx)!.move.str() }
			if s.method == 'staged' {
				remove := h.stage_removal(at, ctx)!
				return encode({
					'workspace': json2.Any(remove.workspace)
					'parent':    remove.parent
				})
			}
			return h.edit(s.method, encode({
				'workspace': json2.Any(at)
				'archived':  field(args, 'archived')
			}), ctx)!
		}
		'removeWorkspace' {
			if 'id' in args {
				h := r.holds[id] or { return error('unbound handle') }
				h.stage_removal(at, ctx)!.commit(ctx)!
				return 'null'
			}
			return t.call(s.method, raw, ctx)!
		}
		'archiveStamp' { return t.archived_at(at, ctx)!.str() }
		'archivedOf' {
			ids := field(args, 'workspaces').as_array().map(it.str())
			return json2.encode(t.archived_of(ids, ctx)!)
		}
		'setArchived' {
			if 'caller' in args {
				header := r.archive_header(field(args, 'caller').as_map())!
				h := r.host.hold_workspace(header, str_field(args, 'parent'), ctx)!
				return h.edit('archiveWorkspace', encode({
					'workspace': json2.Any(at)
					'archived':  field(args, 'archived')
				}), ctx)!
			}
			return t.call(s.method, raw, ctx)!
		}
		'making' {
			r.pause_seed(raw, false)
			r.await_pause()!
			r.delayed = true
			return 'null'
		}
		'make' {
			if r.delayed {
				r.delayed = false
				r.resume_seed()!
				return error('unexpected late success')
			}
			return t.call(s.method, raw, ctx)!
		}
		'madeStart', 'madeDone' {
			if s.method == 'madeStart' {
				r.pause_seed(thing, true)
				r.await_pause()!
			} else {
				r.resume_seed()!
			}
			return '[' + t.made_pending(ctx)!.join(',') + ']'
		}
		'moved' {
			t.call('moveWorkspace', raw, ctx)!
			snapshot := archive_state(r.host)!
			row := snapshot.docs['workspace/' + at] or { return error('missing move') }
			return encode(field(row.as_map(), 'parent'))
		}
		'places', 'workspaceIds' { return r.archive_rows(s.method)! }
		'machineOwner' { return json2.encode(t.owner(ctx)!) }
		else { return t.call(s.method, raw, ctx)! }
	}
}

fn replay_cut(c CutCase) ! {
	ctx := context.background()
	host := archive_host()!
	defer { host.close() or {} }
	store := host.things_store(ctx)!
	mut r := ArchiveReplay{
		host:  host
		store: store
		ids:   {
			c.minted[0]: store.owner(ctx)!.person
		}
	}
	for i, s in c.steps {
		label := 'archive ' + c.line.str() + ' #' + i.str() + ' ' + s.method
		raw := r.bind_archive(s.args)
		before := archive_state(host)!.revision
		answer := r.archive_step(s, raw, ctx) or {
			assert s.refused, label + ' ' + err.msg() + ' ' + raw
			if s.method == 'archiveWorkspace' || (s.method == 'setArchived' && 'caller' in thing_args(raw)!) {
				assert err.msg() == thing_json(s.answer)!.str(), label + ' ' + err.msg() + ' ' + s.answer
			} else {
				assert err.msg() == unavailable, label + ' ' + err.msg()
			}
			assert archive_state(host)!.revision == before && r.ids.len == s.minted, label
			continue
		}
		assert !s.refused, label + ' accepted ' + raw
		if s.minted > r.ids.len {
			assert s.minted == r.ids.len + 1, label
			id := thing_json(answer)!.str()
			assert directory_id(id) && id !in r.ids.values(), label
			r.ids[c.minted[r.ids.len]] = id
		}
		expected := r.bind_archive(s.answer)
		assert render(thing_json(answer)!, .canonical) == render(thing_json(expected)!, .canonical), label + ' ' + answer + ' expected ' + expected
		if s.method in ['heldState', 'heldName', 'hold', 'archiveStamp', 'archivedOf', 'making',
			'madeStart', 'staged', 'places', 'workspaceIds', 'canMove', 'machineOwner'] {
			assert archive_state(host)!.revision == before, label
		}
	}
	assert r.ids.len == c.minted.len && store.made_pending(ctx)!.len == 0
}

fn test_pinned_archive_callbacks() ! {
	data := json2.decode[ArchiveTrace]($embed_file('testdata/workspace_archive.json').to_string(),
		strict: true
	)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && data.start == 1700000000000
	assert data.cases.map(it.line) == [860, 901, 927, 968, 1006, 1031, 1705, 1720]
	mut count := 0
	mut refused := 0
	for c in data.cases {
		replay_cut(c)!
		count += c.steps.len
		refused += c.steps.filter(it.refused).len
	}
	assert count == 140 && refused == 14
	println('Workspace archive | 8 original callbacks, 140 steps, 14 refusals')
}

fn cut_area(t TestThings, at string) !string {
	return thing_json(t.call('makeWorkspace', '{"kind":"test.area","workspace":"' + at + '","name":"Team","input":{},"by":{"kind":"manual"}}', context.background())!)!.str()
}

fn cut_item(t TestThings, at string) !string {
	return thing_json(t.call('make', '{"kind":"test.seeded","workspace":"' + at + '","name":"Memo","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', context.background())!)!.str()
}

fn cut_owner(h Host, at string) !HeldWorkspace {
	ctx := context.background()
	t := h.things_store(ctx)!
	return h.hold_workspace('Bearer ' + h.token('person', t.owner(ctx)!.person)!, at, ctx)!
}

fn cut_change(w HeldWorkspace, at string, hide bool) ! {
	w.edit('archiveWorkspace', encode({
		'workspace': json2.Any(at)
		'archived':  hide
	}), context.background())!
}

fn cut_ack(_ MadeTask, _ context.Context) ! {}

fn test_archive_retry_clock_and_staged_parent() ! {
	mut host := archive_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	one := cut_area(t, 'pi')!
	other := cut_area(t, 'pi')!
	kid := cut_area(t, one)!
	p := cut_owner(host, one)!
	cut_change(p, kid, true)!
	stamp := t.archived_at(kid, ctx)!
	n := archive_state(host)!.revision
	cut_change(p, kid, true)!
	assert archive_state(host)!.revision == n && t.archived_at(kid, ctx)! == stamp
	cut_change(p, kid, false)!
	before := archive_state(host)!.revision
	cut_change(p, kid, false)!
	assert archive_state(host)!.revision == before
	host.crash()!
	host = host.restart()!
	fresh := host.things_store(ctx)!
	again := cut_owner(host, one)!
	cut_change(again, kid, true)!
	assert fresh.archived_at(kid, ctx)! == stamp + 1
	cut_change(again, kid, false)!
	stale := again.stage_removal(kid, ctx)!
	fresh.call('moveWorkspace', encode({
		'parent':    json2.Any(one)
		'workspace': kid
		'to':        other
	}), ctx)!
	version := archive_state(host)!.revision
	if _ := stale.commit(ctx) {
		assert false
	} else {
		assert err.msg() == 'invalid/notWorkspaceBelow'
	}
	assert archive_state(host)!.revision == version && fresh.archived_at(kid, ctx)! == 0
	editor := fresh.person('Ada', [other], 'editor', ctx)!.person
	child := host.hold_workspace('Bearer ' + host.token('person', editor)!, other, ctx)!
	pending := child.stage_removal(kid, ctx)!
	owner := cut_owner(host, other)!
	owner.set_role(editor, 'participant', '', ctx)!
	changed := archive_state(host)!.revision
	if _ := pending.commit(ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/notGiven'
	}
	assert archive_state(host)!.revision == changed
	owner.stage_removal(kid, ctx)!.commit(ctx)!
	if _ := fresh.archived_at(kid, ctx) {
		assert false
	}
	println('Archive retries | repeated writes quiet, clock monotone after restart, moved child and demoted caller denied')
}

fn test_durable_pending_made_recovery() ! {
	mut host := archive_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	team := cut_area(t, 'pi')!
	a := cut_area(t, team)!
	b := cut_area(t, team)!
	id := cut_item(t, a)!
	t.call('move', encode({
		'from':      json2.Any(a)
		'workspace': b
		'thing':     id
	}), ctx)!
	root := cut_owner(host, team)!
	if _ := t.deliver_made(id, fn (_ MadeTask, _ context.Context) ! {
		return error('sensitive callback details')
	}, ctx) {
		assert false
	}
	raw := t.made_pending(ctx)!
	assert raw.len == 1 && !raw[0].contains('sensitive') && field(thing_args(raw[0])!, 'attempts').int() == 1
	mut r := ArchiveReplay{ host: host, store: t }
	r.pause_seed(id, true)
	r.await_pause()!
	version := archive_state(host)!.revision
	if _ := t.deliver_made(id, cut_ack, ctx) {
		assert false
	}
	for target in [a, b] {
		if _ := cut_change(root, target, true) {
			assert false
		} else {
			assert err.msg() == 'invalid/stillMaking'
		}
	}
	assert archive_state(host)!.revision == version
	host.crash()!
	host = host.restart()!
	fresh := host.things_store(ctx)!
	if _ := r.resume_seed() {
		assert false
	}
	assert fresh.made_pending(ctx)! == raw && archive_state(host)!.revision == version
	fresh.deliver_made(id, fn [a, id] (task MadeTask, _ context.Context) ! {
		assert task.workspace == a && task.thing == id && task.attempts == 1
	}, ctx)!
	assert fresh.made_pending(ctx)!.len == 0
	if _ := fresh.deliver_made(id, cut_ack, ctx) {
		assert false
	}
	owner := cut_owner(host, team)!
	cut_change(owner, a, true)!
	cut_change(owner, b, true)!
	assert fresh.archived_at(b, ctx)! > fresh.archived_at(a, ctx)!
	println('Pending made | one claimant, retry count, both homes protected, stale completion denied and restart acknowledged')
}

fn test_removing_a_pending_item_and_racing_writers() ! {
	host := archive_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	team := cut_area(t, 'pi')!
	root := cut_owner(host, team)!
	pending := cut_area(t, team)!
	id := cut_item(t, pending)!
	r := ArchiveReplay{ host: host, store: t }
	r.pause_seed(id, true)
	r.await_pause()!
	root.stage_removal(pending, ctx)!.commit(ctx)!
	n := archive_state(host)!.revision
	if _ := r.resume_seed() {
		assert false
	}
	assert t.made_pending(ctx)!.len == 0 && archive_state(host)!.revision == n
	mut archived := 0
	for _ in 0 .. 8 {
		kid := cut_area(t, team)!
		remove := root.stage_removal(kid, ctx)!
		begin := chan bool{cap: 2}
		results := chan string{cap: 2}
		before := archive_state(host)!.revision
		spawn fn [begin, results, remove, ctx] () {
			_ := <-begin
			remove.commit(ctx) or {
				results <- err.msg()
				return
			}
			results <- 'removed'
		}()
		spawn fn [begin, results, kid, root] () {
			_ := <-begin
			cut_change(root, kid, true) or {
				results <- err.msg()
				return
			}
			results <- 'archived'
		}()
		begin <- true
		begin <- true
		outcomes := [<-results, <-results]
		assert 'removed' in outcomes
		assert 'archived' in outcomes || 'invalid/notWorkspaceBelow' in outcomes
		expected := int('archived' in outcomes)
		assert archive_state(host)!.revision == before + 1 + expected
		if _ := t.archived_at(kid, ctx) {
			assert false
		}
		archived += expected
	}
	println('Archive races | removed item ignored its late hook, 8 cuts completed, ' + archived.str() + ' archives committed first')
}

fn test_archive_measurements() ! {
	host := archive_host()!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	team := cut_area(t, 'pi')!
	w := cut_owner(host, 'pi')!
	mut a := []i64{}
	mut b := []i64{}
	for _ in 0 .. 7 { cut_area(t, team)! }
	for i in 0 .. 35 {
		mut watch := time.new_stopwatch()
		cut_change(w, team, true)!
		archive := watch.elapsed().microseconds()
		watch.restart()
		cut_change(w, team, false)!
		restore := watch.elapsed().microseconds()
		if i >= 5 {
			a << archive
			b << restore
		}
	}
	println('8 workspaces | archive us ' + a.str())
	println('8 workspaces | restore us ' + b.str())
}
