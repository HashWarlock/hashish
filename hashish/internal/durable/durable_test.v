module durable

import hashish.internal.chord
import hashish.internal.model { encode, field, parse_json, sha, str_field }
import json2
import os
import rand

fn sample_root() string {
	return os.join_path(os.temp_dir(), 'hashish-durable-' + rand.uuid_v4())
}

fn person(user string) string {
	return 'mapper@' + sha(user)
}

fn edit(id string, revision int, action string) map[string]json2.Any {
	mut args := {
		'id': json2.Any(id)
		'revision': json2.Any(revision)
		'action': json2.Any(action)
		'requestId': json2.Any(rand.uuid_v4())
	}
	match action {
		'create', 'rename', 'fork' { args['title'] = 'Vroom ' + action }
		'message' { args['message'] = 'Delivery date?\n📦' }
		'pin', 'unpin', 'submit' {
			args['target'] = 'component:Queue'
			if action != 'unpin' { args['hash'] = sha('queue') }
			if action == 'submit' { args['skill'] = 'brief' }
		}
		else {}
	}
	return args
}

fn deny(root string, args map[string]json2.Any) {
	if _ := apply(root, 'shop', person('a'), args) { assert false, 'Unexpectedly accepted request' }
}

fn create(root string) !string {
	id := rand.uuid_v4()
	apply(root, 'shop', person('a'), edit(id, 0, 'create'))!
	return id
}

fn test_transcript_idempotency_and_revision_conflicts() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	assert list(root, 'shop')!.len == 0
	assert !os.exists(root)
	id := rand.uuid_v4()
	a := person('a')
	b := person('b')
	start := edit(id, 0, 'create')
	first := apply(root, 'shop', a, start)!
	message := edit(id, 1, 'message')
	posted := apply(root, 'shop', b, message)!
	assert posted.as_map()['revision']!.int() == 2
	assert apply(root, 'shop', a, start)! == first
	assert apply(root, 'shop', b, parse_json(encode(message))!.as_map())! == posted
	assert field(message, 'revision').int() == 1 && 'actor' !in message
	deny(root, message)
	deny(root, edit(id, 1, 'message'))
	mut changed := message.clone()
	changed['message'] = 'Changed'
	if _ := apply(root, 'shop', b, changed) { assert false, 'Reused request for a different message' }
	changed['revision'] = 2
	if _ := apply(root, 'shop', b, changed) { assert false, 'Reused request at current head' }
	room := read(root, 'shop', id)!.as_map()
	entries := field(room, 'entries').as_array()
	assert entries.len == 2 && str_field(entries[1].as_map(), 'actor') == b
	assert str_field(entries[1].as_map(), 'message') == str_field(message, 'message')
	assert field(room, 'messageCount').int() == 1 && field(room, 'resetRevision').int() == 0
	assert field(room, 'pins').as_array().len == 0
	summaries := list(root, 'shop')!
	assert summaries.len == 1 && !encode(summaries).contains('Delivery date')
	assert watch(root, 'shop', id, 0, 1)! == entries[..1]
	assert watch(root, 'shop', id, 1, 10)! == entries[1..]
	assert watch(root, 'shop', id, 2, 10)!.len == 0
	if _ := watch(root, 'shop', id, 3, 10) { assert false }
	if _ := read(root, 'other', id) { assert false }
	assert list(root, 'other')!.len == 0
	apply(root, 'other', a, start)!
	assert read(root, 'other', id)!.as_map()['revision']!.int() == 1
}

fn test_request_validation_is_fail_closed() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	for bad in ['', '@' + sha('a'), 'mapper@attacker', 'A@' + sha('a')] {
		if _ := apply(root, 'shop', bad, edit(id, 0, 'create')) { assert false }
	}
	for bad in [' ', '⚙'.repeat(54), 'first\nsecond', 'Bearer aaa.bbb.ccc'] {
		mut args := edit(id, 0, 'create')
		args['title'] = bad
		deny(root, args)
	}
	for bad in ['-1', '1.5', '4294967296', '9223372036854775808', 'true', 'null', '"0"'] {
		mut args := edit(id, 0, 'create')
		args['revision'] = parse_json(bad)!
		deny(root, args)
	}
	for key in ['requestId', 'id', 'product', 'actor', 'at', 'result'] {
		mut args := edit(id, 0, 'create')
		args[key] = 'arbitrary'
		deny(root, args)
	}
	assert !os.exists(root)
	apply(root, 'shop', person('a'), edit(id, 0, 'create'))!
	for bad in ['', ' \r\t ', 'a'.repeat(4097), 'a\x00b', 'Bearer aaa.bbb.ccc'] {
		mut args := edit(id, 1, 'message')
		args['message'] = bad
		deny(root, args)
	}
	for op in ['create','restore','unknown','unpin','submit','abort','complete'] {
		deny(root, edit(id, 1, op))
	}
	assert read(root, 'shop', id)!.as_map()['revision']!.int() == 1
}

fn provider_edit(id string, revision int, provider string) map[string]json2.Any {
	mut args := edit(id, revision, 'set_provider')
	args['provider'] = provider
	return args
}

fn refuse_provider() ! { return error('Provider access withdrawn') }

fn test_provider_requires_an_explicit_alias_or_clear_and_a_current_grant() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	actor := person('a')
	mut choice := provider_edit(id, 1, 'worker.alpha')
	deny(root, choice)
	if _ := set_provider(root, 'shop', actor, edit(id, 1, 'set_provider'), fn () ! {}) { assert false }
	if _ := set_provider(root, 'shop', actor, edit(id, 1, 'message'), fn () ! {}) { assert false }
	if _ := set_provider(root, 'other', actor, choice, fn () ! {}) { assert false }
	if _ := set_provider(root, 'shop', 'invalid', choice, fn () ! {}) { assert false }
	for invalid in [json2.Any(json2.null), json2.Any(false), json2.Any(0), json2.Any([]json2.Any{}),
		json2.Any(map[string]json2.Any{}), json2.Any(' '), json2.Any('trailing '), json2.Any('a/b'),
		json2.Any('Model'), json2.Any('1model'), json2.Any('model\n'), json2.Any('a'.repeat(65))] {
		mut bad := choice.clone()
		bad['provider'] = invalid
		if _ := set_provider(root, 'shop', actor, bad, fn () ! {}) { assert false }
	}
	for key in ['defaultProvider', 'message', 'actor', 'taskId', 'policyDigest'] {
		mut bad := choice.clone()
		bad[key] = 'arbitrary'
		if _ := set_provider(root, 'shop', actor, bad, fn () ! {}) { assert false }
	}
	if _ := set_provider(root, 'shop', actor, choice, refuse_provider) { assert false }
	assert current_revision(root, 'shop', id)! == 1
	// A different request wins the CAS inside the authorization check.
	if _ := set_provider(root, 'shop', actor, choice, fn [root, actor, id] () ! {
		apply(root, 'shop', actor, edit(id, 1, 'message'))!
	}) { assert false }
	assert 'defaultProvider' !in read_with_provider(root, 'shop', id)!.as_map()
	if _ := set_provider(root, 'shop', actor, choice, fn () ! {}) { assert false }
	// This time the same request commits concurrently. Access has been
	// revoked by the time the outer writer would return its replay.
	choice['revision'] = 2
	if _ := set_provider(root, 'shop', actor, choice, fn [root, actor, id, choice] () ! {
		if current_revision(root, 'shop', id)! != 2 { return error('Provider access withdrawn') }
		set_provider(root, 'shop', actor, choice, fn () ! {})!
	}) {
		assert false
	} else {
		assert err.msg() == 'Provider access withdrawn'
	}
	assert current_revision(root, 'shop', id)! == 3
	assert str_field(read_with_provider(root, 'shop', id)!.as_map(), 'defaultProvider') == 'worker.alpha'
	if _ := set_provider(root, 'shop', actor, choice, refuse_provider) { assert false }
	if _ := set_provider(root, 'shop', person('b'), choice, fn () ! {}) { assert false }
	mut altered := choice.clone()
	altered['provider'] = ''
	if _ := set_provider(root, 'shop', actor, altered, fn () ! {}) { assert false }
	altered['revision'] = 3
	if _ := set_provider(root, 'shop', actor, altered, fn () ! {}) { assert false }
	if _ := set_provider(root, 'shop', actor, provider_edit(id, 3, ''), refuse_provider) { assert false }
	receipt := set_provider(root, 'shop', actor, choice, fn () ! {})!
	apply(root, 'shop', actor, edit(id, 3, 'archive'))!
	for value in ['', 'worker.beta'] {
		if _ := set_provider(root, 'shop', actor, provider_edit(id, 4, value), fn () ! {}) { assert false }
	}
	assert set_provider(root, 'shop', actor, choice, fn () ! {})! == receipt
	assert current_revision(root, 'shop', id)! == 4
	assert field(provider_setting(root, 'shop', id)!.as_map(), 'archived') == json2.Any(true)
}

