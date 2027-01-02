module roomreviews

import hashish.internal.contracts
import hashish.internal.model { encode, parse_json, sha, str_field }
import json2
import os
import rand
import time

const review_pin = '24110871cb139a4a4cfb77fcec32cc6ceb147708'

struct ToolTrace {
	tool    string
	args    string
	result  string
	failure string
}

struct ToolScript {
	index  int
	events []ToolTrace
}

struct WorkerTape {
	revision   string
	workspace  string
	viewed     string
	replayable []string
	cases      []ToolScript
}

fn worker_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-docs-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn worker_scope(root string) WorkerScope {
	return WorkerScope{root, 'dispatch', '00000000-0000-0000-0000-000000000010',
		'00000000-0000-0000-0000-000000000010', sha('session agent')}
}

fn review_person(scope WorkerScope, id string) !Editor {
	return open(Scope{scope.root, scope.product, scope.workspace, id, 'person', sha('reviewer')},
		fn (_ Check) Grant {
			return Grant{read: true, allow: true, home: true, epoch: 1, expires_ms: 4102444800000}
		})!
}

fn approved_worker(scope WorkerScope) !DocumentWorker {
	return document_worker(scope, fn [scope] (q WorkerCheck) WorkerGrant {
		if q.product != scope.product || q.session != scope.session || q.workspace != scope.workspace
			|| q.principal != scope.principal || !model.valid_uuid(q.document) { return WorkerGrant{} }
		return WorkerGrant{
			role: if q.session == q.workspace { 'editor' } else { 'viewer' }
			member: true
			work: true
			approved: true
			context: true
			epoch: 7
			expires_ms: 4102444800000
		}
	})!
}

fn (w DocumentWorker) make_fixture(name string, body string) !string {
	out := w.execute(document_prefix + 'make', encode({'name': json2.Any(name), 'markdown': body}))!
	reply := parse_json(out)!.as_map()
	assert reply.len == 1
	id := str_field(reply, 'document')
	assert model.valid_uuid(id)
	return id
}

fn (w DocumentWorker) read_fixture(id string) !string {
	reply := parse_json(w.execute(document_prefix + 'read', encode({'document': json2.Any(id)}))!)!.as_map()
	assert reply.len == 1 && 'markdown' in reply
	return str_field(reply, 'markdown')
}

fn test_pinned_document_worker() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomreviews/pi-worker.json').to_string()
	tape := json2.decode[WorkerTape](data, strict: true)!
	assert tape.revision == review_pin && tape.cases.len == 8
	root := worker_root()!
	defer { os.rmdir_all(root) or {} }
	binding := worker_scope(root)
	assert binding.session == tape.workspace
	mut count := 0
	for index, script in tape.cases {
		assert script.index == index
		mut scope := binding
		mut old := ''
		mut id := ''
		for event in script.events {
			count++
			// Reconstruct the worker on every operation. Nothing in the
			// next call can depend on a live editor or retained text.
			if event.tool == 'seed' {
				fields := parse_json(event.args)!.as_map()
				scope = WorkerScope{...binding, workspace: str_field(fields, 'workspace')}
				assert scope.workspace == tape.viewed
				id = str_field(parse_json(event.result)!.as_map(), 'document')
				old = id
				review_person(scope, id)!.create(str_field(fields, 'name'), str_field(fields, 'markdown'))!
				continue
			}
			w := approved_worker(scope)!
			assert w.tools().len == 4
			assert w.tools().filter(w.replay_safe(it)) == tape.replayable
			args := if old == '' { event.args } else { event.args.replace(old, id) }
			if event.tool == 'person' {
				fields := worker_arguments(args)!
				assert str_field(fields, 'document') == id
				review_person(scope, id)!.edit(worker_edits(fields)!)!
				continue
			}
			if event.tool == 'mention' {
				fields := parse_json(args)!.as_map()
				part := w.mention(str_field(fields, 'document'), fields['bytes'] or { panic('budget') }.int(),
					fields['lines'] or { panic('budget') }.int())!
				expected := parse_json(event.result)!.as_map()
				assert part.text == str_field(expected, 'text') && part.cut == str_field(expected, 'cut')
				continue
			}
			if event.failure != '' {
				if _ := w.execute(event.tool, args) {
					assert false
				} else {
					assert err.msg() == event.failure.replace(old, id)
				}
				continue
			}
			out := w.execute(event.tool, args)!
			if event.tool == document_prefix + 'make' {
				old = str_field(parse_json(event.result)!.as_map(), 'document')
				id = str_field(parse_json(out)!.as_map(), 'document')
				assert model.valid_uuid(id) && old != '' && old != id
				assert out == event.result.replace(old, id)
			} else {
				assert out == event.result
			}
		}
	}
	assert count == 25
}

