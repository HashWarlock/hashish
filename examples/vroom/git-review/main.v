module main

// Create a disposable repository. Only the setup code can write to it.
import crypto.sha256
import hashish
import json2
import os
import rand
import time

fn prepare(git string, repo string, args []string) ! {
	mut p := os.new_process(git)
	defer { p.close() }
	mut env := {
		'GIT_CONFIG_NOSYSTEM': '1'
		'GIT_CONFIG_GLOBAL':   '/dev/null'
		'GIT_TERMINAL_PROMPT': '0'
		'GIT_ALLOW_PROTOCOL':  'none'
	}
	$if windows {
		env['SystemRoot'] = os.getenv('SystemRoot')
	}
	mut command := ['-C', repo, '-c', 'core.autocrlf=false', '-c', 'user.name=Reviewer',
		'-c', 'user.email=reviewer@example.com']
	command << args
	p.set_args(command)
	p.set_environment(env)
	p.set_redirect_stdio()
	p.run()
	p.wait()
	if p.code != 0 { return error('Could not prepare the example repository') }
}

fn main() {
	run() or {
		eprintln('Review unavailable')
		exit(1)
	}
}

fn run() ! {
	git := os.find_abs_path_of_executable('git')!
	root := os.join_path(os.temp_dir(), 'vroom-review-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	repo := os.join_path(root, 'project')
	os.mkdir(repo)!
	prepare(git, repo, ['init', '-q', '-b', 'main'])!
	note := os.join_path(repo, 'release.md')
	os.write_file(note, 'Hold\n')!
	prepare(git, repo, ['add', 'release.md'])!
	prepare(git, repo, ['commit', '-qm', 'Baseline'])!
	prepare(git, repo, ['switch', '-qc', 'billing'])!
	os.write_file(note, 'Ready for review\n')!
	prepare(git, repo, ['commit', '-qam', 'Clear the billing check'])!
	os.write_file(note, 'Ready for review\nShip on Friday\n')!

	room := rand.uuid_v4()
	person := 'sha256:' + sha256.hexhash('reviewer')
	until := time.now().unix_milli() + 60000
	client := hashish.open_vroom_workspace(hashish.VroomWorkspaceScope{
		root:      root
		principal: person
		product:   'billing'
		room:      room
		mounts:    {'build': root}
		provider:  'demo'
		model_id:  'offline'
		git:       git
	}, fn [person, room, until] (req hashish.VroomWorkspaceRequest) hashish.VroomWorkspaceGrant {
		return hashish.VroomWorkspaceGrant{
			generation: 1
			expires_ms: until
			member:     req.principal == person && req.product == 'billing' && req.room == room
			read:       req.machine == 'build'
			folders:    ['/project']
			git_review: req.action in ['git_stack', 'git_files', 'git_patch', 'git_comments']
			git_author: 'person'
			git_name:   'Reviewer'
		}
	}, fn (_ string, _ string, _ json2.Any) !json2.Any {
		return error('Offline review')
	})!
	stack := client.git_stack('build', '/project')!
	base := stack.base or { return error('Expected a comparison branch') }
	if stack.revisions.len != 2 || stack.revisions[0].kind != 'working' {
		return error('Expected one commit and working changes')
	}
	println('Billing  |  ${stack.branch} compared with ${base.name}')
	println('Billing  |  ${stack.revisions[1].title}')
	span := hashish.VroomGitRange{
		review: stack.review
		from:   stack.revisions[1].revision
		to:     stack.revisions[0].revision
	}
	changes := client.git_files('build', '/project', span, '')!
	if changes.files.len != 1 { return error('Expected one changed file') }
	tree := changes.tree('')!
	if tree.len != 1 || tree[0].kind != 'file' { return error('Expected one file in the tree') }
	file := tree[0].file
	println('Billing  |  ${file.path}  +${file.additions}  -${file.deletions}')
	slots := hashish.vroom_patch_slots(2)!
	patch := client.queued_git_patch(slots.request(), 'build', '/project', span, file.path, false)!
	review := patch.review()!
	if review.rows.len == 0 { return error('Missing review rows') }
	prompt := hashish.vroom_review_prompt('/project', [hashish.VroomSentComment{
		comment:  'c1'
		path:     file.path
		side:     'new'
		line:     2
		end_line: 2
		quote:    ['Ship on Friday']
		body:     'Confirm with <billing>.'
	}])!
	if !prompt.contains('&lt;billing&gt;') { return error('Expected escaped review text') }
	for line in patch.text.split_into_lines() {
		if line.starts_with('+') && !line.starts_with('+++') { println('Billing  |  ' + line) }
	}
	// Drive one pane through the same workspace. This example has a
	// single file, so each step has at most one outstanding read.
	mut pane := hashish.vroom_git_pane()
	mut frame := pane.update(hashish.VroomGitPaneEvent{ op: 'refresh' })!
	for _ in 0 .. 2 {
		if frame.calls.len != 1 { return error('Expected a review request') }
		frame = pane.update(client.answer_git_pane('build', '/project', frame.calls[0])!)!
	}
	frame = pane.update(hashish.VroomGitPaneEvent{ op: 'visible', path: file.path })!
	if frame.calls.len != 1 { return error('Expected a patch request') }
	frame = pane.update(client.answer_git_pane('build', '/project', frame.calls[0])!)!
	if !frame.markup.contains('Ship on Friday') { return error('Missing working change') }
	editor := pane.update(hashish.VroomGitPaneEvent{ op: 'line', path: file.path, key: 'new:2' })!
	pane.update(hashish.VroomGitPaneEvent{ op: 'type', key: editor.focus, value: 'Confirm the release date.' })!
	submit := pane.update(hashish.VroomGitPaneEvent{ op: 'save', key: editor.focus })!
	if submit.calls.len != 1 { return error('Expected a comment request') }
	pane.update(client.answer_git_pane('build', '/project', submit.calls[0])!)!
	notes := client.git_comments('build', '/project')!.list()!
	if notes.len != 1 || notes[0].anchor.quote != ['Ship on Friday'] || notes[0].state != 'draft' {
		return error('Expected a draft on the working change')
	}
	println('Billing  |  Draft restored on line 2')
}
