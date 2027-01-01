module main

// Private comparison fixture. Only synthetic identities are issued here.
// Exercise the real things registry, signed roles, editor and turn journal.
import context
import crypto.sha256
import hashish
import hashish.testing
import json2
import os
import time

const session = '38ab09a4-a3b4-4d2a-a345-2448f6884b40'
const schema = '{"type":"object","properties":{"markdown":{"type":"string"}},"required":[],"additionalProperties":false}'

struct Command {
	op       string
	who      string
	at       string
	doc      string
	name     string
	input    string
	role     string
	text     string
	rev      int
	request  string
	comments []hashish.VroomPassageComment
	edits    []hashish.VroomReviewEdit
}

struct Fixture {
	root    string
	host    testing.Host
	headers map[string]string
	turns   hashish.VroomTurns
	retired chan string
mut:
	homes map[string]string
	held  map[string]hashish.VroomEditor
}

fn identity(name string) string {
	return 'sha256:' + sha256.hexhash(name)
}

fn scope(root string, doc string, who string) hashish.VroomEditorScope {
	return hashish.VroomEditorScope{
		root: root
		product: 'billing'
		session: session
		document: doc
		principal: identity(who)
		kind: if who == 'worker' { 'agent' } else { 'person' }
	}
}

fn granted(allowed bool, home bool) hashish.VroomReviewGrant {
	return hashish.VroomReviewGrant{
		read: allowed
		allow: allowed
		epoch: 1
		expires_ms: 4102444800000
		home: home
	}
}

// The creation and retirement hooks run outside the person's held scope.
fn lifecycle(root string, doc string) !hashish.VroomEditor {
	return hashish.open_vroom_editor(scope(root, doc, 'hook'), fn (c hashish.VroomReviewCheck) hashish.VroomReviewGrant {
		return granted(c.action in ['read','create','retire'], false)
	})
}

fn register_kind(root string, things testing.TestThings, retired chan string, ctx context.Context) ! {
	spec := hashish.vroom_document_kind()
	things.bind_make_kind(testing.MakeKind{
		people: true
		name: spec.name
		at_least: spec.people
		input_schema: schema
		making: fn [root] (p testing.MakePreparation, _ context.Context) ! {
			fields := json2.decode[map[string]string](p.input)!
			lifecycle(root, p.thing)!.create(p.name, fields['markdown'])!
		}
		deleted: fn [root, retired] (id string, _ context.Context) ! {
			lifecycle(root, id)!.retire()!
			retired <- id
		}
	}, ctx)!
}

fn level(h testing.Host, header string, home string, id string) !string {
	actor := h.authenticate(header) or { return error('forbidden') }
	if actor.kind == 'worker' {
		if actor.id != home || home != 'planning' { return error('forbidden') }
		return 'editor'
	}
	ctx := context.background()
	return h.things_store(ctx)!.role_on(header, home, id, ctx)!.role
}

fn (f Fixture) bind(who string, id string) !hashish.VroomEditor {
	home := f.homes[id] or { return error('forbidden') }
	h := f.host
	header := f.headers[who] or { return error('forbidden') }
	return hashish.open_vroom_editor(scope(f.root, id, who), fn [h, header, home, id] (c hashish.VroomReviewCheck) hashish.VroomReviewGrant {
		role := level(h, header, home, id) or { return hashish.VroomReviewGrant{} }
		members := hashish.vroom_document_members(role)
		if 'read' !in members { return hashish.VroomReviewGrant{} }
		if c.action == 'send' {
			ctx := context.background()
			t := h.things_store(ctx) or { return hashish.VroomReviewGrant{} }
			room := t.role_at(header, home, ctx) or { return hashish.VroomReviewGrant{} }
			return granted(room.role in ['admin','editor','participant'], home == 'planning')
		}
		return granted(c.action == 'read' || ('write' in members && c.action in ['edit','write','type']), home == 'planning')
	})
}

