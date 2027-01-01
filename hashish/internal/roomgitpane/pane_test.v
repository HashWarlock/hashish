module roomgitpane

import hashish.internal.roomgit

fn history() roomgit.Stack {
	return roomgit.Stack{
		root:      '/project'
		review:    'opaque-review'
		revisions: [
			roomgit.Revision{ kind: 'working', revision: 'working' },
			roomgit.Revision{ kind: 'commit', revision: 'b', title: '<private>' },
			roomgit.Revision{ kind: 'commit', revision: 'a', title: 'Older' },
		]
	}
}

fn begin(mut pane Pane) !Call {
	req := pane.update(Event{ op: 'refresh' })!.calls[0]
	frame := pane.update(Event{ op: 'result', id: req.id, stack: history() })!
	assert frame.calls.len == 1 && frame.calls[0].method == 'files'
	return frame.calls[0]
}

fn changed(path string) roomgit.Files {
	return roomgit.Files{ files: [roomgit.Change{ path: path, status: 'modified', additions: 1, deletions: 1 }] }
}

fn test_revocation_clears_titles_controls_and_pending_reads() ! {
	mut p := create()
	request := begin(mut p)!
	assert request.range == roomgit.Range{'opaque-review', 'working', 'working'}
	branch := p.update(Event{ op: 'scope', key: 'branch' })!
	assert branch.markup.contains('&lt;private&gt;')
	assert branch.calls.first().range == roomgit.Range{'opaque-review', 'a', 'working'}
	assert !p.update(Event{ op: 'result', id: request.id, files: changed('old.txt') })!.markup.contains('old.txt')
	closed := p.update(Event{ op: 'close' })!
	assert !closed.markup.contains('private') && closed.calls.len == 0
	late := p.update(Event{ op: 'result', id: branch.calls.first().id, files: changed('stale.txt') })!
	assert closed == late
}

fn test_branch_selection_and_shift_range_are_checked_against_the_stack() ! {
	mut p := create()
	begin(mut p)!
	p.update(Event{ op: 'scope', key: 'branch' })!
	p.update(Event{ op: 'revision', key: 'a' })!
	picked := p.update(Event{ op: 'revision', key: 'b', shift: true })!
	assert picked.calls.first().range == roomgit.Range{'opaque-review', 'a', 'b'}
	assert p.update(Event{ op: 'revision', key: 'unknown' })!.calls.len == 0
	assert p.update(Event{ op: 'result', id: picked.calls[0].id, failed: 'Access <lost>' })!.markup.contains('Access &lt;lost&gt;')
	assert !p.update(Event{ op: 'layout', key: 'split' })!.markup.contains('private')
}

fn test_four_visible_reads_and_ignored_replay() ! {
	mut p := create()
	root := begin(mut p)!
	mut files := []roomgit.Change{}
	for i in 0 .. 6 {
		files << roomgit.Change{ path: 'file-${i}', status: 'modified', additions: 1 }
	}
	p.update(Event{ op: 'result', id: root.id, files: roomgit.Files{ files: files } })!
	mut calls := []Call{}
	for file in files { calls << p.update(Event{ op: 'visible', path: file.path })!.calls }
	assert calls.len == 4 && calls.all(it.method == 'patch')
	delivered := Event{ op: 'result', id: calls[2].id, patch: roomgit.Patch{ text: '@@ -0,0 +1 @@\n+ok\n' } }
	next := p.update(delivered)!
	assert next.calls.len == 1 && next.calls[0].path == files[4].path
	assert p.update(delivered)!.calls.len == 0
}

fn test_partial_diff_and_hostile_text_cannot_escape_or_commit() ! {
	mut p := create()
	request := begin(mut p)!
	path := '"><script>.txt'
	files := p.update(Event{ op: 'result', id: request.id, files: changed(path) })!
	assert files.markup.contains('&lt;script&gt;') && !files.markup.contains('<script>')
	load := p.update(Event{ op: 'visible', path: path })!.calls.first()
	frame := p.update(Event{
		op:    'result'
		id:    load.id
		patch: roomgit.Patch{
			text: '@@ -1 +1 @@\n-old\n+</code><script>bad()</script>\n'
			cut:  true
		}
	})!
	assert !frame.markup.contains('<script>') && frame.markup.contains('ends here')
	form := p.update(Event{ op: 'line', path: path, key: 'new:1' })!
	assert form.focus != ''
	typed := p.update(Event{ op: 'type', key: form.focus, value: '</textarea><img src=x>' })!
	assert !typed.markup.contains('<img')
	assert p.update(Event{ op: 'save', key: form.focus })!.calls.len == 0
}

fn test_failed_save_can_retry_and_new_opening_ignores_old_acknowledgement() ! {
	mut p := create()
	root := begin(mut p)!
	p.update(Event{ op: 'result', id: root.id, files: changed('a.txt') })!
	load := p.update(Event{ op: 'visible', path: 'a.txt' })!.calls[0]
	p.update(Event{ op: 'result', id: load.id, patch: roomgit.Patch{ text: '@@ -1 +1 @@\n-old\n+first\n' } })!
	start := Event{ op: 'line', path: 'a.txt', key: 'new:1' }
	form := p.update(start)!.focus
	p.update(Event{ op: 'type', key: form, value: 'body' })!
	save := Event{ op: 'save', key: form }
	batch := p.update(save)!.calls.first()
	assert batch.quote == ['first'] && batch.body == 'body'
	assert p.update(save)!.calls.len == 0
	failed := p.update(Event{ op: 'result', id: batch.id, failed: 'Retry' })!
	assert failed.markup.contains('Retry')
	retry := p.update(save)!.calls.first()
	p.update(Event{ op: 'cancel', key: form })!
	fresh := p.update(start)!.focus
	assert fresh != form
	p.update(Event{ op: 'type', key: fresh, value: 'later' })!
	assert p.update(Event{ op: 'result', id: retry.id })!.markup.contains('later')
}
