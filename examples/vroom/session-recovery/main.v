module main

import crypto.sha256
import hashish
import os
import rand

// This synthetic deployment never contacts a provider or a live product.
fn demo_host(root string) !hashish.VroomPluginDeployment {
	owner := 'sha256:' + sha256.hexhash('checkout-owner')
	return hashish.open_vroom_plugin_deployment(root, 'checkout', owner, fn () i64 {
		return 1
	}, fn (_ string) !string {
		return '{"failed":[]}'
	}, '{"plugins":[],"problems":[]}')!
}

fn main() {
	demo() or { panic(err) }
}

fn demo() ! {
	root := os.join_path(os.temp_dir(), 'vroom-recovery-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	host := demo_host(root)!
	defer { host.close() }
	// The host supplies the authenticated person separately from the edit.
	host.edit_session('quality', 'reviewer', 'insert',
		'{"model":null,"location":null,"standIn":""}', '', 1)!
	host.edit_session('quality', 'reviewer', 'moveLocation',
		'{"location":{"machine":"build","folder":"/checkout"}}', 'alex', 2)!
	host.edit_session('quality', 'reviewer', 'addAgent',
		'{"conversation":"2","name":"auditor","tools":["read"]}', '', 3)!
	whole := '{"kind":"whole","seq":1,"run":{"kind":"idle"},"busy":0,"conversations":[],"lastMessageAt":0,"answeredAt":0,"wakeAt":null,"active":true}'
	for id in ['quality', 'archived'] {
		worker := host.start_worker(id)!
		reply := if id == 'quality' {
			worker.report_session(whole)!
		} else {
			worker.report(hashish.VroomWorkReport{ whole: true, seq: 1, active: true })!
		}
		assert reply.kind == 'applied'
	}
	println('Checkout saved two pending reviews.')
	host.close()
	next := demo_host(root)!
	defer { next.close() }
	// Check current membership, product scope and archive state here.
	resumed := next.resume_workers(fn (id string) bool { return id == 'quality' })!
	assert resumed.len == 1 && resumed[0].session_id() == 'quality'
	worker := resumed.first()
	worker.publish()!
	println('Quality resumed. The archived review stayed closed.')
	assert next.recent_folders('alex', 'build')! == ['/checkout']
	assert next.recent_folders('sam', 'build')!.len == 0
	assert next.session_references('agentChoices.byMachine', ['build'])!.contains('reviewer')
	finished := whole.replace('"active":true', '"active":false')
	assert worker.report_session(finished)!.kind == 'applied'
	assert worker.report_session(finished)!.kind == 'behind'
	details := next.session_details('quality')!
	assert details.contains('"name":"auditor"') && details.contains('"tools":["read"]')
	println('The auditor kept the read tool setting. Alex retained a private folder history.')
	assert !next.session_work('quality')!.pending()
	assert next.session_work('archived')!.pending()
	println('Quality finished. The duplicate report was ignored.')
}
