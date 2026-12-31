module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, str_field }
import json2
import os
import time

fn relocation_make(w HeldWorkspace, kind string, name string, ctx context.Context) !string {
	method := if workspace_maker(kind) { 'makeWorkspace' } else { 'makeThing' }
	return thing_json(w.edit(method, encode({
		'kind':  json2.Any(kind)
		'name':  name
		'input': map[string]json2.Any{}
	}), ctx)!)!.str()
}

fn relocation_args(child string, to string) string {
	return encode({
		'workspace': json2.Any(child)
		'to':        to
	})
}

fn relocation_revision(host Host) !int {
	return chord.read(host.runtime.dirs.state, record_scope, directory_object)!.revision
}

struct RelocationChoices {
mut:
	action  ?fn () !
	failed  bool
	invalid bool
	count   int
	seen    WorkspaceMoveScope
	links   map[string]string
}

fn (mut f RelocationChoices) answers(s WorkspaceMoveScope, ctx context.Context) ![]WorkspaceChoiceCount {
	if thing_cancelled(ctx) { return error(unavailable) }
	f.seen = s
	f.count++
	if act := f.action {
		f.action = none
		act()!
	}
	if f.failed { return error('private provider detail') }
	mut rows := []WorkspaceChoiceCount{}
	msg := WorkspaceChoiceLabel{ namespace: 'test', key: 'location' }
	for item in s.lost {
		mut n := 0
		for location, id in f.links {
			if id == item && (location in s.workspaces || location in s.things) { n++ }
		}
		if n > 0 { rows << WorkspaceChoiceCount{item, msg, n} }
	}
	if f.invalid { rows << WorkspaceChoiceCount{'elsewhere', msg, 1} }
	return rows
}

fn relocation_refused(w HeldWorkspace, child string, dest string, ctx context.Context) ! {
	before := relocation_revision(w.host)!
	if _ := w.move_report(child, dest, ctx) {
		assert false, 'unexpected report'
	}
	if _ := w.edit('moveWorkspace', relocation_args(child, dest), ctx) {
		assert false, 'unexpected write'
	}
	assert relocation_revision(w.host)! == before
}