fn test_provider_is_a_private_versioned_setting_and_forks_use_the_exact_snapshot() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	actor := person('a')
	assert read_with_provider(root, 'shop', id)! == read(root, 'shop', id)!
	initial_setting := provider_setting(root, 'shop', id)!.as_map()
	assert initial_setting.len == 4 && str_field(initial_setting, 'id') == id
	assert str_field(initial_setting, 'product') == 'shop'
	assert field(initial_setting, 'revision').int() == 1
	assert field(initial_setting, 'archived') == json2.Any(false)
	if _ := provider_setting(root, 'other', id) { assert false }
	apply(root, 'shop', actor, edit(id, 1, 'message'))!
	first := 'worker.alpha_2-5'
	second := 'b'.repeat(64)
	args := provider_edit(id, 2, first)
	receipt := set_provider(root, 'shop', actor, args, fn () ! {})!
	assert receipt.as_map().len == 5 && field(receipt.as_map(), 'revision').int() == 3
	assert str_field(receipt.as_map(), 'action') == 'set_provider'
	setting := provider_setting(root, 'shop', id)!.as_map()
	assert setting.len == 5 && field(setting, 'revision').int() == 3
	assert str_field(setting, 'id') == id && str_field(setting, 'product') == 'shop'
	assert field(setting, 'archived') == json2.Any(false)
	assert str_field(setting, 'defaultProvider') == first
	assert field(read(root, 'shop', id)!.as_map(), 'messageCount').int() == 1
	if _ := reference_text(root, 'shop', id, 'entry', 3) { assert false }
	for view in [receipt, read(root, 'shop', id)!, json2.Any(list(root, 'shop')!),
		json2.Any(watch(root, 'shop', id, 0, 10)!), read_context(root, 'shop', id, 32768)!,
		transcript_page(root, 'shop', id, { 'limit': json2.Any(100) })!, export_transcript(root, 'shop', id, 3)!] {
		assert !encode(view).contains(first) && !encode(view).contains('defaultProvider')
	}
	snapshot := chord.read(root, 'shop', id)!
	assert str_field(snapshot.docs, 'provider-default') == first
	for key, value in snapshot.docs {
		if key != 'provider-default' { assert !encode(value).contains(first) }
	}
	apply(root, 'shop', actor, edit(id, 3, 'reset'))!
	assert str_field(read_with_provider(root, 'shop', id)!.as_map(), 'defaultProvider') == first
	set_provider(root, 'shop', actor, provider_edit(id, 4, second), fn () ! {})!
	clear := provider_edit(id, 5, '')
	deny(root, clear)
	reset := set_provider(root, 'shop', actor, clear, fn () ! {})!
	assert 'provider-default' !in chord.read(root, 'shop', id)!.docs
	assert provider_setting(root, 'shop', id)!.as_map().len == 4
	assert set_provider(root, 'shop', actor, args, fn () ! {})! == receipt
	assert set_provider(root, 'shop', actor, clear, fn () ! {})! == reset
	assert read_with_provider(root, 'shop', id)! == read(root, 'shop', id)!
	for index, expected in ['', '', first, first, second, ''] {
		child := rand.uuid_v4()
		mut branch := edit(child, 0, 'fork')
		branch['sourceId'] = id
		branch['sourceRevision'] = index + 1
		apply(root, 'shop', actor, branch)!
		authorized := read_with_provider(root, 'shop', child)!.as_map()
		assert ('defaultProvider' in authorized) == (expected != '')
		assert str_field(authorized, 'defaultProvider') == expected
		plain := read(root, 'shop', child)!
		assert !encode(plain).contains(first) && !encode(plain).contains(second)
	}
}

fn test_provider_setting_defaults_only_a_missing_archive_flag() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	for revision in [1, 2] {
		mut summary := checked_summary(chord.read(root, 'shop', id)!, 'shop')!
		if revision == 1 {
			summary.delete('archived')
		} else {
			summary['archived'] = 'false'
		}
		mut entry := edit(id, revision, 'rename')
		entry['actor'] = person('a')
		entry['at'] = timestamp()
		summary['title'] = field(entry, 'title')
		mut put := map[string]json2.Any{}
		commit_entry(root, 'shop', sha('fixture'), revision, mut summary, mut entry, mut put)!
		if revision == 1 {
			setting := provider_setting(root, 'shop', id)!.as_map()
			assert setting.len == 4 && field(setting, 'archived') == json2.Any(false)
		} else if _ := provider_setting(root, 'shop', id) {
			assert false
		}
	}
}

fn test_invalid_stored_provider_cannot_be_used_or_forked() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	actor := person('a')
	for broken in [json2.Any(json2.null), json2.Any(''), json2.Any('invalid/value'), json2.Any(42),
		parse_json('{"provider":"worker.local"}')!, parse_json('{"modelId":"fast"}')!,
		parse_json('{"provider":"worker.local","modelId":""}')!,
		parse_json('{"provider":"worker.local","modelId":23}')!,
		parse_json('{"provider":"worker.local","modelId":"fast","other":false}')!,
		parse_json('{"provider":"worker.local","modelId":"fast","thinkingLevel":"high"}')!,
		parse_json('{"provider":"worker.local","modelId":"fast","runThinkingLevel":"off"}')!,
		parse_json('{"provider":"worker.local","modelId":"fast","thinkingLevel":1,"runThinkingLevel":"off"}')!,
		parse_json('{"provider":"worker.local","modelId":"fast","thinkingLevel":"off","runThinkingLevel":"OFF"}')!,
		parse_json('{"provider":"worker.local","modelId":"fast","thinkingLevel":"off","runThinkingLevel":"off","x":1}')!,
		parse_json('{"provider":"","modelId":"fast"}')!] {
		id := create(root)!
		mut summary := checked_summary(chord.read(root, 'shop', id)!, 'shop')!
		mut entry := edit(id, 1, 'rename')
		entry['actor'] = actor
		entry['at'] = timestamp()
		mut put := { 'provider-default': broken }
		commit_entry(root, 'shop', sha('fixture'), 1, mut summary, mut entry, mut put)!
		assert 'defaultProvider' !in read(root, 'shop', id)!.as_map()
		if _ := read_with_provider(root, 'shop', id) { assert false }
		if _ := provider_setting(root, 'shop', id) { assert false }
		mut branch := edit(rand.uuid_v4(), 0, 'fork')
		branch['sourceId'] = id
		branch['sourceRevision'] = 2
		deny(root, branch)
	}
}

fn test_thinking_levels_require_both_values_and_an_explicit_model() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	for operation in ['set_provider', 'generate'] {
		mut args := if operation == 'generate' { inference(id, 1) } else { provider_edit(id, 1, 'model.local') }
		args['thinkingLevel'] = 'medium'
		args['runThinkingLevel'] = 'high'
		if _ := validate(args, operation) { assert false, 'Missing model' }
		args['modelId'] = 'team/model'
		assert validate(args, operation)! == 1
		for key in ['thinkingLevel', 'runThinkingLevel'] {
			mut bad := args.clone()
			bad.delete(key)
			if _ := validate(bad, operation) { assert false, 'Missing ${key}' }
			for value in [json2.Any(json2.null), json2.Any(false), json2.Any(1), json2.Any([]json2.Any{}),
				json2.Any(map[string]json2.Any{}), json2.Any(''), json2.Any('OFF'), json2.Any('max '),
				json2.Any(' medium'), json2.Any('low\n'), json2.Any('automatic'), json2.Any('x-high')] {
				bad[key] = value
				if _ := validate(bad, operation) { assert false, 'Invalid ${key}' }
			}
		}
		args['provider'] = ''
		if _ := validate(args, operation) { assert false, 'Levels on a clear' }
	}
	assert current_revision(root, 'shop', id)! == 1
}

fn test_thinking_choice_is_atomic_private_and_bound_to_the_receipt() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	actor := person('a')
	id := create(root)!
	mut args := provider_edit(id, 1, 'worker.operations')
	args['modelId'] = 'operations-deep'
	args['thinkingLevel'] = 'xhigh'
	args['runThinkingLevel'] = 'high'
	receipt := set_provider(root, 'shop', actor, args, fn () ! {})!
	assert set_provider(root, 'shop', actor, args, fn () ! {})! == receipt
	for key in ['thinkingLevel', 'runThinkingLevel'] {
		mut changed := args.clone()
		changed[key] = 'max'
		if _ := set_provider(root, 'shop', actor, changed, fn () ! {}) { assert false }
	}
	for view in [receipt, read(root, 'shop', id)!, json2.Any(list(root, 'shop')!),
		json2.Any(watch(root, 'shop', id, 0, 10)!), export_transcript(root, 'shop', id, 2)!] {
		raw := encode(view)
		for value in ['worker.operations', 'operations-deep', 'xhigh', '"high"', 'thinkingLevel',
			'runThinkingLevel', 'defaultThinkingLevel', 'defaultRunThinkingLevel'] {
			assert !raw.contains(value)
		}
	}
	assert chord.read(root, 'shop', id)!.docs[default_provider_key]!.as_map().len == 4
	set_provider(root, 'shop', actor, provider_edit(id, 2, ''), fn () ! {})!
	assert set_provider(root, 'shop', actor, args, fn () ! {})! == receipt
	assert provider_setting(root, 'shop', id)!.as_map().len == 4
	assert read_with_provider(root, 'shop', id)! == read(root, 'shop', id)!
	assert current_revision(root, 'shop', id)! == 3
}

