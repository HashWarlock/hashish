module main

// A native host with two synthetic, trusted mounts. In an application bind
// the person and grants from the signed-in session and the capability broker.
import crypto.sha256
import hashish
import json2
import os
import rand
import time

fn main() {
	run() or {
		eprintln('Workspace unavailable')
		exit(1)
	}
}

struct Body {
mut:
	part int
}

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-workspace-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	build := os.join_path(root, 'build')
	docs := os.join_path(root, 'docs')
	os.mkdir(build)!
	os.mkdir(docs)!
	os.mkdir(os.join_path(docs, 'review'))!
	os.write_file(os.join_path(docs, 'review', 'release.md'), 'Release approved')!
	os.write_file(os.join_path(docs, 'review', 'log.bin'), 'a\x00b')!
	room := rand.uuid_v4()
	person := 'sha256:' + sha256.hexhash('reviewer')
	until := time.now().unix_milli() + 60000
	client := hashish.open_vroom_workspace(hashish.VroomWorkspaceScope{
		root:      root
		principal: person
		product:   'billing'
		room:      room
		mounts:    {
			'build': build
			'docs':  docs
		}
		provider:  'demo'
		model_id:  'review'
	}, fn [person, room, until] (request hashish.VroomWorkspaceRequest) hashish.VroomWorkspaceGrant {
		return hashish.VroomWorkspaceGrant{
			generation:  1
			expires_ms:  until
			member:      request.principal == person && request.product == 'billing' && request.room == room
			read:        request.machine == 'docs'
			// The broker permits discovery only on this mount and only
			// below the review folder. File reads keep their own grants.
			home:        '/review'
			use_machine: request.machine == 'docs' && (request.action == 'hold'
				|| (request.action == 'download' && request.path == '/review/release.md')
				|| (request.action in ['search', 'complete', 'list']
				&& (request.path == '/review' || request.path.starts_with('/review/'))))
			folders:     ['/review']
			attachments: '/review/notes'
			work:        true
			context:     true
			tools:       'build'
			model:       request.provider == 'demo' && request.model_id == 'review'
		}
	}, fn (provider string, id string, input json2.Any) !json2.Any {
		// Local receiver. No network request and no model credentials.
		blocks := input.as_map()['content']!.as_array()
		if provider != 'demo' || id != 'review' || blocks.len != 5
			|| !blocks[1].as_map()['text']!.str().contains('pi__sessions__session__configure')
			|| !blocks[4].as_map()['text']!.str().contains('a binary file of 3 bytes; not shown') {
			return error('Unexpected input')
		}
		return blocks[2].as_map()['text']!
	})!
	rows := client.list('docs', '/review', false, false)!
	println('Billing  |  ${rows.len} review files')
	// The host only accepts this synthetic session. Never print a capability.
	sign_in := 'sha256:' + sha256.hexhash('example session')
	files := hashish.open_vroom_file_server(client, fn [sign_in, person, until] (key string) hashish.VroomFileSession {
		return hashish.VroomFileSession{
			person:     true
			member:     key == sign_in
			principal:  person
			generation: 1
			expires_ms: until
		}
	}, '')!
	hold := files.hold(sign_in, 'docs')!
	// The same suggestion in two places has one key. A typed path can
	// continue only in the composer's own workspace.
	local := hold.suggest_files('./rel', folder: '/review')!.items
	remote := hashish.VroomFileSuggestOptions{ folder: '/review', other: true, hint: 'Billing' }
	related := hold.suggest_files('release', remote)!.items
	if local.len != 2 || related.len != 1 || local[0].key != related[0].key
		|| local[0].label != 'release.md' || related[0].hint != 'Billing'
		|| hold.suggest_files('./rel', remote)!.items.len != 0 {
		return error('Unexpected file suggestions')
	}
	drag := hold.drag(local[0].subject.path, local[0].label)!
	if drag.name != 'release.md' { return error('Unexpected drag name') }
	url := drag.download()!
	reply := files.serve('GET', url, '', 'bytes=8-')
	if reply.status != 206 || reply.pull()!.bytestr() != 'approved' || reply.pull()!.len != 0
		|| files.serve('GET', url, '', '').status != 401 {
		return error('Unexpected file response')
	}
	println('Billing  |  Partial download verified, replay blocked')
	found := client.search('docs', '/review', 'release')!
	step := client.complete('docs', '/review', 'rel')!
	if found.partial || step.partial || found.entries.len != 1 || step.entries != found.entries
		|| found.entries[0].path != 'release.md' || found.entries[0].kind != 'file'
		|| found.entries[0].score != 80 {
		return error('Unexpected search results')
	}
	println('Billing  |  Found ' + found.entries[0].path)
	scope := hashish.VroomMentionScope{
		product:   'billing'
		room:      room
		principal: person
		session:   room
	}
	host := hashish.vroom_file_mentions(client, fn [person, room, until] (s hashish.VroomMentionScope) hashish.VroomMentionGrant {
		return hashish.VroomMentionGrant{
			kind:       'person'
			person:     'reviewer'
			name:       'Reviewer'
			member:     s.principal == person && s.room == room && s.product == 'billing'
			send:       true
			generation: 1
			expires_ms: until
		}
	})
	worker := hashish.open_vroom_mentions(root, scope, host)!
	defer { worker.close() }
	subject := json2.Any({
		'machine': json2.Any('docs')
		'path':    '/review/' + found.entries[0].path
	})
	if worker.check([json2.Any({
		'type':    json2.Any('pi.files.file')
		'subject': subject
	})])! != ['readable'] {
		return error('Missing permission')
	}
	parts := [json2.Any('Review '), json2.Any({
		'kind':    json2.Any('mention')
		'type':    'pi.files.file'
		'subject': subject
		'label':   'Release'
	})]
	sent := worker.submit('review-1', parts)!
	input := sent.entry.as_map()['model']!.as_array()[0].as_map()['content']!.as_array()
	if input.len != 5 || input[1].as_map()['text']!.str() != 'Review @Release'
		|| input[3].as_map()['text']!.str() != 'Release approved'
		|| !worker.submit('review-1', parts)!.duplicate {
		return error('Unexpected delivery')
	}
	println('Billing  |  Saved @Release once')
	// The host supplies its approved viewers in plugin order. A name
	// chooses tabs only. Opening the content still requires a fresh grant.
	viewers := [
		hashish.VroomFileViewer{
			viewer:     'review.markdown'
			extensions: ['md', 'markdown']
			holds:      'text'
		},
	]
	for entry in rows {
		if entry.folder || entry.name != 'release.md' { continue }
		view := hashish.vroom_file_view(entry.name, viewers, 'review.text')!
		if view.mime != 'text/markdown' || view.viewers != ['review.markdown', 'review.text']
			|| (view.type_in({
				'md': 'text/markdown'
			}) or { '' }) != view.mime {
			return error('Unexpected review viewer')
		}
		println('Billing  |  ' + view.viewers.join(' / '))
	}
	refs := rows.reverse().map(json2.Any({
		'machine': json2.Any('docs')
		'path':    it.path
		'label':   it.name
	}))
	answer := client.send('Check release status', refs)!
	println('Billing  |  ' + answer.str())
	if _ := client.read('docs', '/private/plan.md') {
		return error('Unexpected access')
	}
	println('Billing  |  Private folder blocked')

	// A person with Read can fill one attachment slot. The URL stays
	// in memory and never appears in the example output.
	slot := files.attach(sign_in, 'docs', 'status.txt')!
	watch := hold.watch(slot.path)!
	defer { watch.close() }
	mut body := &Body{}
	received := files.put_stream(slot.url, '', 8, fn [mut body] (limit int) ![]u8 {
		body.part++
		return match body.part {
			1 { 'Re'.bytes() }
			2 { 'viewed'.bytes() }
			else { []u8{} }
		}
	})
	if !received.committed || received.warning != '' || !watch.poll()!
		|| hold.read(slot.path)!.text != 'Reviewed' || files.put(slot.url, '', []) != 401 {
		return error('Unexpected upload result')
	}
	spot := hashish.VroomFileSpot{ machine: 'docs', path: slot.path }
	// A display target is not a grant. Use the signed-in hold for data.
	placed := hashish.vroom_machine_path(slot.path)!
	display := placed.label(placed.parent(), '')
	destination := spot.open_mention(display, 'billing')!
	if !destination.pending || destination.scope != none || !display.ends_with('-status.txt')
		|| hashish.vroom_file_path(placed.parent(), display)! != slot.path {
		return error('Unexpected file mention')
	}
	link := files.pane_link(spot)!
	if files.parse_pane_link(link)!.path != slot.path { return error('Unexpected file link') }
	println('Billing  |  Attachment saved, reader notified')
}
