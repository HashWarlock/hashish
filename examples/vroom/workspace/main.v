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
			generation: 1
			expires_ms: until
			member:     request.principal == person && request.product == 'billing' && request.room == room
			read:       request.machine == 'docs'
			folders:    ['/review']
			work:       true
			context:    true
			tools:      'build'
			model:      request.provider == 'demo' && request.model_id == 'review'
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
	found := client.search('docs', '/review', 'release')!
	step := client.complete('docs', '/review', 'rel')!
	if found.partial || step.partial || found.entries.len != 1 || step.entries != found.entries
		|| found.entries[0].path != 'release.md' || found.entries[0].kind != 'file'
		|| found.entries[0].score != 80 {
		return error('Unexpected search results')
	}
	println('Billing  |  Found ' + found.entries[0].path)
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
}
