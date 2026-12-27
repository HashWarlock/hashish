module pluginworker

import hashish.internal.contracts

const principal_one = 'sha256:' + '1'.repeat(64)
const product_one = 'billing'
const room_one = '11111111-2222-3333-4444-555555555555'

fn sample() Spec {
	return Spec{ name: 'ext.notes', digest: 'sha256:' + 'a'.repeat(64), members: [
		'echo',
		'label',
	] }
}

fn test_registration_rejects_process_inputs_and_duplicate_methods() ! {
	spec := sample()
	for bad in [Spec{ ...spec, name: 'ext.../plugin' }, Spec{ ...spec, name: 'notes' },
		Spec{ ...spec, digest: 'sha256:' + 'F'.repeat(64) }, Spec{ ...spec, members: [] },
		Spec{ ...spec, members: ['label', 'label'] }, Spec{ ...spec, members: ['../note'] },
		Spec{ ...spec, timeout_ms: 0 }, Spec{ ...spec, timeout_ms: 30001 }] {
		if _ := binding(principal_one, product_one, room_one, bad) {
			assert false
		}
	}
	for bad in [['alice', product_one, room_one], [principal_one, '../billing', room_one],
		[principal_one, product_one, 'not-a-room']] {
		if _ := binding(bad[0], bad[1], bad[2], spec) {
			assert false
		}
	}
}

fn test_registration_pins_identity_image_room_and_declared_interface() ! {
	spec := sample()
	key := binding(principal_one, product_one, room_one, spec)!
	assert binding(principal_one, product_one, room_one, spec)! == key
	assert binding('sha256:' + '2'.repeat(64), product_one, room_one, spec)! != key
	assert binding(principal_one, 'stock', room_one, spec)! != key
	assert binding(principal_one, product_one, 'aaaaaaaa-2222-3333-4444-555555555555', spec)! != key
	for other in [Spec{ ...spec, name: 'ext.other' }, Spec{ ...spec, digest: 'sha256:' + 'b'.repeat(64) },
		Spec{ ...spec, members: ['echo'] }, Spec{ ...spec, members: ['label', 'echo'] },
		Spec{ ...spec, timeout_ms: 30000 }] {
		assert binding(principal_one, product_one, room_one, other)! != key
	}
}

fn test_response_shape_and_order_reject_crossed_or_extra_fields() ! {
	members := sample().members
	lines := [
		'{"chord.workers":{"kind":"started","id":"a"}}',
		'{"chord.workers":{"kind":"ready","id":"a","members":["echo","label"],"idle":true}}',
		'{"chord.workers":{"kind":"idle","id":"a","idle":false}}',
		'{"id":"a","result":"complete"}',
		'{"chord.workers":{"kind":"idle","id":"a","idle":true}}',
	]
	for i, line in lines {
		kind, ticket, value := decode_frame(line, members)!
		assert kind == i + 1 && ticket == 'a'
		assert value == if i == 3 { 'complete' } else { '' }
		for j in -1 .. 5 {
			assert contracts.plugin_frame(false, j, kind, true) == (i < 2 && j == i)
			assert contracts.plugin_frame(true, j, kind, true) == (i >= 2 && j == i - 2)
			assert !contracts.plugin_frame(true, j, kind, false)
			assert !contracts.plugin_frame(false, j, kind, false)
		}
	}
	for bad in ['{}', '[]', lines[0] + lines[0], lines[1].replace('label', 'other'),
		lines[1].replace('true', 'false'), lines[2].replace('false', '0'),
		'{"id":"a","result":"b","error":null}', '{"id":"a","result":"b","res\\u0075lt":"c"}',
		'{"id":"a","result":4}', '{"chord.workers":null}', '{"chord.workers":{"kind":"fatal","id":"a"}}',
		'{"chord.workers":{"kind":"started","id":"a"},"other":1}',
		lines[3].replace('complete', 'x'.repeat(2049)), lines[3] + '\r', lines[3] + '\n',
		'{"id":"a","result":' + '['.repeat(33) + '0' + ']'.repeat(33) + '}'] {
		if _, _, _ := decode_frame(bad, members) {
			assert false, bad
		}
	}
}

fn test_worker_lease_limits_and_deferred_release() {
	assert contracts.plugin_lease(10, 20, 15, true) == 15
	assert contracts.plugin_lease(10, 15, 20, true) == 15
	assert contracts.plugin_lease(10, 15, 0, false) == 15
	assert contracts.plugin_lease(10, 15, 0, true) == 0
	assert !contracts.plugin_publish(10, 15, 15, 18, false)
	assert !contracts.plugin_publish(10, 9, 15, 15, false)
	assert !contracts.plugin_publish(10, 11, 15, 15, true)
	assert contracts.plugin_publish(10, 14, 15, 15, false)
	assert contracts.plugin_budget(29999, 30000, 12288, 65536, true)
	assert !contracts.plugin_budget(30000, 30000, 32, 0, true)
	assert !contracts.plugin_budget(100, 30000, 12289, 0, true)
	assert !contracts.plugin_budget(100, 30000, 80, 65537, true)
	assert contracts.plugin_release(false, true, false, false) == 1
	assert contracts.plugin_release(true, true, true, false) == 2
	assert contracts.plugin_release(true, false, false, false) == 0
}
