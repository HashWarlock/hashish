module extensions

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.schema
import json2

// A worker opts in through its pinned declaration. Definitions are read
// with the model list on each policy load. Never retain a previous list.
pub struct PromptCache {
pub:
	enabled       bool
	long_lived    bool
	warm          bool
	short_seconds map[string]i64
	long_seconds  map[string]i64
}

fn approved_cache(data map[string]json2.Any, ids []string) !PromptCache {
	value := data['promptCache'] or { return PromptCache{} }
	invalid := 'Invalid model prompt cache declaration'
	if ids.len == 0 || value !is map[string]json2.Any { return error(invalid) }
	options := value.as_map()
	if options.keys().any(it !in ['retention', 'warm', 'definitions'])
		|| ('retention' in options && str_field(options, 'retention') !in ['short', 'long'])
		|| ('warm' in options && field(options, 'warm') !is bool)
		|| ('definitions' in options && field(options, 'definitions') !is map[string]json2.Any) {
		return error(invalid)
	}
	mut short := map[string]i64{}
	mut extended := map[string]i64{}
	definitions := options['definitions'] or { json2.Any(map[string]json2.Any{}) }
	for id, spec in definitions.as_map() {
		if id !in ids || spec !is map[string]json2.Any { return error(invalid) }
		for tier, duration in spec.as_map() {
			seconds, outside := schema.schema_integer(duration)
			if tier !in ['short', 'long'] || outside != 0 || !schema.schema_type(duration, 'integer')
				|| contracts.model_cache_ttl(true, true, seconds) == 0 {
				return error(invalid)
			}
			if tier == 'short' { short[id] = seconds } else { extended[id] = seconds }
		}
	}
	return PromptCache{
		enabled:       true
		long_lived:    str_field(options, 'retention') == 'long'
		warm:          'warm' !in options || field(options, 'warm').bool()
		short_seconds: short
		long_seconds:  extended
	}
}

fn (c PromptCache) retention() string {
	return if c.long_lived { 'long' } else { 'short' }
}

// No browser option, prompt or poll can select a retention. Add private
// worker metadata only after validating the original closed input.
fn (worker Manifest) model_input(input map[string]json2.Any, mode WorkerMode) map[string]json2.Any {
	c := worker.prompt_cache
	summary := str_field(field(input, 'context').as_map(), 'purpose') == 'summary'
	code := contracts.model_cache_request(c.enabled, mode == .poll, mode == .generate, summary, c.long_lived)
	if code == 0 { return input }
	mut packet := input.clone()
	packet['promptCache'] = json2.Any({
		'retention': json2.Any(if code == 1 { 'none' } else { c.retention() })
		'warm':      code > 1 && c.warm
	})
	return packet
}

// Show distinct lifetimes short first, then long, sorted numerically.
// A model with an unknown or unsupported tier stays in the picker.
pub fn (worker Manifest) cache_offer() json2.Any {
	c := worker.prompt_cache
	mut tiers := []json2.Any{}
	mut models := map[string]json2.Any{}
	for tier in ['short', 'long'] {
		lifetimes := if tier == 'short' { c.short_seconds } else { c.long_seconds }
		mut unique := []i64{}
		for id in worker.model_ids {
			seconds := lifetimes[id] or { continue }
			if seconds !in unique { unique << seconds }
			ttl := contracts.model_cache_ttl(id in lifetimes, tier == c.retention(), seconds)
			if ttl <= 0 { continue }
			mut values := {
				'ttlMs': json2.Any(ttl)
			}
			delay := contracts.model_cache_delay(c.warm, seconds)
			if delay > 0 { values['refreshAfterMs'] = delay }
			models[id] = json2.Any(values)
		}
		unique.sort()
		for seconds in unique {
			tiers << json2.Any({
				'retention': json2.Any(tier)
				'seconds':   seconds
			})
		}
	}
	return json2.Any({
		'retention': json2.Any(c.retention())
		'warm':      c.warm
		'tiers':     tiers
		'models':    models
	})
}
