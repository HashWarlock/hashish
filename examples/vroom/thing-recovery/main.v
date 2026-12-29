module main

import hashish.testing

// A synthetic Billing release has one association. All persisted values
// are fixture IDs. The server owns its private tree until the final close.
fn run_demo() ! {
	first := testing.test_server(testing.Options{
		plugins: [
			testing.Plugin{ name: 'pi.things' },
			testing.Plugin{ name: 'billing.release' },
			testing.Plugin{ name: 'billing.review' },
		]
	})!
	defer { first.close() or { panic(err) } }
	queue := first.thing_jobs()!
	store := queue.records()!
	key := testing.ThingRecord{ owner: 'billing.review', thing: 'release-42', token: 'review-42' }
	store.set_phase(key.thing, .live)!
	if store.reserve(key)! != 'reserved' || store.commit(key)! != 'committed' {
		return error('Could not associate the review')
	}
	store.set_phase(key.thing, .absent)!
	id := queue.retire('billing.release', 'release', key.thing)!
	stop := testing.thing_hook('release', fn [first] (_ testing.ThingTask) ! {
		first.crash()!
	})!
	queue.reload('billing.release', 0, fn [stop] () ![]testing.ThingHook { return [stop] })!
	if _ := queue.step() { return error('The interrupted callback settled') }
	println('Billing  |  Cleanup interrupted.')

	next := first.restart()!
	defer { next.close() or { panic(err) } }
	resumed := next.thing_jobs()!
	records := resumed.records()!
	if id != resumed.retire('billing.release', 'release', key.thing)! || !records.is_bound(key)! {
		return error('The reservation did not survive restart')
	}
	println('Recovery |  Restored the cleanup job and its review association.')
	remove := testing.thing_hook('release', fn (_ testing.ThingTask) ! {})!
	resumed.reload('billing.release', 0, fn [remove] () ![]testing.ThingHook { return [remove] })!
	if !resumed.step()! || resumed.step()! || resumed.runs()! != 1 {
		return error('Expected to wait for the review plugin')
	}
	println('Review   |  Waiting for the review plugin.')
	cleanup := testing.thing_cleanup(fn [records, key] (task testing.ThingTask) ! {
		if task.thing != key.thing || task.owner != key.owner { return error('Unexpected owner') }
		records.remove(key)!
	})
	resumed.reload('billing.review', 0, fn [cleanup] () ![]testing.ThingHook { return [cleanup] })!
	if !resumed.step()! || !resumed.step()! || resumed.runs()! != 0 || records.is_bound(key)! {
		return error('Review cleanup did not finish')
	}
	println('Billing  |  Review removed. No pending jobs.')
}

fn main() {
	run_demo() or { panic(err) }
}
