module durable

// Equivalent of Pi packages/ai/src/models.ts calculateCost (MIT,
// docs/vroom/PI-LICENSE). Rates are amounts per million tokens.
import hashish.internal.contracts

pub struct ModelRates {
pub:
	input       f64
	output      f64
	cache_read  f64
	cache_write f64
}

pub struct PriceTier {
pub:
	input_tokens_above i64
	rates              ModelRates
}

pub struct ModelPricing {
pub:
	base         ModelRates
	image_output ?f64
	tiers        []PriceTier
}

fn (rates ModelRates) validate() ! {
	usage_charge(0, rates.input)!
	usage_charge(0, rates.output)!
	usage_charge(0, rates.cache_read)!
	usage_charge(0, rates.cache_write)!
}

// Estimate one sample, never a conversation aggregate. Preserve any separate
// provider charge on the caller's sample, including its provenance flag.
pub fn calculate_cost(pricing ModelPricing, usage Usage) !UsageCost {
	tokens := contracts.price_context(usage.input, usage.cache_read, usage.cache_write)
	long_writes := usage.cache_write_1h or { i64(0) }
	short_writes := contracts.price_short_writes(usage.cache_write, long_writes)
	images := contracts.price_images(usage.output, pricing.image_output != none,
		usage.image_output != none, usage.image_output or { i64(0) })
	if tokens < 0 || short_writes < 0 || images < 0 {
		return error('Invalid or overflowing price counters')
	}
	image_rate := usage_charge(0, pricing.image_output or { 0.0 })!
	mut rates := pricing.base
	rates.validate()!
	mut threshold := i64(-1)
	for tier in pricing.tiers {
		if !contracts.price_count(tier.input_tokens_above) {
			return error('Invalid price threshold')
		}
		tier.rates.validate()!
		if contracts.price_select(tokens, threshold, tier.input_tokens_above) {
			rates = tier.rates
			threshold = tier.input_tokens_above
		}
	}
	input := (rates.input / 1e6) * f64(usage.input)
	output := (rates.output * f64(usage.output - images) + image_rate * f64(images)) / 1e6
	read_cost := (rates.cache_read / 1e6) * f64(usage.cache_read)
	write_cost := (rates.cache_write * f64(short_writes) + rates.input * 2.0 * f64(long_writes)) / 1e6
	// Every component is nonnegative, so any non-finite term also poisons the sum.
	return UsageCost{
		input:               input
		output:              output
		cache_read:          read_cost
		cache_write:         write_cost
		total:               usage_charge(input + output + read_cost, write_cost)!
		total_from_provider: false
	}
}
