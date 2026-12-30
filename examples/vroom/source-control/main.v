module main

import crypto.sha256
import hashish
import os
import rand

// Only the host supplies the inventory, generation and clock. Everything
// in this example, including the staged copy, is local synthetic data.
const snapshot = '{"kind":"ready","sources":[{"source":"npm:review","label":"review","request":"npm:review","generation":null,"revision":1,"layer":"app","case":"current","repository":"review","admitted":true,"pinned":false,"pending":null,"wanted":null,"state":{"kind":"ready"},"running":{"kind":"npm","name":"review","version":"1.0.0"},"boundary":[],"shadows":[]}],"plugins":[]}'

fn controller(root string) !hashish.VroomSourceControl {
	owner := 'sha256:' + sha256.hexhash('synthetic-owner')
	return hashish.open_vroom_source_control(root, 'checkout', owner, 100, fn () i64 {
		return 1
	}, fn () i64 {
		return 1000
	})!
}

fn main() {
	root := os.join_path(os.temp_dir(), 'vroom-control-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	first := controller(root)!
	defer { first.close() }
	first.observe(snapshot)!
	first.call('checkUpdates', '{}')!
	check := first.pull() or { panic('Expected an update check') }
	assert check.kind == 'check'
	first.settle(check.id, '{"kind":"available","to":{"kind":"npm","name":"review","version":"2.0.0"},"blocked":null}')!
	done := first.pull() or { panic('Expected the check result') }
	assert done.kind == 'answer' && first.status()!.contains('"available":1')
	println('Checkout | Review 2.0.0 is available.')
	first.close()

	next := controller(root)!
	defer { next.close() }
	next.observe(snapshot)!
	view := hashish.vroom_control_answer('list', next.status()!, '', map[string]string{})!
	assert view.lines.len == 1 && view.lines[0].contains('2.0.0')
	println('Restart  | The previous check was restored.')
	next.call('update', '{"source":"npm:review"}')!
	stage := next.pull() or { panic('Expected a staging request') }
	assert stage.kind == 'stage' && stage.body.contains('2.0.0')
	// Another writer has already advanced the base to revision 2.
	next.settle(stage.id, '{"kind":"staged","source":"npm:review","label":"review","request":"npm:review","copy":"demo-copy","plugins":[],"offered":[],"warnings":[],"pinned":false,"against":{"revision":2},"artifact":{"kind":"npm","name":"review","version":"2.0.0"}}')!
	discard := next.pull() or { panic('Expected cleanup') }
	assert discard.kind == 'discard' && discard.body.contains('demo-copy')
	answer := next.pull() or { panic('Expected a refusal') }
	assert answer.kind == 'answer'
	result := hashish.vroom_control_answer('change', answer.body, '', map[string]string{})!
	assert result.failed && result.lines.join(' ').contains('check again')
	if _ := next.pull() { panic('Unexpected work after refusal') }
	println('Update   | The revision changed. Vroom refused the stale update.')
}