fn test_model_choice_requires_an_exact_pair_and_keeps_both_fields_private() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	actor := person('a')
	id := create(root)!
	provider := 'worker.alpha'
	first := 'Acme/Review-v2.1:small@qa_1'
	second := 'b'.repeat(128)
	mut choice := provider_edit(id, 1, provider)
	mut generate_args := inference(id, 1)
	for invalid in [json2.Any(json2.null), json2.Any(false), json2.Any(42), json2.Any([]json2.Any{}),
		json2.Any(map[string]json2.Any{}), json2.Any(''), json2.Any('a b'), json2.Any(' x'),
		json2.Any('x\n'), json2.Any('x?code'), json2.Any('é'), json2.Any('/a'),
		json2.Any('m'.repeat(129))] {
		choice['modelId'] = invalid
		generate_args['modelId'] = invalid
		if _ := set_provider(root, 'shop', actor, choice, fn () ! {}) { assert false }
		if _ := generate(root, 'shop', actor, generate_args) { assert false }
	}
	choice['modelId'] = first
	choice['provider'] = ''
	if _ := set_provider(root, 'shop', actor, choice, fn () ! {}) { assert false }
	choice.delete('provider')
	if _ := set_provider(root, 'shop', actor, choice, fn () ! {}) { assert false }
	choice['provider'] = provider
	deny(root, choice)
	if _ := set_provider(root, 'shop', actor, choice, refuse_provider) { assert false }
	assert current_revision(root, 'shop', id)! == 1
	receipt := set_provider(root, 'shop', actor, choice, fn () ! {})!
	assert set_provider(root, 'shop', actor, choice, fn () ! {})! == receipt
	if _ := set_provider(root, 'shop', actor, choice, refuse_provider) { assert false }
	mut replacement := choice.clone()
	replacement['modelId'] = second
	if _ := set_provider(root, 'shop', actor, replacement, fn () ! {}) { assert false }
	replacement['revision'] = 2
	if _ := set_provider(root, 'shop', actor, replacement, fn () ! {}) { assert false }
	replacement['requestId'] = rand.uuid_v4()
	set_provider(root, 'shop', actor, replacement, fn () ! {})!
	assert set_provider(root, 'shop', actor, choice, fn () ! {})! == receipt
	assert str_field(provider_setting(root, 'shop', id)!.as_map(), 'defaultModelId') == second
	assert current_revision(root, 'shop', id)! == 3
	for view in [receipt, read(root, 'shop', id)!, json2.Any(list(root, 'shop')!),
		json2.Any(watch(root, 'shop', id, 0, 10)!), read_context(root, 'shop', id, 32768)!,
		transcript_page(root, 'shop', id, { 'limit': json2.Any(100) })!, export_transcript(root, 'shop', id, 3)!] {
		raw := encode(view)
		assert !raw.contains(provider) && !raw.contains(first) && !raw.contains(second)
		assert !raw.contains('defaultProvider') && !raw.contains('defaultModelId')
	}
	assert chord.read(root, 'shop', id)!.docs[default_provider_key]!.as_map().len == 2
	set_provider(root, 'shop', actor, provider_edit(id, 3, provider), fn () ! {})!
	assert 'defaultModelId' !in provider_setting(root, 'shop', id)!.as_map()
	set_provider(root, 'shop', actor, provider_edit(id, 4, ''), fn () ! {})!
	assert default_provider_key !in chord.read(root, 'shop', id)!.docs
}

fn test_reset_message_is_validated_and_committed_once_with_its_marker() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	actor := person('a')
	apply(root, 'shop', actor, edit(id, 1, 'pin'))!
	mut reset := edit(id, 2, 'reset')
	for invalid in [json2.Any(json2.null), json2.Any(7), json2.Any(false), json2.Any(''),
		json2.Any(' \t\n '), json2.Any('🚦'.repeat(1024) + 'x'), json2.Any('a\x00b'),
		json2.Any('Bearer aaa.bbb.ccc'), json2.Any('{"nested":{"api_key":"private-value"}}')] {
		reset['message'] = invalid
		deny(root, reset)
	}
	reset['message'] = '🚦'.repeat(1024)
	mut forged := reset.clone()
	forged['role'] = 'assistant'
	deny(root, forged)
	assert watch(root, 'shop', id, 2, 10)!.len == 0
	receipt := apply(root, 'shop', actor, reset)!
	assert field(receipt.as_map(), 'revision').int() == 3
	assert str_field(receipt.as_map(), 'action') == 'reset' && 'message' !in receipt.as_map()
	assert apply(root, 'shop', actor, reset)! == receipt
	events := watch(root, 'shop', id, 2, 10)!
	assert events.len == 1 && str_field(events[0].as_map(), 'action') == 'reset'
	assert field(events[0].as_map(), 'message') == field(reset, 'message')
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'resetRevision').int() == 3 && field(room, 'messageCount').int() == 1
	assert field(room, 'pinCount').int() == 0 && field(room, 'pins').as_array().len == 0
	assert 'hasResetMessage' !in room && !encode(list(root, 'shop')!).contains('🚦')
	if _ := seen_answer(root, 'shop', id, 3) { assert false }
	if _ := apply(root, 'shop', person('b'), reset) { assert false }
	mut changed := reset.clone()
	changed['message'] = 'Different continuation'
	deny(root, changed)
	changed.delete('message')
	deny(root, changed)
	changed['requestId'] = rand.uuid_v4()
	changed['message'] = 'Stale continuation'
	deny(root, changed)
	apply(root, 'shop', actor, edit(id, 3, 'archive'))!
	changed['revision'] = 4
	deny(root, changed)
	apply(root, 'shop', actor, edit(id, 4, 'restore'))!
	submit(root, 'shop', actor, edit(id, 5, 'submit'))!
	changed['revision'] = 6
	deny(root, changed)
	assert apply(root, 'shop', actor, reset)! == receipt
	assert current_revision(root, 'shop', id)! == 6
}

fn test_pin_archive_reset_and_historical_fork() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	a := person('a')
	for i, op in ['pin','message','archive'] {
		apply(root, 'shop', a, edit(id, i + 1, op))!
	}
	for op in ['message','pin','reset','archive','rename'] { deny(root, edit(id, 4, op)) }
	apply(root, 'shop', a, edit(id, 4, 'restore'))!
	mut repin := edit(id, 5, 'pin')
	repin['hash'] = sha('new')
	apply(root, 'shop', a, repin)!
	state := read(root, 'shop', id)!.as_map()
	assert field(state, 'pinCount').int() == 1
	assert str_field(field(state, 'pins').as_array()[0].as_map(), 'hash') == sha('new')
	for i, op in ['unpin','rename','reset'] {
		apply(root, 'shop', a, edit(id, i + 6, op))!
	}
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'resetRevision').int() == 9 && field(room, 'messageCount').int() == 0
	assert field(room, 'pins').as_array().len == 0 && field(room, 'entries').as_array().len == 9
	assert str_field(room, 'title') == 'Vroom rename'
	child := rand.uuid_v4()
	mut branch := edit(child, 0, 'fork')
	branch['sourceId'] = id
	branch['sourceRevision'] = 10
	deny(root, branch)
	branch['sourceRevision'] = 3
	if _ := apply(root, 'other', a, branch) { assert false }
	apply(root, 'shop', a, branch)!
	forked := read(root, 'shop', child)!.as_map()
	assert field(forked, 'messageCount').int() == 1
	assert str_field(field(forked, 'pins').as_array()[0].as_map(), 'hash') == sha('queue')
	entries := field(forked, 'entries').as_array()
	assert entries.len == 4 && entries[2].as_map()['inherited']!.bool()
	assert str_field(entries[2].as_map(), 'sourceId') == id
	assert field(forked, 'revision').int() == 1
	assert watch(root, 'shop', child, 0, 100)!.len == 1
	assert list(root, 'shop')!.len == 2
	apply(root, 'shop', a, edit(id, 9, 'message'))!
	assert read(root, 'shop', child)!.as_map() == forked
	branch['id'] = rand.uuid_v4()
	branch['sourceRevision'] = 10
	apply(root, 'shop', a, branch)!
	after := read(root, 'shop', str_field(branch, 'id'))!.as_map()
	assert field(after, 'entries').as_array().len == 2 && field(after, 'pinCount').int() == 0
}

fn outcome() map[string]json2.Any {
	return {
		'digest':        json2.Any(sha('packet'))
		'evidenceCount': json2.Any(3)
		'bytes':         json2.Any(4128)
		'omitted':       json2.Any(0)
	}
}

fn test_task_leases_are_scoped_recoverable_and_redacted() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	a := person('a')
	b := person('b')
	id := create(root)!
	args := edit(id, 1, 'submit')
	first := submit(root, 'shop', a, args)!
	task_id := str_field(first.as_map(), 'taskId')
	assert task_id == str_field(args, 'requestId')
	if _ := claim(root, 'shop', b, id, task_id) { assert false }
	if _ := claim(root, 'other', a, id, task_id) { assert false }
	claimed := checkpoint(root, 'shop', a, id, task_id, .claim, '', {}, false, 1000)!.as_map()
	assert field(claimed, 'attempt').int() == 1
	lease := str_field(claimed, 'lease')
	assert lease != ''
	assert !encode(read(root, 'shop', id)!).contains(lease)
	assert !encode(watch(root, 'shop', id, 0, 10)!).contains(lease)
	if _ := checkpoint(root, 'shop', a, id, task_id, .claim, '', {}, false, 30999) { assert false }
	if _ := checkpoint(root, 'shop', a, id, task_id, .complete, lease, outcome(), false, 31000) { assert false }
	// A crash left the first lease behind. A new worker takes over at expiry.
	second := claim(root, 'shop', a, id, task_id)!.as_map()
	assert field(second, 'attempt').int() == 2
	current := str_field(second, 'lease')
	assert current != lease
	if _ := complete(root, 'shop', a, id, task_id, lease, outcome()) { assert false }
	if _ := complete(root, 'shop', b, id, task_id, current, outcome()) { assert false }
	mut injected := outcome()
	injected['output'] = 'raw data'
	if _ := complete(root, 'shop', a, id, task_id, current, injected) { assert false }
	// An unrelated edit advances the revision without losing the task.
	apply(root, 'shop', b, edit(id, 4, 'message'))!
	finished := complete(root, 'shop', a, id, task_id, current, outcome())!.as_map()
	assert str_field(finished, 'status') == 'completed'
	assert field(finished, 'result').as_map() == outcome()
	assert 'lease' !in finished
	assert submit(root, 'shop', a, args)! == first
	assert str_field(claim(root, 'shop', a, id, task_id)!.as_map(), 'status') == 'completed'
	if _ := claim(root, 'shop', b, id, task_id) { assert false }
	if _ := fail(root, 'shop', a, id, task_id, current, true) { assert false }
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'activeTasks').int() == 0
	assert field(room, 'revision').int() == 6
	assert field(room, 'tasks').as_array().len == 1
	assert field(room, 'entries').as_array().map(str_field(it.as_map(), 'action')) == [
		'create','submit','claim','claim','message','complete',
	]
	assert !encode(room).contains(current)
}