fn edit_in_background(w DocumentWorker, id string, old string, next string) string {
	item := json2.Any({'old': json2.Any(old), 'new': next})
	args := encode({'document': json2.Any(id), 'edits': [item]})
	return w.execute(document_prefix + 'edit', args) or { err.msg() }
}

fn test_parallel_worker_edits_and_private_drafts() ! {
	root := worker_root()!
	defer { os.rmdir_all(root) or {} }
	scope := worker_scope(root)
	w := approved_worker(scope)!
	id := w.make_fixture('Release', 'first second')!
	person := review_person(scope, id)!
	request := person.note('', 1, 6, 12, 'private reviewer text')!
	a := spawn edit_in_background(w, id, 'first', 'One')
	b := spawn edit_in_background(w, id, 'second', 'Two')
	one := a.wait()
	two := b.wait()
	assert one == '{}' && two == '{}'
	fresh := approved_worker(scope)!
	assert fresh.read_fixture(id)! == 'One Two'
	assert fresh.mention(id, 500, 20)!.text == 'Text now:\nOne Two'
	view := person.view()!
	assert view.request == request && view.notes.len == 1 && view.revision == 3
	assert view.notes[0].text == 'private reviewer text'
	// No successful prefix of a rejected replacement batch may leak.
	invalid := '{"document":"' + id + '","edits":[{"old":"One","new":"1"},{"old":"missing","new":"2"}]}'
	if _ := fresh.execute(document_prefix + 'edit', invalid) { assert false }
	assert fresh.read_fixture(id)! == 'One Two'
	assert person.view()!.revision == 3
}

struct WorkerGate {
mut:
	epoch    i64 = 1
	calls    int
	change   int
	approved bool = true
	work     bool = true
	share    bool = true
	role     string = 'editor'
	expires  i64 = 4102444800000
}

fn test_live_document_grant_rotation_and_scope() ! {
	root := worker_root()!
	defer { os.rmdir_all(root) or {} }
	scope := worker_scope(root)
	mut gate := &WorkerGate{}
	w := document_worker(scope, fn [mut gate] (_ WorkerCheck) WorkerGrant {
		gate.calls++
		if gate.calls == gate.change { gate.epoch++ }
		return WorkerGrant{true, gate.work, gate.approved, gate.share, gate.role, gate.epoch, gate.expires}
	})!
	id := w.make_fixture('Delivery', 'Before')!
	args := '{"document":"' + id + '","markdown":"After"}'
	// Admission, open, transaction start and release all call the broker.
	gate.change = gate.calls + 4
	if _ := w.execute(document_prefix + 'write', args) { assert false }
	assert gate.epoch == 2 && w.read_fixture(id)! == 'Before'
	gate.change = gate.calls + 4
	if _ := w.mention(id, 100, 3) { assert false }
	assert gate.epoch == 3
	gate.share = false
	if _ := w.mention(id, 100, 3) { assert false }
	assert w.read_fixture(id)! == 'Before'
	gate.role = 'participant'
	if _ := w.make_fixture('More', '') { assert false }
	assert w.execute(document_prefix + 'write', args)! == '{}'
	gate.role = 'viewer'
	if _ := w.execute(document_prefix + 'write', args) { assert false }
	assert w.read_fixture(id)! == 'After'
	gate.role = 'none'
	if _ := w.read_fixture(id) { assert false }
	gate.role = 'admin'
	gate.work = false
	if _ := w.read_fixture(id) { assert false }
	gate.work = true
	gate.approved = false
	if _ := w.read_fixture(id) { assert false }
	gate.approved = true
	gate.expires = 1
	if _ := w.read_fixture(id) { assert false }
	another := approved_worker(WorkerScope{...scope, product: 'billing'})!
	if _ := another.read_fixture(id) { assert false }
	other := approved_worker(WorkerScope{...scope, workspace: rand.uuid_v4()})!
	if _ := other.read_fixture(id) { assert false }
	assert !w.str().contains(scope.principal) && !w.str().contains(root)
}

