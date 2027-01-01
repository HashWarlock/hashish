module main

import hashish.internal.model
import hashish.internal.roomfiles
import hashish.internal.roomgitpane
import json2
import time

struct Reviewer {
mut:
	active bool = true
}

fn dispatch(w roomfiles.Workspace, mut pane roomgitpane.Pane, event roomgitpane.Event) !roomgitpane.Frame {
	mut frame := pane.update(event)!
	mut queue := frame.calls.clone()
	for i := 0; i < queue.len; i++ {
		if i >= 30 { return error('Unexpected read loop') }
		answer := w.answer_git_pane('build', '/project', queue[i])!
		frame = pane.update(answer)!
		queue << frame.calls
	}
	return frame
}

// A separate smoke test uses a disposable repository and the actual
// workspace, comment service and grant callbacks. No test page is loaded.
fn run_native_pane_fixture(root string, git string) ! {
	mut user := &Reviewer{}
	w := roomfiles.open(roomfiles.Scope{
		root:      root
		product:   'billing'
		principal: model.sha('reviewer')
		room:      'd852d764-5ba4-4c66-ba92-13e36315cb91'
		provider:  'local'
		model_id:  'offline'
		mounts:    {
			'build': root
		}
		git:       git
	}, fn [mut user] (req roomfiles.Request) roomfiles.Grant {
		return roomfiles.Grant{
			member:     user.active && req.machine == 'build'
			generation: 1
			read:       true
			git_review: true
			git_author: 'person'
			git_name:   'Ann'
			expires_ms: time.now().unix_milli() + 30000
			folders:    ['/project']
			tools:      'review'
		}
	}, fn (_ string, _ string, _ json2.Any) !json2.Any { return error('Unexpected generation') })!
	mut p := roomgitpane.create()
	root_view := dispatch(w, mut p, roomgitpane.Event{ op: 'refresh' })!
	assert root_view.markup.contains('data-vcs-file="a.txt"')
	patch := dispatch(w, mut p, roomgitpane.Event{ op: 'visible', path: 'a.txt' })!
	assert patch.markup.contains('data-vcs-line="new:1"')
	editor := p.update(roomgitpane.Event{ op: 'line', path: 'a.txt', key: 'new:1' })!
	assert editor.focus != ''
	p.update(roomgitpane.Event{ op: 'type', key: editor.focus, value: '<check> & confirm' })!
	dispatch(w, mut p, roomgitpane.Event{ op: 'save', key: editor.focus })!
	mut reopened := roomgitpane.create()
	saved := dispatch(w, mut reopened, roomgitpane.Event{ op: 'refresh' })!
	assert saved.markup.contains('&lt;check&gt; &amp; confirm')
	notes := w.git_comments('build', '/project')!.list()!
	assert notes.len == 1 && notes[0].anchor.quote == ['second'] && notes[0].state == 'draft'
	dispatch(w, mut reopened, roomgitpane.Event{ op: 'visible', path: 'a.txt' })!
	reply := reopened.update(roomgitpane.Event{ op: 'reply', key: notes[0].comment, path: 'a.txt' })!
	assert reply.focus != ''
	reopened.update(roomgitpane.Event{ op: 'type', key: reply.focus, value: 'why?' })!
	dispatch(w, mut reopened, roomgitpane.Event{ op: 'save', key: reply.focus })!
	assert w.git_comments('build', '/project')!.list()![1].parent == notes[0].comment
	user.active = false
	if _ := dispatch(w, mut reopened, roomgitpane.Event{ op: 'refresh' }) {
		return error('Revocation ignored')
	}
	assert !reopened.update(roomgitpane.Event{ op: 'close' })!.markup.contains('confirm')
	println('PASS workspace Git patch, durable note, reply, reopen and revocation')
}