fn test_interrupted_and_retryable_work_has_a_durable_attempt_limit() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	a := person('a')
	for reason in ['retry_limit', 'restart_limit', 'declined'] {
		id := create(root)!
		args := edit(id, 1, 'submit')
		task_id := str_field(submit(root, 'shop', a, args)!.as_map(), 'taskId')
		deny(root, edit(id, 2, 'archive'))
		deny(root, edit(id, 2, 'reset'))
		for i in 1 .. 4 {
			now := i64(i) * 30000
			task := checkpoint(root, 'shop', a, id, task_id, .claim, '', {}, false, now)!.as_map()
			assert field(task, 'attempt').int() == i && str_field(task, 'status') == 'running'
			if reason == 'restart_limit' { continue }
			response := checkpoint(root, 'shop', a, id, task_id, .fail,
				str_field(task, 'lease'), {}, reason != 'declined', now + 5)!.as_map()
			if reason == 'declined' { break }
			if i < 3 { assert str_field(response, 'status') == 'pending' }
		}
		finished := claim(root, 'shop', a, id, task_id)!.as_map()
		assert str_field(finished, 'status') == 'failed'
		assert str_field(finished, 'reason') == reason
		assert 'lease' !in finished
		assert field(finished, 'attempt').int() == if reason == 'declined' { 1 } else { 3 }
		room := read(root, 'shop', id)!.as_map()
		assert field(room, 'activeTasks').int() == 0
		apply(root, 'shop', a, edit(id, field(room, 'revision').int(), 'archive'))!
	}
}

fn test_abort_fences_late_completion_without_reissuing_work() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	a := person('a')
	id := create(root)!
	args := edit(id, 1, 'submit')
	task_id := str_field(submit(root, 'shop', a, args)!.as_map(), 'taskId')
	lease := str_field(claim(root, 'shop', a, id, task_id)!.as_map(), 'lease')
	mut cancel := edit(id, 3, 'abort')
	cancel['taskId'] = task_id
	if _ := abort(root, 'shop', person('b'), cancel) { assert false }
	receipt_data := abort(root, 'shop', a, cancel)!
	assert abort(root, 'shop', a, cancel)! == receipt_data
	if _ := complete(root, 'shop', a, id, task_id, lease, outcome()) { assert false }
	assert str_field(claim(root, 'shop', a, id, task_id)!.as_map(), 'status') == 'aborted'
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'activeTasks').int() == 0 && field(room, 'revision').int() == 4
}

fn write_in_parallel(root string, args map[string]json2.Any) string {
	value := apply(root, 'shop', person('a'), args) or { return err.msg() }
	return encode(value)
}

fn claim_in_parallel(root string, id string, task_id string) string {
	task := claim(root, 'shop', person('a'), id, task_id) or { return err.msg() }
	return str_field(task.as_map(), 'lease')
}

fn test_competing_writers_and_workers_share_one_revision_order() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	request := edit(id, 1, 'message')
	first := spawn write_in_parallel(root, request)
	retry := spawn write_in_parallel(root, request)
	ack := first.wait()
	replayed := retry.wait()
	assert replayed == ack && ack == encode(apply(root, 'shop', person('a'), request)!)
	left := spawn write_in_parallel(root, edit(id, 2, 'pin'))
	right := spawn write_in_parallel(root, edit(id, 2, 'rename'))
	results := [left.wait(), right.wait()]
	assert results.count(it == 'Revision conflict') == 1
	task_id := str_field(submit(root, 'shop', person('a'), edit(id, 3, 'submit'))!.as_map(), 'taskId')
	a := spawn claim_in_parallel(root, id, task_id)
	b := spawn claim_in_parallel(root, id, task_id)
	claims := [a.wait(), b.wait()]
	assert claims.count(it == 'Vroom task unavailable') == 1
	lease := claims.filter(it != 'Vroom task unavailable')[0]
	complete(root, 'shop', person('a'), id, task_id, lease, outcome())!
	entries := watch(root, 'shop', id, 0, 100)!
	assert entries.len == 6
	assert entries.map(field(it.as_map(), 'revision').int()) == [1,2,3,4,5,6]
}

fn test_pin_limit_allows_replacing_an_existing_target_and_utf8_limits_count_bytes() ! {
	assert text_ok('🌅'.repeat(1024), 4096, true)
	assert !text_ok('🌅'.repeat(1025), 4096, true)
	mut pins := []json2.Any{}
	mut pin := edit(rand.uuid_v4(), 1, 'pin')
	for i in 0 .. 64 {
		pin['target'] = 'node:' + i.str()
		pins = edit_pins(pins, pin)!
	}
	pin['hash'] = sha('change')
	pins = edit_pins(pins, pin)!
	assert pins.len == 64 && str_field(pins.last().as_map(), 'hash') == sha('change')
	pin['target'] = 'node:64'
	if _ := edit_pins(pins, pin) { assert false, 'Room accepted a 65th target' }
}

fn test_context_compacts_only_active_messages_across_pages_and_forks() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	a := person('a')
	id := create(root)!
	for invalid in [2047, 65537] {
		if _ := read_context(root, 'shop', id, invalid) { assert false }
	}
	apply(root, 'shop', a, edit(id, 1, 'pin'))!
	for i in 0 .. 70 {
		mut note := edit(id, i + 2, 'message')
		note['message'] = 'Note ' + i.str()
		apply(root, 'shop', a, note)!
	}
	apply(root, 'shop', a, edit(id, 72, 'rename'))!
	full := read(root, 'shop', id)!.as_map()
	active := field(full, 'entries').as_array()[2..72]
	for budget in [2048, 4096, 65536] {
		view := read_context(root, 'shop', id, budget)!.as_map()
		skipped := field(view, 'omittedEntries').int()
		assert (skipped == 0) == (budget == 65536)
		assert field(view, 'pins') == field(full, 'pins')
		assert field(view, 'entries').as_array() == active[skipped..]
		assert field(view, 'revision').int() == 73
		assert 'tasks' !in view
	}
	if _ := read_context(root, 'other', id, 2048) { assert false }
	assert read(root, 'shop', id)!.as_map() == full
	// Reuse the first active message ordinal after a reset. An old branch
	// must resolve that ordinal at its frozen revision.
	apply(root, 'shop', a, edit(id, 73, 'reset'))!
	apply(root, 'shop', a, edit(id, 74, 'message'))!
	child := rand.uuid_v4()
	mut branch := edit(child, 0, 'fork')
	branch['sourceId'] = id
	branch['sourceRevision'] = 72
	apply(root, 'shop', a, branch)!
	apply(root, 'shop', a, edit(child, 1, 'message'))!
	view := read_context(root, 'shop', child, 65536)!.as_map()
	entries := field(view, 'entries').as_array()
	assert entries.len == 71 && field(view, 'omittedEntries').int() == 0
	assert str_field(entries[0].as_map(), 'message') == 'Note 0'
	assert str_field(entries[69].as_map(), 'sourceId') == id
	assert field(entries[69].as_map(), 'inherited').bool()
	assert 'inherited' !in entries.last().as_map()
	apply(root, 'shop', a, edit(child, 2, 'reset'))!
	mut big := edit(child, 3, 'message')
	big['message'] = 'x'.repeat(4096)
	apply(root, 'shop', a, big)!
	small := read_context(root, 'shop', child, 2048)!.as_map()
	assert field(small, 'entries').as_array().len == 0
	assert field(small, 'omittedEntries').int() == 1
	assert field(small, 'pins').as_array().len == 0
	assert field(read_context(root, 'shop', child, 65536)!.as_map(), 'entries').as_array().len == 1
}

fn inference(id string, revision int) map[string]json2.Any {
	mut args := edit(id, revision, 'generate')
	args['provider'] = 'model.local'
	args['prompt'] = 'Explain the cutoff 📦'
	args['contextDigest'] = sha('context')
	args['policyDigest'] = sha('policy')
	return args
}

fn response() map[string]json2.Any {
	return {
		'text': json2.Any('A second pickup needs approval.')
		'model': json2.Any('local/assistant:1.3')
		'inputTokens': json2.Any(123)
		'outputTokens': json2.Any(7)
	}
}