fn test_signed_move_report_and_write() ! {
	ctx := context.background()
	mut data := &RelocationChoices{}
	reader := fn [mut data] (s WorkspaceMoveScope, request context.Context) ![]WorkspaceChoiceCount {
		return data.answers(s, request)
	}
	host := test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:            'Ann'
			now:             fn () i64 { return 1700000000000 }
			move_references: [WorkspaceMoveReader(reader)]
		})!]
	})!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	owner := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	root := host.hold_workspace(owner, 'pi', ctx)!
	a := relocation_make(root, 'test.area', 'A', ctx)!
	b := relocation_make(root, 'test.area', 'B', ctx)!
	left := host.hold_workspace(owner, a, ctx)!
	right := host.hold_workspace(owner, b, ctx)!
	w := relocation_make(left, 'test.area', 'W', ctx)!
	moving := host.hold_workspace(owner, w, ctx)!
	s1 := relocation_make(moving, 'test.leaf', 'S1', ctx)!
	s2 := relocation_make(moving, 'test.leaf', 'S2', ctx)!
	deeper := relocation_make(moving, 'test.area', 'Lower', ctx)!
	leaf := relocation_make(right, 'test.leaf', 'Leaf', ctx)!
	ada := t.person('Ada', [a, b], 'editor', ctx)!.person
	bob := t.person('Bob', [a], 'editor', ctx)!.person
	moving.set_role(ada, 'admin', '', ctx)!
	signed := 'Bearer ' + host.token('person', ada)!
	source := host.hold_workspace(signed, a, ctx)!
	seen := relocation_make(left, 'test.board', 'Seen', ctx)!
	hidden := relocation_make(left, 'test.board', 'Private title', ctx)!
	left.set_role(ada, 'none', hidden, ctx)!
	local := relocation_make(moving, 'test.board', 'Local', ctx)!
	remote := relocation_make(right, 'test.board', 'Other', ctx)!
	group := thing_json(left.edit('makeGroup', '{"name":"A group"}', ctx)!)!.str()
	moving.edit('setRole', '{"party":{"kind":"group","group":"' + group + '"},"role":"editor"}', ctx)!
	data.links = {
		s1:     seen
		s2:     hidden
		local:  seen
		remote: seen
	}
	start := relocation_revision(host)!
	report := source.move_report(w, b, ctx)!
	assert report.things == [WorkspaceLostThing{seen, 'test.board', 'Seen'}]
	assert report.unseen_things == 1
	assert !report.str().contains('Private title')
	assert report.parties.len == 1 && report.unseen_parties == 0
	assert str_field(report.parties[0], 'partyKey') == 'person/' + bob
	assert str_field(report.parties[0], 'name') == 'Bob'
	for key in ['extrasHere', 'owner', 'elevation'] {
		assert key !in report.parties[0]
	}
	assert !report.takes_nothing() && !report.archived_left_out
	assert report.group_uses == WorkspaceGroupUses{1, 0}
	assert report.choices.len == 2
	assert report.choices.any(it.thing == seen && it.count == 2)
	assert report.choices.any(it.thing == hidden && it.count == 1)
	assert data.seen.workspaces.len == 4 && data.seen.things == [local]
	assert w in data.seen.workspaces && deeper in data.seen.workspaces
	assert relocation_revision(host)! == start
	assert left.move_report(w, b, ctx)!.things.len == 2
	assert source.move_report(w, a, ctx)!.takes_nothing()
	assert data.count == 2
	if os.getenv('HASHISH_MOVE_BENCH') == '1' {
		for i in 0 .. 110 {
			timer := time.new_stopwatch()
			current := source.move_report(w, b, ctx)!
			elapsed := timer.elapsed().nanoseconds()
			assert current == report
			if i >= 10 { println('TIMING ' + elapsed.str()) }
		}
	}
	assert source.move_candidate(w, WorkspaceChild{ workspace: b }, true)
	assert !source.move_candidate(w, WorkspaceChild{ workspace: b }, false)
	assert !source.move_candidate(w, WorkspaceChild{ workspace: leaf, leaf: true }, true)
	for id in [a, w] {
		assert !source.move_candidate(w, WorkspaceChild{ workspace: id }, true)
	}
	for id in [w, deeper, leaf, 'missing'] { relocation_refused(source, w, id, ctx)! }
	if _ := source.move_report(w, deeper, ctx) {
		assert false
	} else {
		assert err.msg() == 'invalid/moveIntoItself'
	}
	if _ := source.move_report(w, leaf, ctx) {
		assert false
	} else {
		assert err.msg() == 'invalid/leafHoldsNoWorkspaces'
	}
	relocation_refused(right, w, a, ctx)!
	for key in ['parent', 'caller', 'by', 'actor', 'from', 'role'] {
		if _ := source.edit('moveWorkspace', '{"workspace":"' + w + '","to":"' + b + '","' + key + '":"pi"}', ctx) {
			assert false
		}
	}
	assert relocation_revision(host)! == start
	println('PASS signed move preview, title redaction, common party fields, group use, stored choices and refusals')
	moving.edit('archiveWorkspace', '{"workspace":"' + s2 + '","archived":true}', ctx)!
	partial := source.move_report(w, b, ctx)!
	assert partial.archived_left_out && partial.choices.len == 1 && s2 !in data.seen.workspaces
	assert partial.unseen_things == 1 && !partial.str().contains(hidden)
	moving.edit('archiveWorkspace', '{"workspace":"' + s2 + '","archived":false}', ctx)!
	assert !source.move_report(w, b, ctx)!.archived_left_out
	data.failed = true
	if _ := source.move_report(w, b, ctx) {
		assert false
	} else {
		assert err.msg() == 'unavailable/moveChoices'
	}
	data.failed = false
	data.invalid = true
	if _ := source.move_report(w, b, ctx) {
		assert false
	}
	data.invalid = false
	data.action = fn [right, ada, ctx] () ! { right.set_role(ada, 'viewer', '', ctx)! }
	if _ := source.move_report(w, b, ctx) {
		assert false
	}
	relocation_refused(source, w, b, ctx)!
	right.set_role(ada, 'editor', '', ctx)!
	moving.set_role(ada, 'editor', '', ctx)!
	relocation_refused(source, w, b, ctx)!
	moving.set_role(ada, 'admin', '', ctx)!
	left.set_role(ada, 'viewer', '', ctx)!
	relocation_refused(source, w, b, ctx)!
	left.set_role(ada, 'editor', '', ctx)!
	data.failed = true
	data.action = fn [right, ctx] () ! { right.edit('setName', '{"name":"New target"}', ctx)! }
	if _ := source.move_report(w, b, ctx) {
		assert false
	} else {
		assert err.msg() == unavailable
	}
	data.failed = false
	assert source.move_report(w, b, ctx)!.group_uses.roles == 1
	println('PASS archive and restore, failed and invalid references, revocation at all three locations and stale replies')
	before := relocation_revision(host)!
	result := thing_args(source.edit('moveWorkspace', relocation_args(w, b), ctx)!)!
	assert result['roles']!.int() == 1 && result['invites']!.int() == 0
	assert relocation_revision(host)! == before + 1
	host.reload_people(ctx)!
	snapshot, _, _, _ := moving.read_workspace(ctx)!
	assert snapshot.parent_of(w) == b && snapshot.parent_of(s1) == w
	assert role_key(w, 'group/' + group) !in snapshot.docs
	assert !snapshot.available_item(w, seen) && snapshot.available_item(w, local)
	assert snapshot.available_item(w, remote)
	relocation_refused(source, w, b, ctx)!
	next := host.hold_workspace(signed, b, ctx)!
	unchanged := relocation_revision(host)!
	assert next.move_report(w, b, ctx)!.takes_nothing()
	next.edit('moveWorkspace', relocation_args(w, b), ctx)!
	assert relocation_revision(host)! == unchanged
	replaced := relocation_make(left, 'test.defaults', 'Left default', ctx)!
	relocation_make(right, 'test.defaults', 'Right default', ctx)!
	sibling := relocation_make(left, 'test.area', 'Sibling', ctx)!
	assert !left.move_report(sibling, b, ctx)!.things.any(it.thing == replaced)
	assert left.move_report(sibling, root.at, ctx)!.things.any(it.thing == replaced)
	println('PASS inherited override replaced at destination, loss without replacement')
	println('PASS signed move, one persisted revision, group pruning, reload, stale parent and idempotent retry')
}
