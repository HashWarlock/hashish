module engine

import hashish.internal.durable

fn test_memory_frame_preserves_bytes_and_removes_only_one_cr() ! {
	mut input := MemoryInput{}
	input.finish()!
	for c in 'λ☃\r' { input.put(c)! }
	first := input.line()
	for c in 'next\r\r' { input.put(c)! }
	assert input.line() == 'next\r'
	assert first == 'λ☃'
	assert input.line() == ''
	input.finish()!
	for c in 'unfinished' { input.put(c)! }
	if _ := input.finish() { assert false }
}

fn test_memory_frame_limit_applies_before_the_next_chunk() ! {
	exact := ' '.repeat(durable.jsonl_request_bytes)
	for ending in ['', '\r'] {
		mut input := MemoryInput{}
		for c in exact + ending { input.put(c)! }
		if _ := input.put(`!`) { assert false }
		if ending != '' {
			if _ := input.put(`\r`) { assert false }
		}
		assert input.line() == exact
		input.finish()!
	}
}

fn test_memory_rejection_is_private_and_the_next_request_can_proceed() ! {
	mut store := durable.new_memory_store()
	for line in ['', '{"op":"private-input"}', '{"op":"mintId"}\r', 'not json', '\xff'] {
		assert memory_reply(mut store, line, false)! == '{"error":"Request rejected"}\n'
		assert !store.is_closed()
	}
	assert memory_reply(mut store, '{"op":"mintId"}', false)! == '{"result":2}\n'
	assert memory_reply(mut store, '{"op":"close"}', false)! == '{"result":null}\n'
	assert store.is_closed()
}

fn test_memory_store_refuses_policy_before_opening_a_source() {
	for args in [['memory-store', 'missing'], ['stage-store', 'fresh'], ['stage-store', 'missing', 'fresh']] {
		if _ := vroom_command('.', 'harness.json', args) {
			assert false
		} else {
			assert err.msg() == 'Durable store operations are offline. Omit --policy.'
		}
	}
}

fn test_staged_store_aborts_on_invalid_requests_without_echo() ! {
	for line in ['', '{"op":"private-input"}', '{"op":"mintId"}\r', '{"op":"close","path":"private"}'] {
		mut store := durable.new_staged_store(map[string]string{})!
		if _ := memory_reply(mut store, line, true) {
			assert false
		} else {
			assert err.msg() == 'Staged store request rejected'
		}
		assert !store.publish_ready()
	}
	mut cancelled := durable.new_staged_store(map[string]string{})!
	assert memory_reply(mut cancelled, '{"op":"close"}', true)! == '{"result":null}\n'
	assert cancelled.is_closed()
	assert !cancelled.publish_ready()
}