fn test_document_tool_envelope_and_size_limits() ! {
	root := worker_root()!
	defer { os.rmdir_all(root) or {} }
	scope := worker_scope(root)
	w := approved_worker(scope)!
	id := w.make_fixture('Workspace', 'A😀\nB\n')!
	full := '{"document":"' + id + '","edits":[' + '{"old":"a","new":"b"},'.repeat(99)
		+ '{"old":"a","new":"' + ':,'.repeat(300) + '"}]}'
	assert worker_edits(worker_arguments(full)!)!.len == 100
	if _ := worker_arguments('{"edits":[' + '"",'.repeat(404) + '""]}') { assert false }
	for raw in ['{}', '[]', 'null', '{"name":1}', '{"name":""}', '{"name":true}',
		'{"name":"A","name":"B"}', '{"name":"A","\\u006Eame":"B"}',
		'{"name":"A","markdown":false}', '{"name":"A","markdown":{}}', '{"name":"A","workspace":".."}',
		'{"name":"A","document":"' + id + '"}', '{"name":"A","root":"/"}', '{"name":"A","role":"admin"}',
		'{"name":"A","unexpected":[[[]]]}', '{"name":"A","markdown":"\\u0000"}', '{"name":"A"}{}'] {
		if _ := w.execute(document_prefix + 'make', raw) { assert false, raw }
	}
	for verb in ['read','write','edit','make','erase'] {
		if _ := w.execute(document_prefix + verb, '{"document":"' + id + '","workspace":"' + scope.session + '"}') {
			assert false
		}
	}
	for edits in ['[]','[{}]','[{"old":"","new":"1"}]','[{"old":"B","new":1}]',
		'[{"old":"B","new":""},{"old":"B","new":"1"}]', '[{"old":"B","new":"1","root":"x"}]',
		'[' + '{"old":"B","new":"B"},'.repeat(100) + '{"old":"B","new":"B"}]'] {
		raw := '{"document":"' + id + '","edits":' + edits + '}'
		if _ := w.execute(document_prefix + 'edit', raw) { assert false }
	}
	assert w.read_fixture(id)! == 'A😀\nB\n'
	assert w.mention(id, 14, 4)!.text == 'Text now:\n'
	assert w.mention(id, 15, 4)!.text == 'Text now:\nA😀'
	assert w.mention(id, 51200, 3)!.text == 'Text now:\nA😀\nB'
	assert w.mention(id, 51200, 4)!.text == 'Text now:\nA😀\nB\n'
	for bad in [-1, 0, 9, 51201] {
		if _ := w.mention(id, bad, 5) { assert false }
	}
	if _ := w.mention(id, 100, 2001) { assert false }
	if _ := w.mention(id, 100, 1) { assert false }
	if _ := w.make_fixture('Large', '€'.repeat(800000)) { assert false }
	assert w.read_fixture(id)! == 'A😀\nB\n'
}

fn test_document_worker_role_and_operation_matrix() {
	spec := document_kind()
	assert spec.name == spec.plugin + '.document'
	assert spec.people == 'editor' && spec.agents == 'editor'
	for role in ['none', 'unregistered', ''] {
		assert document_members(role).len == 0
	}
	assert 'send' in document_members('viewer') && 'edit' !in document_members('viewer')
	assert 'write' in document_members('participant')
	for rank in -1 .. 6 {
		for op in -1 .. 6 {
			for mask in 0 .. 32 {
				member, work, enabled := mask & 1 != 0, mask & 2 != 0, mask & 4 != 0
				context, bound := mask & 8 != 0, mask & 16 != 0
				level := if op == 2 { 2 } else if op == 3 { 3 } else { 1 }
				want := member && work && enabled && bound && (op != 4 || context)
					&& op in 1 .. 5 && rank >= level && rank <= 4
				assert contracts.document_worker_allowed(rank, op, member, work, enabled,
					context, bound, 4, 1, 2) == want
			}
		}
	}
}

fn test_measure_document_worker() ! {
	if os.getenv('HASHISH_DOCUMENT_WORKER_BENCH') != '1' { return }
	root := worker_root()!
	defer { os.rmdir_all(root) or {} }
	scope := worker_scope(root)
	w := approved_worker(scope)!
	id := w.make_fixture('Dispatch', 'Plan\n' + 'Delivery status\n'.repeat(256))!
	read := '{"document":"' + id + '"}'
	mut edits := []i64{}
	mut reads := []i64{}
	mut mentions := []i64{}
	for i in 0 .. 110 {
		first := if i % 2 == 0 { 'Plan' } else { 'Done' }
		last := if i % 2 == 0 { 'Done' } else { 'Plan' }
		edit := '{"document":"' + id + '","edits":[{"old":"' + first + '","new":"' + last + '"}]}'
		mut timer := time.new_stopwatch()
		answer := w.execute(document_prefix + 'edit', edit)!
		write_ns := timer.elapsed().nanoseconds()
		timer.restart()
		reply := w.execute(document_prefix + 'read', read)!
		read_ns := timer.elapsed().nanoseconds()
		timer.restart()
		part := w.mention(id, 1024, 12)!
		mention_ns := timer.elapsed().nanoseconds()
		assert answer == '{}' && reply.contains(last) && part.text.starts_with('Text now:\n' + last)
		assert part.text.len <= 1024 && part.text.split('\n').len == 12 && part.cut != ''
		if i >= 10 {
			edits << write_ns
			reads << read_ns
			mentions << mention_ns
		}
	}
	for name, sample in {'edit': edits, 'read': reads, 'mention': mentions} {
		order := sample.sorted()
		assert order.len == 100 && order[0] > 0
		println('document ' + name + ' ns p50=${order[49]} p95=${order[94]} p99=${order[98]}')
	}
}