fn test_requested_model_fences_first_preview_and_all_completion_paths() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	actor := person('a')
	selected := 'local/assistant:1.3'
	other := 'Local/assistant:1.3'
	mut args := inference(id, 1)
	args['modelId'] = selected
	receipt := generate(root, 'shop', actor, args)!
	task_id := str_field(receipt.as_map(), 'taskId')
	claimed := claim(root, 'shop', actor, id, task_id)!.as_map()
	assert str_field(claimed, 'modelId') == selected
	lease := str_field(claimed, 'lease')
	mut altered := args.clone()
	altered['modelId'] = other
	if _ := generate(root, 'shop', actor, altered) { assert false }
	altered.delete('modelId')
	if _ := generate(root, 'shop', actor, altered) { assert false }
	// A new default for this worker cannot retarget the running request.
	mut choice := provider_edit(id, 3, 'model.local')
	choice['modelId'] = other
	set_provider(root, 'shop', actor, choice, fn () ! {})!
	before := chord.read(root, 'shop', id)!
	mut wrong := response()
	wrong['model'] = other
	if _ := preview(root, 'shop', actor, id, task_id, lease, other, 'A second') { assert false }
	if _ := respond(root, 'shop', actor, id, task_id, lease, wrong) { assert false }
	mut empty := wrong.clone()
	empty['text'] = ''
	empty['stopReason'] = 'length'
	empty['outputTokens'] = 0
	if _ := respond_in_window(root, 'shop', actor, id, task_id, lease, empty, 100) { assert false }
	assert chord.read(root, 'shop', id)!.docs == before.docs
	preview(root, 'shop', actor, id, task_id, lease, selected, 'A second')!
	if _ := preview(root, 'shop', actor, id, task_id, lease, other, 'A second pickup') { assert false }
	if _ := respond(root, 'shop', actor, id, task_id, lease, wrong) { assert false }
	assert current_revision(root, 'shop', id)! == 5
	terminal := respond(root, 'shop', actor, id, task_id, lease, response())!
	assert field(terminal.as_map(), 'modelId') == json2.Any(selected)
	assert encode(task_info(root, 'shop', id, task_id)!) == encode(terminal)
	assert generate(root, 'shop', actor, args)! == receipt
	assert current_revision(root, 'shop', id)! == 6
	if _ := respond(root, 'shop', actor, id, task_id, lease, response()) { assert false }
	assert_meter(root, sha('a'), 1)!
}

fn test_provider_changes_do_not_retarget_running_queued_held_or_pending_tasks() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	actor := person('a')
	running := generate(root, 'shop', actor, inference(id, 1))!
	job := str_field(running.as_map(), 'taskId')
	lease := str_field(claim(root, 'shop', actor, id, job)!.as_map(), 'lease')
	mut follow := inference(id, 3)
	follow['afterTaskId'] = job
	generate(root, 'shop', actor, follow)!
	mut held := inference(id, 4)
	held['waitForRelease'] = true
	generate(root, 'shop', actor, held)!
	next := generate(root, 'shop', actor, inference(id, 5))!
	keys := [job, str_field(follow, 'requestId'), str_field(held, 'requestId'),
		str_field(next.as_map(), 'taskId')].map('task-' + it)
	before := chord.select_docs(root, 'shop', id, keys)!
	assert before.revision == 6 && before.docs.len == 4
	for index, alias in ['model.another', ''] {
		set_provider(root, 'shop', actor, provider_edit(id, 6 + index, alias), fn () ! {})!
		after := chord.select_docs(root, 'shop', id, keys)!
		assert after.docs == before.docs
		assert field(read(root, 'shop', id)!.as_map(), 'activeTasks').int() == 4
		assert pending_in_room(root, 'shop', actor, id, 10, ['model.another'])!.len == 0
		assert pending_in_room(root, 'shop', actor, id, 10, ['model.local'])!.len == 1
	}
	result := respond(root, 'shop', actor, id, job, lease, response())!.as_map()
	assert str_field(result, 'status') == 'completed'
	assert str_field(result, 'provider') == 'model.local'
}

fn test_generation_preserves_the_input_revision_and_replays_one_fenced_reply() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	a := person('a')
	b := person('b')
	apply(root, 'shop', a, edit(id, 1, 'pin'))!
	apply(root, 'shop', a, edit(id, 2, 'message'))!
	original := read_context(root, 'shop', id, 32768)!
	args := inference(id, 3)
	deny(root, args)
	ack := generate(root, 'shop', a, args)!
	task_id := str_field(ack.as_map(), 'taskId')
	assert task_id == str_field(args, 'requestId')
	assert field(ack.as_map(), 'revision').int() == 4
	assert generate(root, 'shop', a, args)! == ack
	if _ := generate(root, 'shop', b, args) { assert false }
	mut altered := args.clone()
	altered['policyDigest'] = sha('changed')
	if _ := generate(root, 'shop', a, altered) { assert false }
	first := checkpoint(root, 'shop', a, id, task_id, .claim, '', {}, false, 1000)!.as_map()
	assert field(first, 'leaseUntil').i64() == 91000
	lease := str_field(first, 'lease')
	task := task_info(root, 'shop', id, task_id)!.as_map()
	assert 'lease' !in task && str_field(task, 'kind') == 'generation'
	assert field(task, 'inputRevision').int() == 3
	for key in ['provider','prompt','contextDigest','policyDigest'] {
		assert field(task, key) == field(args, key)
	}
	assert pending(root, 'shop', b, 1)!.len == 0
	assert pending(root, 'shop', a, 1)!.len == 1
	if _ := checkpoint(root, 'shop', a, id, task_id, .claim, '', {}, false, 90999) { assert false }
	second := claim(root, 'shop', a, id, task_id)!.as_map()
	assert field(second, 'attempt').int() == 2
	current := str_field(second, 'lease')
	assert current != lease && pending(root, 'shop', a, 1)!.len == 0
	if _ := respond(root, 'shop', a, id, task_id, lease, response()) { assert false }
	if _ := respond(root, 'shop', b, id, task_id, current, response()) { assert false }
	if _ := complete(root, 'shop', a, id, task_id, current, outcome()) { assert false }
	apply(root, 'shop', b, edit(id, 6, 'unpin'))!
	apply(root, 'shop', b, edit(id, 7, 'message'))!
	assert read_context_at(root, 'shop', id, 3, 32768)! == original
	for invalid in [-1, 0, 9] {
		if _ := read_context_at(root, 'shop', id, invalid, 32768) { assert false }
	}
	terminal := respond(root, 'shop', a, id, task_id, current, response())!.as_map()
	assert str_field(terminal, 'status') == 'completed'
	assert 'lease' !in terminal && 'text' !in field(terminal, 'result').as_map()
	assert field(field(terminal, 'result').as_map(), 'inputTokens').int() == 123
	assert encode(claim(root, 'shop', a, id, task_id)!) == encode(terminal)
	if _ := respond(root, 'shop', a, id, task_id, current, response()) { assert false }
	assert generate(root, 'shop', a, args)! == ack
	full := read(root, 'shop', id)!.as_map()
	assert field(full, 'activeTasks').int() == 0 && field(full, 'messageCount').int() == 4
	assert encode(field(full, 'tasks').as_array()[0]) == encode(terminal)
	assert !encode(full).contains(current)
	updates := watch(root, 'shop', id, 3, 100)!
	assert updates.map(str_field(it.as_map(), 'action')) == ['generate','claim','claim','unpin','message','respond']
	assert str_field(updates[0].as_map(), 'message') == str_field(args, 'prompt')
	assert str_field(updates[0].as_map(), 'role') == 'user'
	assert 'prompt' !in updates[0].as_map()
	final_entry := updates.last().as_map()
	assert str_field(final_entry, 'provider') == 'model.local'
	assert str_field(final_entry, 'model') == 'local/assistant:1.3'
	assert str_field(final_entry, 'role') == 'assistant'
	assert str_field(final_entry, 'message') == str_field(response(), 'text')
	assert str_field(final_entry, 'taskId') == task_id
	assert !encode(updates).contains(current)
	apply(root, 'shop', a, edit(id, 9, 'reset'))!
	assert field(read_context(root, 'shop', id, 32768)!.as_map(), 'entries').as_array().len == 0
	assert read_context_at(root, 'shop', id, 3, 32768)! == original
	child := rand.uuid_v4()
	mut branch := edit(child, 0, 'fork')
	branch['sourceId'] = id
	branch['sourceRevision'] = 9
	apply(root, 'shop', a, branch)!
	inherited_view := read_context(root, 'shop', child, 32768)!.as_map()
	messages := field(inherited_view, 'entries').as_array()
	assert messages.map(str_field(it.as_map(), 'action')) == ['message','generate','message','respond']
	assert messages.all(str_field(it.as_map(), 'sourceId') == id)
	assert field(read(root, 'shop', child)!.as_map(), 'tasks').as_array().len == 0
	if _ := task_info(root, 'shop', child, task_id) { assert false }
}

