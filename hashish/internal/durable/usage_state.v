module durable

// Checked equivalents of Pi packages/durable/src/harness/usage.ts (MIT,
// docs/vroom/PI-LICENSE). The host chooses which committed rows to include.
import hashish.internal.contracts
import math

pub struct UsageCost {
pub:
	input               f64
	output              f64
	cache_read          f64
	cache_write         f64
	total               f64
	total_from_provider ?bool
}

pub struct Usage {
pub:
	input          i64
	output         i64
	cache_read     i64
	cache_write    i64
	cache_write_1h ?i64
	reasoning      ?i64
	image_output   ?i64
	total_tokens   i64
	cost           UsageCost
}

pub enum UsageBucket {
	models
	tools
}

pub struct UsageState {
pub mut:
	models map[string]Usage
	tools  map[string]Usage
}

// An explicit zero is evidence that a provider reports the breakdown.
fn usage_breakdown(a ?i64, b ?i64) ?i64 {
	if a == none && b == none { return none }
	return contracts.durable_counter(a or { i64(0) }, b or { i64(0) })
}

fn usage_charge(a f64, b f64) !f64 {
	total := a + b
	if a < 0 || b < 0 || math.is_nan(total) || math.is_inf(total, 0) {
		return error('Invalid or overflowing usage cost')
	}
	return total
}

// Sum independent counters as reported. Reasoning and image tokens are
// already in output. Never recompute the provider's total from components.
// As in Pi, total_from_provider belongs to the first sample in a bucket.
pub fn add_usage(a Usage, b Usage) !Usage {
	next := Usage{
		input:          contracts.durable_counter(a.input, b.input)
		output:         contracts.durable_counter(a.output, b.output)
		cache_read:     contracts.durable_counter(a.cache_read, b.cache_read)
		cache_write:    contracts.durable_counter(a.cache_write, b.cache_write)
		total_tokens:   contracts.durable_counter(a.total_tokens, b.total_tokens)
		cache_write_1h: usage_breakdown(a.cache_write_1h, b.cache_write_1h)
		reasoning:      usage_breakdown(a.reasoning, b.reasoning)
		image_output:   usage_breakdown(a.image_output, b.image_output)
		cost:           UsageCost{
			input:               usage_charge(a.cost.input, b.cost.input)!
			output:              usage_charge(a.cost.output, b.cost.output)!
			cache_read:          usage_charge(a.cost.cache_read, b.cost.cache_read)!
			cache_write:         usage_charge(a.cost.cache_write, b.cost.cache_write)!
			total:               usage_charge(a.cost.total, b.cost.total)!
			total_from_provider: a.cost.total_from_provider
		}
	}
	if next.input < 0 || next.output < 0 || next.cache_read < 0 || next.cache_write < 0
		|| next.total_tokens < 0 || (next.cache_write_1h or { i64(0) }) < 0
		|| (next.reasoning or { i64(0) }) < 0 || (next.image_output or { i64(0) }) < 0 {
		return error('Invalid or overflowing usage counter')
	}
	return next
}

fn usage_name(bucket UsageBucket, name string) bool {
	if bucket == .models {
		if name.len > 64 + 1 + 128 { return false }
		provider, model_id := name.split_once('/') or { return false }
		return valid_name(provider) && valid_model(model_id)
	}
	// As with Pi's own-property checks, constructor, toString and __proto__
	// are ordinary tool names. This is a label, never a capability grant.
	return text_ok(name, 128, false) && name.bytes().all(it.is_alnum() || it in [`_`, `-`, `.`,
		`/`, `:`, `@`])
}

fn usage_entry(entries map[string]Usage, name string, delta Usage) !Usage {
	if previous := entries[name] { return add_usage(previous, delta) }
	// Validate even the first sample, retaining its provider flag.
	return add_usage(delta, Usage{})
}

// A rejected row leaves both maps unchanged.
pub fn (mut state UsageState) record(bucket UsageBucket, name string, delta Usage) ! {
	if !usage_name(bucket, name) { return error('Invalid usage bucket key') }
	match bucket {
		.models { state.models[name] = usage_entry(state.models, name, delta)! }
		.tools { state.tools[name] = usage_entry(state.tools, name, delta)! }
	}
}

fn (mut state UsageState) absorb(other UsageState) ! {
	for name, delta in other.models { state.record(.models, name, delta)! }
	for name, delta in other.tools { state.record(.tools, name, delta)! }
}

// Validate both operands in a private snapshot. A late overflow in tools
// cannot leave models updated, even when merging a ledger into itself.
pub fn (mut state UsageState) merge(other UsageState) ! {
	mut next := UsageState{}
	next.absorb(state)!
	next.absorb(other)!
	state.models = next.models.move()
	state.tools = next.tools.move()
}
