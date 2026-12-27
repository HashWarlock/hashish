module chord

import hashish.internal.model { sha }
import json2
import os
import rand
import time

fn reserve_delivery(root string, intent DeliveryIntent) Delivery {
	return claim_delivery(root, 'scope', 'room', intent, fn () i64 { return 10 }) or { panic(err) }
}

fn test_atomic_delivery_claim_recovery_and_receipt_fencing() ! {
	root := os.join_path(os.temp_dir(), 'delivery-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	intent := DeliveryIntent{ owner: 'author', binding: 'policy', item: 'task' }
	put := {
		'entry': json2.Any('stopped')
	}
	assert due_delivery(root, 'scope', 'author', 'policy', '', 10)!.revision == 0
	assert !os.exists(os.join_path(root, database))
	commit(root, 'scope', 'room', 0, 'a', sha('first'), {
		'entry': json2.Any('start')
	}, [])!
	assert due_delivery(root, 'scope', 'author', 'policy', '', 10)!.revision == 0
	if _ := commit_checked(root, 'scope', 'room', 1, 'b', sha('second'), put, [], fn () ! {
		return error('denied')
	}, intent) {
		assert false
	}
	assert read(root, 'scope', 'room')!.revision == 1
	assert due_delivery(root, 'scope', 'author', 'policy', '', 10)!.revision == 0
	receipt := commit_checked(root, 'scope', 'room', 1, 'b', sha('second'), put, [], fn () ! {}, intent)!
	assert receipt.revision == 2 && !receipt.duplicate
	assert due_delivery(root, 'other', 'author', 'policy', '', 10)!.revision == 0
	assert due_delivery(root, 'scope', 'author', 'policy', 'other', 10)!.revision == 0
	assert due_delivery(root, 'scope', 'other', 'policy', '', 10)!.revision == 0
	assert due_delivery(root, 'scope', 'author', 'changed', '', 10)!.revision == 0
	assert due_delivery(root, 'scope', 'author', 'policy', 'room', 10)!.item == 'task'
	assert due_delivery(root, 'scope', 'author', 'policy', '', 10)!.object_id == 'room'
	mut threads := []thread Delivery{}
	for _ in 0 .. 4 { threads << spawn reserve_delivery(root, intent) }
	claimed := threads.wait().filter(it.revision != 0)
	assert claimed.len == 1
	first := claimed[0]
	assert first.fence == 30010 && first.revision == 2
	// Dropped response, process death and a concurrent claimant must not
	// remove the intent or take the reservation before exact expiry.
	early := fn () i64 { return 30009 }
	assert !acknowledge_delivery(root, 'scope', intent, first, false, early)!
	assert !acknowledge_delivery(root, 'scope', DeliveryIntent{ ...intent, owner: 'other' }, first, true, early)!
	assert !acknowledge_delivery(root, 'scope', intent, Delivery{ ...first, revision: 1 }, true, early)!
	assert claim_delivery(root, 'scope', 'room', intent, early)!.revision == 0
	expired := fn () i64 { return 30010 }
	assert !acknowledge_delivery(root, 'scope', intent, first, true, expired)!
	assert due_delivery(root, 'scope', 'author', 'policy', '', 30010)!.revision == 2
	next := claim_delivery(root, 'scope', 'room', intent, expired)!
	assert next.fence == 330010 && next.revision == 2
	assert !acknowledge_delivery(root, 'scope', intent, first, true, early)!
	assert acknowledge_delivery(root, 'scope', intent, next, true, expired)!
	assert !acknowledge_delivery(root, 'scope', intent, next, true, expired)!
	assert commit_checked(root, 'scope', 'room', 1, 'b', sha('second'), put, [], fn () ! {}, intent)!.duplicate
	assert due_delivery(root, 'scope', 'author', 'policy', '', 999999)!.revision == 0
	snapshot := read(root, 'scope', 'room')!
	assert snapshot.revision == 2 && snapshot.docs.len == 1
	assert watch(root, 'scope', 'room', 0, 20)!.len == 2
}

// Model a lost provider receipt without timing the provider or the sleep.
// Each operation reopens the private database as a fresh process would.
fn test_delivery_recovery_benchmark() ! {
	if os.getenv('HASHISH_DELIVERY_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'delivery-bench-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut samples := []i64{}
	owner := 'mapper@' + sha('actor')
	pin := sha('policy')
	for i in 0 .. 110 {
		item := rand.uuid_v4()
		intent := DeliveryIntent{ owner: owner, binding: pin, item: item }
		event := {
			'task-' + item: json2.Any('aborted')
		}
		fingerprint := sha(item)
		timer := time.new_stopwatch()
		receipt := commit_checked(root, 'demo', 'room', i, item, fingerprint, event, [], fn () ! {}, intent)!
		first := claim_delivery(root, 'demo', 'room', intent, fn () i64 { return 10 })!
		found := due_delivery(root, 'demo', owner, pin, '', 30010)!
		second := claim_delivery(root, 'demo', 'room', intent, fn () i64 { return 30010 })!
		retired := acknowledge_delivery(root, 'demo', intent, second, true, fn () i64 {
			return 30011
		})!
		elapsed := timer.elapsed().nanoseconds()
		assert receipt.revision == i + 1 && !receipt.duplicate
		assert first.fence == 30010 && found.revision == receipt.revision && found.item == item
		assert second.fence == 330010 && retired
		assert due_delivery(root, 'demo', owner, pin, '', 330010)!.revision == 0
		if i >= 10 { samples << elapsed }
	}
	mut ordered := samples.clone()
	ordered.sort()
	println(json2.encode({
		'commits':          json2.Any(1)
		'claims':           2
		'scans':            1
		'acknowledgements': 1
		'warmup':           10
		'samples':          samples.len
		'p50Ns':            ordered[49]
		'p95Ns':            ordered[94]
		'p99Ns':            ordered[98]
		'ns':               json2.Any(samples.map(json2.Any(it)))
	}))
}