fn test_generation_rejects_provider_envelopes_and_cross_settlement() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	a := person('a')
	id := create(root)!
	for key, value in {
		'prompt': 'Bearer aaa.bbb.ccc'
		'provider': '../arbitrary'
		'contextDigest': 'unbound'
		'policyDigest': ''
		'actor': a
		'inputRevision': '2'
	} {
		mut invalid := inference(id, 1)
		invalid[key] = value
		if _ := generate(root, 'shop', a, invalid) { assert false, key }
	}
	queued := generate(root, 'shop', a, inference(id, 1))!
	task_id := str_field(queued.as_map(), 'taskId')
	lease := str_field(claim(root, 'shop', a, id, task_id)!.as_map(), 'lease')
	for key in ['text','model','inputTokens','outputTokens','debug'] {
		mut bad := response()
		bad[key] = ' '
		if _ := respond(root, 'shop', a, id, task_id, lease, bad) { assert false, key }
	}
	for key in ['inputTokens','outputTokens'] {
		for value in ['-1', '2.5', 'true', 'null', '10000001', '"3"', '4294967296'] {
			mut bad := response()
			bad[key] = parse_json(value)!
			if _ := respond(root, 'shop', a, id, task_id, lease, bad) { assert false, value }
		}
	}
	for text in ['Bearer aaa.bbb.ccc','x'.repeat(4097)] {
		mut bad := response()
		bad['text'] = text
		if _ := respond(root, 'shop', a, id, task_id, lease, bad) { assert false }
	}
	for model in ['bad id','./file','model\nname','x'.repeat(129)] {
		mut bad := response()
		bad['model'] = model
		if _ := respond(root, 'shop', a, id, task_id, lease, bad) { assert false }
	}
	assert field(read(root, 'shop', id)!.as_map(), 'revision').int() == 3
	mut cancel := edit(id, 3, 'abort')
	cancel['taskId'] = task_id
	abort(root, 'shop', a, cancel)!
	if _ := respond(root, 'shop', a, id, task_id, lease, response()) { assert false }
	check := submit(root, 'shop', a, edit(id, 4, 'submit'))!
	check_id := str_field(check.as_map(), 'taskId')
	check_lease := str_field(claim(root, 'shop', a, id, check_id)!.as_map(), 'lease')
	if _ := respond(root, 'shop', a, id, check_id, check_lease, response()) { assert false }
	complete(root, 'shop', a, id, check_id, check_lease, outcome())!
	assert pending(root, 'shop', a, 100)!.len == 0
}

fn test_pending_discovery_is_owner_scoped_bounded_ordered_and_revalidated() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	a := person('a')
	b := person('b')
	// SQLite orders room IDs lexically when two timestamps have the same millisecond.
	mut rooms := [create(root)!, create(root)!]
	rooms.sort()
	first, second := rooms[0], rooms[1]
	for limit in [0,101] {
		if _ := pending(root, 'shop', a, limit) { assert false }
	}
	old := str_field(generate(root, 'shop', a, inference(first, 1))!.as_map(), 'taskId')
	other := str_field(submit(root, 'shop', b, edit(first, 2, 'submit'))!.as_map(), 'taskId')
	newer := str_field(submit(root, 'shop', a, edit(second, 1, 'submit'))!.as_map(), 'taskId')
	results := pending(root, 'shop', a, 100)!
	assert results.len == 2 && results.all(it.as_map().len == 3)
	assert results.map(str_field(it.as_map(), 'taskId')) == [old,newer]
	assert results.map(str_field(it.as_map(), 'kind')) == ['generation','check']
	assert results.map(str_field(it.as_map(), 'id')) == [first,second]
	assert pending(root, 'shop', a, 1)! == results[..1]
	assert pending_for(root, 'shop', a, 1, [])! == results[1..]
	assert pending_in_room(root, 'shop', a, first, 1, [])!.len == 0
	assert pending_in_room(root, 'shop', a, second, 1, [])! == results[1..]
	assert pending_in_room(root, 'shop', b, second, 1, [])!.len == 0
	for invalid in ['', '../room', '00000000-0000-4000-b000-000000000010'] {
		if _ := pending_in_room(root, 'shop', a, invalid, 1, []) { assert false }
	}
	assert pending_for(root, 'shop', a, 1, ['model.other'])! == results[1..]
	assert pending_for(root, 'shop', a, 1, ['model.local'])! == results[..1]
	assert pending_for(root, 'shop', a, 100, ['model.local'])! == results
	assert pending(root, 'other', a, 100)!.len == 0
	assert pending(root, 'shop', b, 100)!.map(str_field(it.as_map(), 'taskId')) == [other]
	assert !encode(list(root, 'shop')!).contains('activeTaskIds')
	assert 'activeTaskIds' !in read(root, 'shop', first)!.as_map()
	assert 'activeTaskIds' !in read_context(root, 'shop', first, 32768)!.as_map()
	lease := str_field(claim(root, 'shop', a, first, old)!.as_map(), 'lease')
	assert pending(root, 'shop', a, 100)! == results[1..]
	fail(root, 'shop', a, first, old, lease, true)!
	assert pending(root, 'shop', a, 100)! == results
	for attempt in 2 .. 4 {
		worker := checkpoint(root, 'shop', a, first, old, .claim, '', {}, false, i64(attempt) * 90000)!
		assert field(worker.as_map(), 'attempt').int() == attempt
	}
	assert pending(root, 'shop', a, 100)! == results
	assert str_field(claim(root, 'shop', a, first, old)!.as_map(), 'reason') == 'restart_limit'
	assert pending(root, 'shop', a, 100)! == results[1..]
}

fn test_legacy_outstanding_checks_are_discoverable_before_and_after_queue_upgrade() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	a := person('a')
	check := submit(root, 'shop', a, edit(id, 1, 'submit'))!
	task_id := str_field(check.as_map(), 'taskId')
	// Reproduce the older summary layout without a private queue.
	mut legacy := list(root, 'shop')![0].as_map().clone()
	assert 'activeTaskIds' !in legacy && field(legacy, 'activeTasks').int() == 1
	mut entry := edit(id, 2, 'rename')
	entry['at'] = timestamp()
	entry['actor'] = a
	legacy['title'] = field(entry, 'title')
	mut put := map[string]json2.Any{}
	commit_entry(root, 'shop', sha('legacy'), 2, mut legacy, mut entry, mut put)!
	assert pending(root, 'shop', a, 100)!.map(str_field(it.as_map(), 'taskId')) == [task_id]
	queued := generate(root, 'shop', a, inference(id, 3))!
	gen_id := str_field(queued.as_map(), 'taskId')
	assert pending(root, 'shop', a, 100)!.map(str_field(it.as_map(), 'taskId')) == [task_id,gen_id]
	current := claim(root, 'shop', a, id, task_id)!.as_map()
	complete(root, 'shop', a, id, task_id, str_field(current, 'lease'), outcome())!
	assert pending(root, 'shop', a, 100)!.map(str_field(it.as_map(), 'taskId')) == [gen_id]
}

fn test_discovery_skips_revoked_generations_before_applying_limit() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	a := person('a')
	for i in 1 .. 9 {
		generate(root, 'shop', a, inference(id, i))!
	}
	mut approved := inference(id, 9)
	approved['provider'] = 'model.approved'
	generate(root, 'shop', a, approved)!
	assert pending_for(root, 'shop', a, 1, [])!.len == 0
	assert pending_for(root, 'shop', person('b'), 1, ['model.approved'])!.len == 0
	results := pending_for(root, 'shop', a, 1, ['model.approved'])!
	assert results.len == 1
	assert str_field(results[0].as_map(), 'taskId') == str_field(approved, 'requestId')
	assert str_field(results[0].as_map(), 'kind') == 'generation'
}

fn publish_metered(root string, actor string, id string, task_id string, lease string) bool {
	respond(root, 'shop', actor, id, task_id, lease, response()) or { return false }
	return true
}

fn assert_meter(root string, user string, count i64) ! {
	record := usage(root, 'shop', user)!.as_map()
	assert record.len == 3
	assert field(record, 'responses').i64() == count
	assert field(record, 'inputTokens').i64() == count * 123
	assert field(record, 'outputTokens').i64() == count * 7
}

fn test_usage_is_subject_scoped_and_counts_only_accepted_room_local_responses() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	user := sha('a')
	one := person('a')
	two := 'analyst@' + user
	other := person('b')
	assert_meter(root, user, 0)!
	if _ := usage(root, 'shop', one) { assert false }
	assert !os.exists(root)
	id := create(root)!
	x := str_field(generate(root, 'shop', one, inference(id, 1))!.as_map(), 'taskId')
	y := str_field(generate(root, 'shop', two, inference(id, 2))!.as_map(), 'taskId')
	lease_x := str_field(claim(root, 'shop', one, id, x)!.as_map(), 'lease')
	lease_y := str_field(claim(root, 'shop', two, id, y)!.as_map(), 'lease')
	assert_meter(root, user, 0)!
	// Two agents of one subject may settle concurrently. CAS retries must
	// read the updated meter, and a duplicate cannot charge the user twice.
	a := spawn publish_metered(root, one, id, x, lease_x)
	b := spawn publish_metered(root, two, id, y, lease_y)
	ok_a, ok_b := a.wait(), b.wait()
	assert ok_a && ok_b
	assert !publish_metered(root, one, id, x, lease_x)
	assert_meter(root, user, 2)!
	assert_meter(root, sha('b'), 0)!
	assert field(usage(root, 'elsewhere', user)!.as_map(), 'responses').i64() == 0
	child := rand.uuid_v4()
	mut fork_request := edit(child, 0, 'fork')
	fork_request['sourceId'] = id
	fork_request['sourceRevision'] = 7
	apply(root, 'shop', one, fork_request)!
	assert_meter(root, user, 2)!
	for i, actor in [one, other] {
		args := inference(child, 1 + 3 * i)
		task_id := str_field(generate(root, 'shop', actor, args)!.as_map(), 'taskId')
		lease := str_field(claim(root, 'shop', actor, child, task_id)!.as_map(), 'lease')
		assert publish_metered(root, actor, child, task_id, lease)
	}
	apply(root, 'shop', one, edit(child, 7, 'reset'))!
	assert_meter(root, user, 3)!
	assert_meter(root, sha('b'), 1)!
	for i, owner in [user, sha('b')] {
		detail := model_stats(root, owner)!
		models := field(detail, 'models').as_array()
		assert models.len == 1
		assert field(models[0].as_map(), 'responses').int() == [3, 1][i]
		assert field(detail, 'unattributed').as_map() == empty_usage()
	}
	assert !encode(read(root, 'shop', child)!).contains(meter_key(user)!)
	assert !encode(watch(root, 'shop', id, 0, 100)!).contains(meter_key(user)!)
}