fn (mut f Fixture) handle(c Command, ctx context.Context) !string {
	h := f.host
	t := h.things_store(ctx)!
	token := f.headers[c.who] or { return error('forbidden') }
	if c.op == 'kind' { return json2.encode(hashish.vroom_document_kind()) }
	if c.op == 'make' {
		holder := h.hold_workspace(token, c.at, ctx)!
		// The directory limits its RPCs to 1 MiB. For size tests, seed
		// the larger text through the editor before exposing its ID.
		large := c.input.len > 1000000
		id := holder.make_through(hashish.vroom_document_kind().name, c.name,
			if large { '{}' } else { c.input }, ctx) or {
			if err.msg().starts_with('invalid') { return error('invalid') }
			return err
		}
		f.homes[id] = c.at
		if large {
			body := json2.decode[map[string]string](c.input)!['markdown']
			f.bind(c.who, id)!.write(1, body) or {
				t.call('remove', json2.encode({'workspace': c.at, 'thing': id}), ctx)!
				f.wait_retired(id)!
				f.homes.delete(id)
				return err
			}
		}
		return json2.encode(id)
	}
	home := f.homes[c.doc] or { return error('forbidden') }
	if c.op == 'role' {
		actor := h.authenticate(token) or { return error('forbidden') }
		t.call('setRole', json2.encode({
			'workspace': json2.Any(home)
			'thing': c.doc
			'party': {'kind': json2.Any('person'), 'person': actor.id}
			'role': c.role
			'source': {'kind': json2.Any('manual')}
			'by': {'kind': json2.Any('manual')}
		}), ctx)!
		return 'null'
	}
	if c.op == 'remove' {
		t.call('remove', json2.encode({'workspace': home, 'thing': c.doc}), ctx)!
		f.wait_retired(c.doc)!
		return 'null'
	}
	if c.op == 'deleted' {
		hook := lifecycle(f.root, c.doc)!
		if _ := hook.view() { return error('missing retirement') }
		hook.retire()!
		return 'null'
	}
	key := c.who + '/' + c.doc
	if c.op == 'release' {
		if key !in f.held { return error('invalid/hold') }
		f.held.delete(key)
		return 'null'
	}
	if c.op == 'hold' {
		f.held[key] = f.bind(c.who, c.doc) or { return error('forbidden') }
		f.held[key].view()!
		return json2.encode(hashish.vroom_document_members(level(h, token, home, c.doc)!))
	}
	w := f.held[key] or { return error('invalid/hold') }
	match c.op {
		'reload' {
			h.reload_people(ctx)!
			register_kind(f.root, h.things_store(ctx)!, f.retired, ctx)!
			return 'null'
		}
		'delta' { return json2.encode(w.delta(c.rev)!) }
		'read' { return json2.encode(w.view()!) }
		'edit' { return json2.encode(w.replace_passages(c.edits)!) }
		'write' { return json2.encode(w.write(c.rev, c.text)!) }
		'type' { return json2.encode(w.type_at(c.rev, 0, 0, c.text)!) }
		'send' {
			id := w.send_comments(c.request, c.rev, c.comments, f.turns) or {
				if c.who == 'worker' { return error('forbidden') }
				if home != 'planning' { return error('invalid/noSession') }
				if t.role_at(token, home, ctx)!.role in ['viewer', 'none'] {
					return error('forbidden/mayNotSend')
				}
				return err
			}
			request := c.doc + ':' + id
			f.turns.answer(request) or {
				f.turns.step()!
				f.turns.answer(request)!
			}
			return json2.encode(id)
		}
		'entries' {
			mut entries := []json2.Any{}
			for row in f.turns.view()!.as_map()['submissions']!.as_array() {
				item := row.as_map()
				request := item['requestId']!.str()
				if !request.starts_with(c.doc + ':') { continue }
				if item['status']!.str() != 'done' { return error('unanswered') }
				f.turns.answer(request)!
				entries << w.sent_entry(request.all_after(':'), f.turns)!
			}
			return json2.encode(entries)
		}
		else { return error('invalid/command') }
	}
}

fn (f Fixture) wait_retired(id string) ! {
	select {
		completed := <-f.retired {
			if completed != id { return error('retired wrong document') }
		}
		15 * time.second { return error('cleanup stalled') }
	}
}

fn run(root string) ! {
	ctx := context.background()
	h := testing.test_server(testing.Options{
		plugins: [testing.people_plugin(testing.PeopleConfig{user: 'Anna', workspaces: ['planning','elsewhere']})!]
	})!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	retired := chan string{cap: 4}
	register_kind(root, t, retired, ctx)!
	people := {
		'anna': t.owner(ctx)!.person
		'ann': t.person('Ann', [t.pi], 'editor', ctx)!.person
		'leo': t.person('Leo', [t.pi, 'planning'], 'viewer', ctx)!.person
		'ben': t.person('Ben', [t.pi], 'viewer', ctx)!.person
		'zed': t.person('Zed', ['elsewhere'], 'editor', ctx)!.person
	}
	mut headers := {'worker': 'Bearer ' + h.token('worker', 'planning')!}
	for name, id in people { headers[name] = 'Bearer ' + h.token('person', id)! }
	q := hashish.open_vroom_turns(root, session, 'create', 'billing', hashish.VroomTurnHost{
		model: 'local'
		version: 1
		authorize: fn (action string, id string) bool { return action == 'model' && id == 'local' }
		generate: fn (_ json2.Any) !json2.Any { return {'answer': json2.Any('Seen.')} }
	}, [])!
	defer { q.close() }
	mut f := Fixture{root: root, host: h, headers: headers, turns: q, retired: retired}
	for {
		line := os.get_raw_line()
		if line.len == 0 { break }
		cmd := json2.decode[Command](line)!
		response := f.handle(cmd, ctx) or {
			println(json2.encode({'error': err.msg()}))
			flush_stdout()
			continue
		}
		println('{"value":' + response + '}')
		flush_stdout()
	}
}

fn main() {
	run(os.args[1]) or {
		eprintln(err)
		exit(1)
	}
}
