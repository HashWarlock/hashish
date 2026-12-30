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
	for id in ['quality', 'archived'] {
		worker := host.start_worker(id)!
		reply := worker.report(hashish.VroomWorkReport{ whole: true, seq: 1, active: true })!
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
	finished := hashish.VroomWorkReport{ whole: true, seq: 1 }
	assert worker.report(finished)!.kind == 'applied'
	assert worker.report(finished)!.kind == 'behind'
	assert !next.session_work('quality')!.pending()
	assert next.session_work('archived')!.pending()
	println('Quality finished. The duplicate report was ignored.')
}