fn test_usage_overflow_prevents_partial_reply_or_task_completion() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	a := person('a')
	task_id := str_field(generate(root, 'shop', a, inference(id, 1))!.as_map(), 'taskId')
	lease := str_field(claim(root, 'shop', a, id, task_id)!.as_map(), 'lease')
	mut previous := empty_usage()
	for bad in [json2.Any(-1), json2.Any('5'), json2.Any(0.5), json2.Any(u64(max_i64) + 1)] {
		previous['responses'] = bad
		if _ := sum_usage(previous, empty_usage()) { assert false }
	}
	previous['responses'] = max_i64
	mut summary := list(root, 'shop')![0].as_map().clone()
	mut entry := edit(id, 3, 'rename')
	entry['at'] = timestamp()
	entry['actor'] = a
	summary['title'] = field(entry, 'title')
	mut put := {meter_key(sha('a'))!: stored_usage(previous)}
	commit_entry(root, 'shop', sha('meter-limit'), 3, mut summary, mut entry, mut put)!
	assert !publish_metered(root, a, id, task_id, lease)
	assert str_field(task_info(root, 'shop', id, task_id)!.as_map(), 'status') == 'running'
	assert watch(root, 'shop', id, 4, 100)!.len == 0
	assert field(usage(root, 'shop', sha('a'))!.as_map(), 'responses').i64() == max_i64
}

fn test_exact_room_references_and_current_pins() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	user := person('a')
	apply(root, 'shop', user, edit(id, 1, 'message'))!
	apply(root, 'shop', user, edit(id, 2, 'rename'))!
	assert reference_text(root,'shop',id,'summary',1)! == 'Vroom create'
	assert reference_text(root,'shop',id,'summary',3)! == 'Vroom rename'
	assert reference_text(root,'shop',id,'entry',2)! == 'Delivery date?\n📦'
	if _ := reference_text(root,'shop',id,'entry',3) { assert false }
	if _ := reference_text(root,'shop',id,'summary',4) { assert false }
	assert reference_pins(root,'shop',id)!.allows('product:shop',sha('current'))
	mut args := edit(id, 3, 'pin')
	args['target'] = 'product:shop'
	apply(root,'shop',user,args)!
	assert !reference_pins(root,'shop',id)!.allows('product:shop',sha('changed'))
	assert reference_pins(root,'shop',id)!.allows('product:shop',sha('queue'))
	assert !reference_pins(root,'shop',id)!.allows('component:Queue',sha('queue'))
	apply(root,'shop',user,edit(id, 4,'pin'))!
	assert reference_pins(root,'shop',id)!.allows('component:Queue',sha('queue'))
	apply(root,'shop',user,edit(id, 5,'unpin'))!
	assert !reference_pins(root,'shop',id)!.allows('component:Queue',sha('queue'))
}

fn test_pinned_generation_previews_recovery_and_context() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-partial.json').to_string()
	traces := field(parse_json(raw)!.as_map(), 'traces').as_array()
	assert traces.len == 7
	for value in traces {
		row := value.as_map()
		root := sample_root()
		defer { os.rmdir_all(root) or {} }
		a := person('a')
		id := create(root)!
		mut args := inference(id, 1)
		args['prompt'] = field(row, 'prompt')
		task_id := str_field(generate(root, 'shop', a, args)!.as_map(), 'taskId')
		first := claim(root, 'shop', a, id, task_id)!.as_map()
		mut lease := str_field(first, 'lease')
		model_name := str_field(response(), 'model')
		mut prefix := ''
		expected := field(row, 'previews').as_array()
		for i, delta in field(row, 'deltas').as_array() {
			prefix += delta.str()
			preview(root, 'shop', a, id, task_id, lease, model_name, prefix)!
			live := read(root, 'shop', id)!.as_map()
			task := field(live, 'tasks').as_array()[0].as_map()
			assert 'lease' !in task && 'result' !in task
			assert field(field(task, 'preview').as_map(), 'text') == expected[i]
			assert field(live, 'messageCount').int() == 1 && field(live, 'activeTasks').int() == 1
			assert field(read_context(root, 'shop', id, 32768)!.as_map(), 'entries').as_array().len == 1
			assert_meter(root, sha('a'), 0)!
		}
		end := str_field(row, 'end')
		if end == 'restart' {
			latest := checkpoint(root, 'shop', a, id, task_id, .claim, '', {}, false,
				field(first, 'leaseUntil').i64())!.as_map()
			assert 'preview' !in latest && field(latest, 'attempt').int() == 2
			if _ := preview(root, 'shop', a, id, task_id, lease, model_name, prefix + ' late') { assert false }
			lease = str_field(latest, 'lease')
		}
		if end == 'abort' {
			mut cancel := edit(id, 3 + expected.len, 'abort')
			cancel['taskId'] = task_id
			ack := abort(root, 'shop', a, cancel)!
			assert abort(root, 'shop', a, cancel)! == ack
			assert_meter(root, sha('a'), 0)!
		} else {
			mut answer := response()
			answer['text'] = field(row, 'answer')
			respond(root, 'shop', a, id, task_id, lease, answer)!
			assert_meter(root, sha('a'), 1)!
		}
		if _ := preview(root, 'shop', a, id, task_id, lease, model_name, prefix + ' late') { assert false }
		assert 'preview' !in task_info(root, 'shop', id, task_id)!.as_map()
		events := watch(root, 'shop', id, 0, 100)!
		assert events.filter(str_field(it.as_map(), 'action') == 'preview').len == expected.len
		saved := events.filter('interrupted' in it.as_map())
		if str_field(row, 'aborted') == '' {
			assert saved.len == 0
		} else {
			assert saved.len == 1
			assert field(field(saved[0].as_map(), 'interrupted').as_map(), 'text') == field(row, 'aborted')
			assert 'message' !in saved[0].as_map()
		}
		window := read_context(root, 'shop', id, 32768)!.as_map()
		assert field(window, 'entries').as_array().map(str_field(it.as_map(), 'message')) ==
			field(row, 'context').as_array().map(it.str())
	}
}

fn test_generation_progress_rejects_unsafe_content_rewrites_and_lost_leases() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	a := person('a')
	id := create(root)!
	task_id := str_field(generate(root, 'shop', a, inference(id, 1))!.as_map(), 'taskId')
	task := claim(root, 'shop', a, id, task_id)!.as_map()
	lease := str_field(task, 'lease')
	name := str_field(response(), 'model')
	for bad in ['', ' ', 'Bearer aaa.bbb.ccc', 'GH_TOKEN=synthetic', '{"password":"example"}',
		'\xff','bad\x1b[31m','a'.repeat(4097)] {
		if _ := preview(root, 'shop', a, id, task_id, lease, name, bad) { assert false, bad }
	}
	if _ := preview(root, 'shop', a, id, task_id, lease, 'bad model', 'A') { assert false }
	if _ := preview(root, 'shop', person('b'), id, task_id, lease, name, 'A') { assert false }
	if _ := preview(root, 'shop', a, id, task_id, '', name, 'A') { assert false }
	if _ := checkpoint(root, 'shop', a, id, task_id, .preview, lease, {
		'model':json2.Any(name), 'text':json2.Any('A')
	}, false, field(task, 'leaseUntil').i64()) { assert false }
	preview(root, 'shop', a, id, task_id, lease, name, 'A draft')!
	for rewrite in ['A', 'A draft', 'B draft'] {
		if _ := preview(root, 'shop', a, id, task_id, lease, name, rewrite) { assert false }
	}
	if _ := preview(root, 'shop', a, id, task_id, lease, 'different', 'A draft!') { assert false }
	if _ := respond(root, 'shop', a, id, task_id, lease, response()) { assert false }
	assert field(read(root, 'shop', id)!.as_map(), 'revision').int() == 4
	fail(root, 'shop', a, id, task_id, lease, true)!
	second := str_field(claim(root, 'shop', a, id, task_id)!.as_map(), 'lease')
	preview(root, 'shop', a, id, task_id, second, name, 'Other preview')!
	fail(root, 'shop', a, id, task_id, second, false)!
	room := read(root, 'shop', id)!
	assert !encode(room).contains('Other preview')
	assert encode(room).count('A draft') == 1
	assert_meter(root, sha('a'), 0)!
	mut input := edit(id, 8, 'submit')
	ack := submit(root, 'shop', a, input)!
	check := str_field(ack.as_map(), 'taskId')
	other := str_field(claim(root, 'shop', a, id, check)!.as_map(), 'lease')
	if _ := preview(root, 'shop', a, id, check, other, name, 'A draft') { assert false }
}

