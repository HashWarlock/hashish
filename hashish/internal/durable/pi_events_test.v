module durable

import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2
import os
import time

fn sdk_reference() !map[string]json2.Any {
	payload := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-providers.json').to_string()
	return parse_json(payload)!.as_map()
}

fn sdk_access(action string, target string) bool {
	if action == 'tool' { return target == 'lookup' }
	return action in ['model', 'api', 'usage', 'progress', 'thinking'] && target.contains('/')
}

fn sdk_cases(samples json2.Any, b PiBinding) ![]json2.Any {
	return parse_json(encode(samples).replace('@provider@', b.provider)
		.replace('@model@', b.model_id).replace('@api@', b.api))!.as_array()
}

fn sdk_check_trace(binding PiBinding, example map[string]json2.Any, classifier bool) !int {
	s := start_pi_call(binding, sdk_access)!
	defer { s.close() }
	trace := field(example, 'trace').as_array()
	reason := str_field(example, 'reason')
	for i, evt in trace {
		if _ := s.receipt() {
			assert false
		}
		s.push(i, evt)!
		if !classifier && reason != 'error' {
			snapshot := s.snapshot()!.as_map()
			key := if i == trace.len - 1 { 'message' } else { 'partial' }
			ref := field(evt.as_map(), key).as_map()
			assert render(field(snapshot, 'content'), .canonical) == render(field(ref, 'content'), .canonical), '${binding.provider} ${reason} event ${i}'
			assert str_field(snapshot, 'provider') == binding.provider
			assert str_field(snapshot, 'model') == binding.model_id
			assert str_field(snapshot, 'stopReason') == str_field(ref, 'stopReason')
		}
	}
	r := s.receipt()!
	assert r.reported
	assert r.binding == binding
	assert r.reason == reason
	expected := field(example, 'usage').as_map()
	assert r.usage.input == field(expected, 'input').i64()
	assert r.usage.output == field(expected, 'output').i64()
	assert r.usage.cache_read == field(expected, 'cacheRead').i64()
	assert r.usage.cache_write == field(expected, 'cacheWrite').i64()
	assert r.usage.total_tokens == field(expected, 'totalTokens').i64()
	assert !r.str().contains('redacted-fixture-diagnostic')
	if reason == 'stop' {
		answer := s.answer()!.as_map()
		if classifier {
			assert field(answer, 'approved').f64() == 0.75
		} else {
			assert str_field(answer, 'answer') == 'Billing is ready.'
			assert answer.len == 1
		}
	} else {
		if _ := s.answer() {
			assert false
		}
		if reason == 'error' {
			if _ := s.snapshot() {
				assert false
			}
		}
	}
	if _ := s.push(trace.len, trace.last()) {
		assert false
	}
	assert s.receipt()! == r
	return trace.len
}

fn test_every_pinned_sdk_provider_and_binding() ! {
	ref := sdk_reference()!
	assert str_field(ref, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut all := map[string]bool{}
	mut streams := map[string]bool{}
	mut times := []i64{}
	mut count := 0
	mut calls := 0
	for item in field(ref, 'routes').as_array() {
		row := item.as_map()
		provider := str_field(row, 'provider')
		binding := PiBinding{provider, str_field(row, 'api'), 'test/' + provider}
		kind := field(row, 'kind').int()
		assert pi_binding(provider, binding.api) == kind
		key := if kind == 1 { 'chat' } else { 'classifier' }
		cases := sdk_cases(field(ref, key), binding)!
		assert cases.len == if kind == 1 { 3 } else { 2 }
		clock := time.new_stopwatch()
		for example in cases {
			count += sdk_check_trace(binding, example.as_map(), kind == 2)!
			calls++
		}
		times << clock.elapsed().nanoseconds()
		all[provider] = true
		if kind == 1 { streams[provider] = true }
	}
	assert count == field(ref, 'frames').int() && count == 2486 && calls == 190
	assert all.len == 44 && streams.len == 43 && 'typesafe' !in streams
	if os.getenv('HASHISH_PI_BENCH') == '1' { println(json2.encode(times)) }
}

struct SdkPermission {
mut:
	action string
}

fn test_reject_wrong_identity_out_of_order_and_withdrawal() ! {
	ref := sdk_reference()!
	b := PiBinding{'openai', 'openai-responses', 'test/openai'}
	if _ := start_pi_call(PiBinding{ ...b, api: 'anthropic-messages' }, sdk_access) {
		assert false
	}
	trace := field(sdk_cases(field(ref, 'chat'), b)![0].as_map(), 'trace').as_array()
	for mode in ['api', 'provider', 'model', 'sequence', 'usage', 'duplicate', 'revoked', 'content',
		'reason'] {
		mut grant := &SdkPermission{}
		s := start_pi_call(b, fn [mut grant] (action string, target string) bool {
			return action != grant.action && sdk_access(action, target)
		})!
		mut denied := false
		for i, e in trace {
			mut event := e.as_map().clone()
			mut seq := i
			if i == 1 {
				if mode == 'revoked' { grant.action = 'thinking' }
				if mode == 'sequence' { seq++ }
				if mode == 'duplicate' { seq-- }
				if mode in ['provider', 'api', 'model'] {
					mut partial := field(event, 'partial').as_map().clone()
					partial[mode] = 'other'
					event['partial'] = partial
				}
			}
			if i == trace.len - 1 {
				mut msg := field(event, 'message').as_map().clone()
				if mode == 'usage' {
					mut invalid := field(msg, 'usage').as_map().clone()
					invalid['output'] = -1
					msg['usage'] = invalid
				}
				if mode == 'content' { msg['content'] = []json2.Any{} }
				if mode == 'reason' { msg['stopReason'] = 'error' }
				event['message'] = msg
			}
			s.push(seq, event) or {
				denied = true
				break
			}
		}
		assert denied, mode
		if _ := s.snapshot() {
			assert false
		}
		if _ := s.receipt() {
			assert false
		}
		if _ := s.answer() {
			assert false
		}
		s.close()
	}
}

fn test_classifier_usage_absence_and_expired_access() ! {
	b := PiBinding{'typesafe', 'typesafe-system-one', 'test/typesafe'}
	mut grant := &SdkPermission{}
	s := start_pi_call(b, fn [mut grant] (action string, target string) bool {
		return action != grant.action && sdk_access(action, target)
	})!
	ref := sdk_reference()!
	row := sdk_cases(field(ref, 'classifier'), b)![0].as_map()
	mut result := field(row, 'trace').as_array()[0].as_map().clone()
	result.delete('usage')
	s.push(0, result)!
	assert !s.receipt()!.reported
	grant.action = 'model'
	if _ := s.answer() {
		assert false
	}
	grant.action = ''
	if _ := s.receipt() {
		assert false
	}
}
