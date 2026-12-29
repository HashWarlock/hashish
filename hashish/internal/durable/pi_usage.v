module durable

import hashish.internal.model { field, str_field }
import json2
import math

fn provider_decimal(row map[string]json2.Any, key string) !f64 {
	v := field(row, key)
	match v {
		f32, f64, int, i64, u64, i32, u32, i16, u16, i8, u8 {}
		else { return error(stream_invalid) }
	}
	x := v.f64()
	if math.is_inf(x, 0) || math.is_nan(x) || x < 0 { return error(stream_invalid) }
	return x
}

fn provider_token_count(row map[string]json2.Any, key string) !i64 {
	if !jsonl_integer(row, key, 0) { return error(stream_invalid) }
	return query_id(row, key)!
}

pub fn pi_usage(row map[string]json2.Any) !Usage {
	cost := query_object(row, 'cost')!
	mut billed := ?bool(none)
	if 'totalFromProvider' in cost {
		v := field(cost, 'totalFromProvider')
		if v !is bool { return error(stream_invalid) }
		billed = v.bool()
	}
	return Usage{
		input:          provider_token_count(row, 'input')!
		output:         provider_token_count(row, 'output')!
		cache_read:     provider_token_count(row, 'cacheRead')!
		cache_write:    provider_token_count(row, 'cacheWrite')!
		cache_write_1h: if 'cacheWrite1h' in row {
			?i64(provider_token_count(row, 'cacheWrite1h')!)
		} else {
			none
		}
		reasoning:      if 'reasoning' in row { ?i64(provider_token_count(row, 'reasoning')!) } else { none }
		image_output:   if 'imageOutput' in row {
			?i64(provider_token_count(row, 'imageOutput')!)
		} else {
			none
		}
		total_tokens:   provider_token_count(row, 'totalTokens')!
		cost:           UsageCost{
			input:               provider_decimal(cost, 'input')!
			output:              provider_decimal(cost, 'output')!
			cache_read:          provider_decimal(cost, 'cacheRead')!
			cache_write:         provider_decimal(cost, 'cacheWrite')!
			total:               provider_decimal(cost, 'total')!
			total_from_provider: billed
		}
	}
}

// The SDK classifier result has no assistant content or streaming deltas.
// Only bounded boolean probabilities can cross this interface.
fn pi_answers(row map[string]json2.Any) !map[string]f64 {
	answers := query_object(row, 'answers')!
	if answers.len !in 1 .. 65 { return error(stream_invalid) }
	mut result := map[string]f64{}
	for key, _ in answers {
		answer := query_object(answers, key)!
		if !valid_name(key) || str_field(answer, 'type') != 'bool' || answer.len != 2 {
			return error(stream_invalid)
		}
		probability := provider_decimal(answer, 'probability')!
		if probability > 1 { return error(stream_invalid) }
		result[key] = probability
	}
	return result
}
