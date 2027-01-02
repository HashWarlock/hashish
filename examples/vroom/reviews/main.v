module main

// Offline example. The launcher selects a synthetic identity and a private
// directory. The browser can only send commands for that document.
import crypto.sha256
import hashish
import json2
import os
import rand
import time

const session = '38ab09a4-a3b4-4d2a-a345-2448f6884b40'
const document = '16a02bad-cd71-4236-81ad-e172d4b43702'
const seed = 'Ship the **first** step.\n\nNext review.'

fn person(name string) string {
	return 'sha256:' + sha256.hexhash(name)
}

fn editor(root string, name string) !hashish.VroomEditor {
	if name !in ['anna', 'ben', 'agent', 'reader', 'team'] { return error('Unknown actor') }
	until := time.now().unix_milli() + 600000
	return hashish.open_vroom_editor(hashish.VroomEditorScope{
		root:      root
		product:   'billing'
		session:   session
		document:  document
		principal: person(name)
		kind:      if name == 'agent' { 'agent' } else { 'person' }
	}, fn [until] (check hashish.VroomReviewCheck) hashish.VroomReviewGrant {
		home := check.product == 'billing' && check.session == session && check.document == document
		agent := check.kind == 'agent' && check.principal == person('agent')
		author := check.kind == 'person' && check.principal == person('anna')
		peer := check.kind == 'person' && check.principal == person('ben')
		reader := check.kind == 'person' && check.principal == person('reader')
		team := check.kind == 'person' && check.principal == person('team')
		return hashish.VroomReviewGrant{
			read:       home && (agent || author || peer || reader || team)
			allow:      (agent && check.action in ['read', 'caret'])
				|| ((reader || team) && check.action in ['read', 'note', 'select', 'discard', 'send'])
				|| ((author || peer) && check.action in ['read', 'select', 'type', 'note', 'send',
					'discard'])
				|| (author && check.action in ['create', 'fold', 'edit'])
			epoch:      1
			expires_ms: until
			home:       home && !team
		}
	})!
}

fn queue(root string, mode string) !hashish.VroomTurns {
	return hashish.open_vroom_turns(root, session, mode, 'billing', hashish.VroomTurnHost{
		model:     'local'
		version:   1
		authorize: fn (action string, id string) bool { return action == 'model' && id == 'local' }
		generate:  fn (input json2.Any) !json2.Any {
			last := input.as_map()['messages']!.as_array().last().as_map()
			content := last['content']!
			message := if content is []json2.Any {
				if content.len != 2 { return error('Missing sender') }
				content[1].as_map()['text']!.str()
			} else { content.str() }
			if !message.contains('<text>') { return error('Missing note') }
			return {
				'answer': json2.Any('Review received')
			}
		}
	}, [])!
}

fn create(root string, w hashish.VroomEditor) ! {
	w.create('Billing release', seed)!
	q := queue(root, 'create')!
	q.close()
}

fn demo() ! {
	root := os.join_path(os.temp_dir(), 'vroom-review-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	anna := editor(root, 'anna')!
	ben := editor(root, 'ben')!
	create(root, anna)!
	id := anna.note('', 1, 11, 16, 'Verify the rollout plan')!
	ben.type_at(1, 0, 0, 'Ready. ')!
	anna.type_at(1, seed.len, seed.len, ' Monday.')!
	if ben.view()!.markdown != 'Ready. ' + seed + ' Monday.' { return error('Edit lost') }
	println('Billing  |  Two edits merged')
	anna.replace_passages([hashish.VroomReviewEdit{ old: 'Monday', new: 'Tuesday' }])!
	anna.fold()!
	reopened := editor(root, 'anna')!
	view := reopened.view()!
	if view.request != id || view.notes.len != 1 || view.notes[0].quote != 'first'
		|| ben.view()!.notes.len != 0 {
		return error('Review lost')
	}
	println('Billing  |  Review restored')
	q := queue(root, 'write')!
	defer { q.close() }
	reopened.send(id, q)!
	reopened.send(id, q)!
	q.step()!
	q.answer(document + ':' + id)!
	if q.view()!.as_map()['submissions']!.as_array().len != 1 { return error('Unexpected retry') }
	println('Billing  |  One agent reply')
}

struct Command {
	op      string
	rev     int
	start   int
	end     int
	text    string
	request string
	before  string
	through string
	selected string
	exact bool
	position ?int
	top string
	heading string
}

fn handle(root string, w hashish.VroomEditor, line string) !string {
	c := json2.decode[Command](line)!
	match c.op {
		'create' { create(root, w)! }
		'view' {}
		'reader' {
			return json2.encode(w.read_document(c.rev, hashish.VroomReadingPlace{
				top: c.top
				heading: c.heading
			})!)
		}
		'edit', 'done' { w.set_editing(c.rev, c.op == 'edit')! }
		'reader_marks' { return json2.encode(w.reader_marks(c.rev, c.request)!) }
		'passage' {
			return json2.encode(w.rendered_selection(c.rev, c.start, c.end, c.text, c.before, c.through)!)
		}
		'type' { w.type_at(c.rev, c.start, c.end, c.text)! }
		'selection' {
			return json2.encode(w.selection(c.rev, c.start, c.end, c.text, c.before, c.through)!)
		}
		'note' {
			w.save_selection(c.request, c.rev, hashish.VroomSelection{
				start: c.start
				end: c.end
				selected: c.selected
				exact: c.exact
			}, c.text)!
		}
		'marks' { return json2.encode(w.saved_highlights(c.rev, c.request, c.text)!) }
		'remove' { w.remove_note(c.request, c.position or { return error('Missing position') })! }
		'discard' { w.discard(c.request)! }
		'fold' { w.fold()! }
		'caret' { w.move_caret(c.rev, c.start)! }
		'sent' {
			q := queue(root, 'write')!
			defer { q.close() }
			entry := w.sent_entry(c.request, q)!
			return json2.encode(entry.as_map()['data']!.as_map()['drawn']!)
		}
		'send' {
			q := queue(root, 'write')!
			defer { q.close() }
			w.send(c.request, q) or {
				// Confirm the caller still has the draft before showing
				// a refusal. Never claim a pending send was rolled back.
				view := w.view()!
				if view.request != c.request || c.request == '' { return error('Operation refused') }
				return if view.pending { '{"pending":true}' } else { '{"refused":true}' }
			}
			key := document + ':' + c.request
			q.answer(key) or {
				q.step()!
				q.answer(key)!
			}
			return json2.encode(q.view()!.as_map()['submissions']!.as_array().len)
		}
		else { return error('Unknown operation') }
	}
	return json2.encode(w.view()!)
}

fn run() ! {
	if os.args.len == 1 { return demo() }
	if os.args.len != 4 || os.args[1] != '--listen' { return error('Invalid arguments') }
	root := os.args[2]
	w := editor(root, os.args[3])!
	for {
		line := os.get_raw_line()
		if line.len == 0 { break }
		response := handle(root, w, line) or { '{"error":"Operation refused"}' }
		println(response)
		flush_stdout()
	}
}

fn main() {
	run() or {
		eprintln('Review unavailable')
		exit(1)
	}
}