fn test_cancellation_tolerates_only_intervening_previews_of_the_same_task() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	a := person('a')
	task_id := str_field(generate(root, 'shop', a, inference(id, 1))!.as_map(), 'taskId')
	other := str_field(generate(root, 'shop', a, inference(id, 2))!.as_map(), 'taskId')
	lease := str_field(claim(root, 'shop', a, id, task_id)!.as_map(), 'lease')
	preview(root, 'shop', a, id, task_id, lease, 'local', 'A')!
	mut cancel := edit(id, 4, 'abort')
	cancel['taskId'] = other
	if _ := abort(root, 'shop', a, cancel) { assert false }
	cancel['taskId'] = task_id
	cancel['revision'] = 3
	if _ := abort(root, 'shop', a, cancel) { assert false }
	apply(root, 'shop', a, edit(id, 5, 'message'))!
	preview(root, 'shop', a, id, task_id, lease, 'local', 'AB')!
	preview(root, 'shop', a, id, task_id, lease, 'local', 'ABC')!
	cancel['revision'] = 4
	if _ := abort(root, 'shop', a, cancel) { assert false }
	cancel['revision'] = 6
	if _ := abort(root, 'shop', person('b'), cancel) { assert false }
	deny(root, edit(id, 6, 'message'))
	ack := abort(root, 'shop', a, cancel)!
	assert field(ack.as_map(), 'revision').int() == 9
	assert abort(root, 'shop', a, cancel)! == ack
	last := watch(root, 'shop', id, 8, 1)![0].as_map()
	assert str_field(field(last, 'interrupted').as_map(), 'text') == 'ABC'
	cancel['revision'] = 8
	if _ := abort(root, 'shop', a, cancel) { assert false }
}

fn model_stats(root string, user string) !map[string]json2.Any {
	return field(usage_report(root, 'shop', user)!, 'usageByModel').as_map()
}

fn test_model_usage_legacy_clients_identical_model_names_and_wide_counts() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	user := sha('a')
	actor := person('a')
	// Emulate a pre-breakdown room with one counter beyond a double's
	// exact integer range. Keep those counts with no invented provider.
	large := i64(9007199254740993)
	before := {
		'responses': json2.Any(large)
		'inputTokens': json2.Any(large)
		'outputTokens': json2.Any(i64(2))
	}
	mut summary := list(root, 'shop')![0].as_map().clone()
	mut entry := edit(id, 1, 'rename')
	entry['at'] = timestamp()
	entry['actor'] = actor
	summary['title'] = field(entry, 'title')
	mut put := {meter_key(user)!: stored_usage(before)}
	commit_entry(root, 'shop', sha('prior'), 1, mut summary, mut entry, mut put)!
	for i, provider in ['zeta', 'alpha', 'zeta'] {
		mut args := inference(id, 2 + 3 * i)
		args['provider'] = provider
		task_id := str_field(generate(root, 'shop', actor, args)!.as_map(), 'taskId')
		lease := str_field(claim(root, 'shop', actor, id, task_id)!.as_map(), 'lease')
		assert publish_metered(root, actor, id, task_id, lease)
	}
	assert field(usage(root, 'shop', user)!.as_map(), 'inputTokens').i64() == large + 369
	stats := model_stats(root, user)!
	assert encode(field(stats, 'unattributed')) == encode(before)
	rows := field(stats, 'models').as_array()
	assert rows.len == 2
	for i, row in rows {
		assert str_field(row.as_map(), 'provider') == ['alpha', 'zeta'][i]
		assert str_field(row.as_map(), 'model') == 'local/assistant:1.3'
		assert field(row.as_map(), 'responses').int() == i + 1
		assert field(row.as_map(), 'totalTokens').int() == 130 * (i + 1)
	}
	assert !encode(stats).contains('pickup')
	assert !encode(stats).contains(id)
	assert field(model_stats(root, sha('b'))!, 'models').as_array().len == 0
}

fn test_model_meter_rejects_corrupt_and_unreconciled_charges() ! {
	total := {
		'responses': json2.Any(i64(1))
		'inputTokens': json2.Any(i64(6))
		'outputTokens': json2.Any(i64(1))
	}
	for name in ['bad', 'provider/', 'x b/y', 'provider/a b', '/m'] {
		mut meter := ModelMeter{}
		if _ := meter.collect({name: stored_usage(total)}, total) { assert false }
	}
	for bad in ['-1', '01', '0', '5', '7', '1.0', '9223372036854775808'] {
		mut row := stored_usage(total).as_map().clone()
		row['inputTokens'] = bad
		mut meter := ModelMeter{}
		if _ := meter.collect({'provider/m': json2.Any(row)}, total) { assert false }
	}
	mut meter := ModelMeter{}
	if _ := meter.collect({'a/x': stored_usage(total), 'a/y': stored_usage(total)}, total) {
		assert false
	}
}

fn test_model_usage_cap_preserves_old_keys_and_unattributed_counts() ! {
	weight := {
		'responses': json2.Any(i64(1))
		'inputTokens': json2.Any(i64(0))
		'outputTokens': json2.Any(i64(0))
	}
	mut invalid := weight.clone()
	invalid['responses'] = i64(0)
	invalid['inputTokens'] = i64(1)
	if _ := usage_document(stored_usage(invalid)) { assert false }
	mut rows := map[string]json2.Any{}
	for i in 0 .. max_room_models {
		rows['p${i}/local/assistant:1.3'] = stored_usage(weight)
	}
	mut counts := weight.clone()
	counts['responses'] = i64(max_room_models)
	key := meter_key(sha('a'))!
	subkey := 'models-' + key
	mut docs := {key: stored_usage(counts), subkey: json2.Any(rows)}
	for provider in ['overflow', 'p0'] {
		mut put := map[string]json2.Any{}
		put_usage(chord.Snapshot{docs: docs}, key, provider, response(), mut put)!
		assert (subkey in put) == (provider == 'p0')
		for name, value in put { docs[name] = value }
	}
	mut meter := ModelMeter{}
	aggregate := usage_document(field(docs, key))!
	others := meter.collect(field(docs, subkey), aggregate)!
	assert field(aggregate, 'responses').int() == max_room_models + 2
	assert meter.responses.len == max_room_models
	assert meter.responses['p0/local/assistant:1.3'] == 2
	assert field(others, 'responses').int() == 1
	assert field(others, 'inputTokens').int() == 123
	assert field(others, 'outputTokens').int() == 7
}

fn test_withdrawn_model_ids_do_not_starve_approved_work_on_the_same_provider() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	actor := person('a')
	for i in 1 .. 9 {
		mut revoked := inference(id, i)
		revoked['modelId'] = 'team/retired'
		generate(root, 'shop', actor, revoked)!
	}
	mut approved := inference(id, 9)
	approved['modelId'] = 'team/review'
	generate(root, 'shop', actor, approved)!
	allowed := [queue_model('model.local', 'team/review')]
	assert pending_for(root, 'shop', actor, 8, ['model.local'])!.len == 0
	assert pending_for(root, 'shop', actor, 8, ['model.local/team'])!.len == 0
	assert pending_for(root, 'shop', actor, 8, ['model.other/team/review'])!.len == 0
	for turns in [pending_for(root, 'shop', actor, 8, allowed)!,
		pending_in_room(root, 'shop', actor, id, 8, allowed)!] {
		assert turns.len == 1
		assert str_field(turns[0].as_map(), 'taskId') == str_field(approved, 'requestId')
	}
}

fn test_queue_filters_both_thinking_levels_before_the_scan_limit() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	actor := person('a')
	provider := 'model.local'
	model_id := 'team/review'
	assert queue_choice(provider, '', '', '') == provider
	assert queue_choice(provider, model_id, '', '') == queue_model(provider, model_id)
	// The old approvals allowed a different requested level, a different
	// effective level, or worker selection without an explicit level.
	cases := [['high', 'high'], ['medium', 'medium'], ['', ''], ['off', 'off'], ['medium', 'high']]
	mut tasks := []string{}
	for i, levels in cases {
		mut args := inference(id, i + 1)
		args['modelId'] = model_id
		if levels[0] != '' {
			args['thinkingLevel'] = levels[0]
			args['runThinkingLevel'] = levels[1]
		}
		receipt := generate(root, 'shop', actor, args)!
		tasks << str_field(receipt.as_map(), 'taskId')
		if i == 4 {
			assert generate(root, 'shop', actor, args)! == receipt
			for key in ['thinkingLevel', 'runThinkingLevel'] {
				mut changed := args.clone()
				changed[key] = 'low'
				if _ := generate(root, 'shop', actor, changed) { assert false }
			}
		}
	}
	for i, levels in cases {
		allowed := [queue_choice(provider, model_id, levels[0], levels[1])]
		for found in [pending_for(root, 'shop', actor, 1, allowed)!,
			pending_in_room(root, 'shop', actor, id, 1, allowed)!] {
			assert found.len == 1 && str_field(found[0].as_map(), 'taskId') == tasks[i]
		}
	}
	for event in watch(root, 'shop', id, 1, 10)! {
		assert 'thinkingLevel' !in event.as_map() && 'runThinkingLevel' !in event.as_map()
	}
	claimed := claim(root, 'shop', actor, id, tasks.last())!.as_map()
	assert str_field(claimed, 'thinkingLevel') == 'medium'
	assert str_field(claimed, 'runThinkingLevel') == 'high'
}
