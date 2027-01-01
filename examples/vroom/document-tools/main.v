module main

// The offline host binds a short-lived, synthetic grant to one product.
// Production hosts must reconsult their own permission store on every call.
import hashish
import json2
import os
import rand
import time

const prefix = 'pi__markdown_documents__document__'

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-documents-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	session := rand.uuid_v4()
	principal := 'sha256:' + 'a'.repeat(64)
	deadline := time.now().unix_milli() + 60000
	worker := hashish.open_vroom_document_worker(hashish.VroomDocumentScope{
		root: root
		product: 'billing'
		session: session
		principal: principal
	}, fn [session, principal, deadline] (q hashish.VroomDocumentCheck) hashish.VroomDocumentGrant {
		return hashish.VroomDocumentGrant{
			member: q.product == 'billing' && q.workspace == session && q.session == session
				&& q.principal == principal
			work: true
			approved: q.tool in [prefix + 'make', prefix + 'edit', prefix + 'read',
				'pi.markdown-documents.document']
			context: q.tool == 'pi.markdown-documents.document'
			role: 'editor'
			epoch: 1
			expires_ms: deadline
		}
	})!
	created := worker.execute(prefix + 'make', '{"name":"Release","markdown":"Ship on Friday."}')!
	fields := json2.decode[map[string]string](created, strict: true)!
	id := fields['document'] or { return error('Document missing') }
	read := '{"document":"' + id + '"}'
	before := worker.execute(prefix + 'read', read)!
	plan := json2.decode[map[string]string](before, strict: true)!
	println('Billing  |  ' + plan['markdown'])
	worker.execute(prefix + 'edit', '{"document":"' + id + '","edits":[{"old":"Friday","new":"Monday"}]}')!
	mention := worker.mention(id, 128, 4)!
	println('Review   |  ' + mention.text.all_after('\n'))
	if _ := worker.execute(prefix + 'write', '{"document":"' + id + '","markdown":"Blocked"}') {
		return error('Unexpected permission to overwrite')
	}
	println('Billing  |  Full rewrite denied')
}

fn main() {
	run() or {
		eprintln('Document review unavailable')
		exit(1)
	}
}
