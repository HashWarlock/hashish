module hashish

import json2
import os
import rand

struct DocumentAccess {
mut:
	share  bool = true
	allowed bool = true
}

fn test_product_session_document_tools_and_rendered_selection() ! {
	root := os.join_path(os.temp_dir(), 'vroom-doc-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	principal := 'sha256:' + 'a'.repeat(64)
	session := rand.uuid_v4()
	place := rand.uuid_v4()
	scope := VroomDocumentScope{root: root, product: 'dispatch', session: session,
		workspace: place, principal: principal}
	mut gate := &DocumentAccess{}
	worker := open_vroom_document_worker(scope, fn [scope, gate] (q VroomDocumentCheck) VroomDocumentGrant {
		return VroomDocumentGrant{
			member: q.principal == scope.principal && q.session == scope.session
				&& q.product == scope.product && q.workspace == scope.workspace
			work: true
			approved: gate.allowed && q.tool in ['pi__markdown_documents__document__make',
				'pi__markdown_documents__document__read', 'pi__markdown_documents__document__edit',
				'pi.markdown-documents.document']
			context: gate.share
			role: 'editor'
			epoch: 1
			expires_ms: 4102444800000
		}
	})!
	assert worker.tools().len == 4
	assert worker.replay_safe('pi__markdown_documents__document__read')
	assert !worker.replay_safe('pi__markdown_documents__document__make')
	make := 'pi__markdown_documents__document__make'
	if _ := worker.execute(make, '{"name":"Plan"}') { assert false }
	if _ := worker.execute(make, '{"name":"Plan","workspace":"' + session + '"}') { assert false }
	raw := worker.execute(make, '{"name":"Plan","workspace":"' + place + '","markdown":"A\\r\\n**Ship**"}')!
	made := json2.decode[map[string]string](raw, strict: true)!
	assert made.len == 1
	id := made['document'] or { return error('no document') }
	editor := open_vroom_editor(VroomEditorScope{
		root: root
		product: scope.product
		session: place
		document: id
		principal: 'sha256:' + 'b'.repeat(64)
		kind: 'person'
	}, fn (_ VroomReviewCheck) VroomReviewGrant {
		return VroomReviewGrant{read: true, allow: true, epoch: 1, expires_ms: 4102444800000}
	})!
	anchor := VroomSelection(editor.rendered_selection(1, 2, 10, 'Ship', '', 'Ship')!)
	assert anchor.start == 5 && anchor.end == 9
	mark := editor.highlight_words(1, 2, 10, anchor, 'Ship')!
	assert mark.start == 0 && mark.end == 4
	editor.type_at(1, 0, 1, 'Ready')!
	edit := '{"document":"' + id + '","edits":[{"old":"Ship","new":"Send"}]}'
	reply := worker.execute('pi__markdown_documents__document__edit', edit)!
	assert reply == '{}' && editor.view()!.markdown == 'Ready\r\n**Send**'
	mention := VroomDocumentSummary(worker.mention(id, 100, 4)!)
	assert mention.text == 'Text now:\nReady\r\n**Send**'
	gate.share = false
	if _ := worker.mention(id, 100, 4) { assert false }
	raw_read := '{"document":"' + id + '"}'
	assert worker.execute('pi__markdown_documents__document__read', raw_read)!.contains('Ready')
	if _ := worker.execute('pi__markdown_documents__document__write',
		'{"document":"' + id + '","markdown":"Blocked"}') { assert false }
	gate.allowed = false
	if _ := worker.execute('pi__markdown_documents__document__read', raw_read) { assert false }
	assert editor.view()!.markdown == 'Ready\r\n**Send**'
}
