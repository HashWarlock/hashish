module main

// Fixture-only host. The test runner supplies disposable mounts and an
// absolute Git executable. No sign-in, real credentials or model callbacks.
import crypto.sha256
import hashish
import json2
import os
import time

struct Request {
	op       string
	mode     string
	after    int
	product  string = 'billing'
	person   string = 'reviewer'
	room     string = 'd852d764-5ba4-4c66-ba92-13e36315cb91'
	root     string = '/project'
	machine  string = 'build'
	review   string
	from     string
	to       string
	folder   string
	path     string
	full     bool
}

struct Counter {
mut:
	checks int
}

fn run(q Request) !string {
	mut count := &Counter{}
	until := time.now().unix_milli() + 90000
	client := hashish.open_vroom_workspace(hashish.VroomWorkspaceScope{
		root:      os.args[1]
		principal: 'sha256:' + sha256.hexhash(q.person)
		product:   q.product
		room:      q.room
		mounts:    {'build': os.args[1]}
		provider:  'demo'
		model_id:  'offline'
		git:       if q.mode == 'disabled' { '' } else { os.args[2] }
	}, fn [q, until, mut count] (req hashish.VroomWorkspaceRequest) hashish.VroomWorkspaceGrant {
		count.checks++
		mode := if count.checks > q.after { q.mode } else { '' }
		return hashish.VroomWorkspaceGrant{
			generation:  if mode == 'rotate' { 2 } else { 1 }
			expires_ms:  if mode == 'expired' { time.now().unix_milli() } else { until }
			member:      mode != 'removed' && req.machine == 'build'
			folders:     if mode == 'moved' { ['/elsewhere'] } else { ['/project'] }
			use_machine: mode == 'moved'
			read:        mode != 'unreadable'
			git_review:  mode != 'denied' && req.action in ['git_stack', 'git_files', 'git_patch']
			tools:       if mode == 'tools' { 'other' } else { 'build' }
		}
	}, fn (_ string, _ string, _ json2.Any) !json2.Any {
		panic('Unexpected model call')
	})!
	selected := hashish.VroomGitRange{ review: q.review, from: q.from, to: q.to }
	match q.op {
		'stack' { return json2.encode(client.git_stack(q.machine, q.root)!) }
		'files' { return json2.encode(client.git_files(q.machine, q.root, selected, q.folder)!) }
		'queued' {
			slots := hashish.vroom_patch_slots(1)!
			request := slots.request()
			if q.mode == 'dismissed' { request.cancel('Pane closed') }
			return json2.encode(client.queued_git_patch(request, q.machine, q.root, selected, q.path, q.full)!)
		}
		'patch' { return json2.encode(client.git_patch(q.machine, q.root, selected, q.path, q.full)!) }
		else { return error('Unknown request') }
	}
}

fn main() {
	if os.args.len != 4 { exit(1) }
	q := json2.decode[Request](os.args[3], strict: true) or { exit(1) }
	result := run(q) or {
		eprintln('Review unavailable')
		exit(2)
	}
	println(result)
}
