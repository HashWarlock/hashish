module durable

import json2
import math
import os
import time
import hashish.internal.model { encode }

struct PriceReference {
	revision string
	prices   []ModelPricing
	cases    []PriceSample
}

struct PriceSample {
	table    int
	usage    Usage
	expected UsageCost
}

fn price_reference() !PriceReference {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-pricing.json').to_string()
	return json2.decode[PriceReference](raw, strict: true)!
}

fn test_pricing_matches_pinned_rates_and_costs() ! {
	pi := price_reference()!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.prices.len == 6 && pi.cases.len == 132
	assert pi.prices[0].image_output == none && pi.prices[4].image_output != none
	for i, sample in pi.cases {
		cost := calculate_cost(pi.prices[sample.table], sample.usage)!
		want := sample.expected
		assert math.abs(cost.input - want.input) <= 1e-12, 'input ${i}'
		assert math.abs(cost.output - want.output) <= 1e-12, 'output ${i}'
		assert math.abs(cost.cache_read - want.cache_read) <= 1e-12, 'read ${i}'
		assert math.abs(cost.cache_write - want.cache_write) <= 1e-12, 'write ${i}'
		assert math.abs(cost.total - want.total) <= 1e-12, 'total ${i}'
		assert cost.total_from_provider == want.total_from_provider
		assert !(cost.total_from_provider or { true })
	}
}

fn test_pricing_records_a_separate_estimate_and_preserves_provider_totals() ! {
	sample := Usage{
		input:          31000
		output:         1000
		cache_read:     500
		cache_write:    501
		cache_write_1h: 200
		total_tokens:   33001
		cost:           UsageCost{ total: 1.5, total_from_provider: true }
	}
	pi := price_reference()!
	estimate := calculate_cost(pi.prices[1], sample)!
	assert math.abs(estimate.total - 0.06562) <= 1e-12
	mut estimates := UsageState{}
	estimates.record(.models, 'local/example', Usage{ ...sample, cost: estimate })!
	assert estimates.models['local/example'].cost == estimate
	assert sample.cost.total == 1.5 && (sample.cost.total_from_provider or { false })
}

fn test_pricing_rejects_invalid_tariffs_and_counts() ! {
	limit := i64(9007199254740991)
	_ := calculate_cost(ModelPricing{}, Usage{ input: limit, output: limit })!
	for sample in [Usage{ input: -1 }, Usage{ cache_read: -1 }, Usage{ cache_write: -1 },
		Usage{ cache_write: 3, cache_write_1h: 4 }, Usage{ cache_write_1h: -1 }, Usage{ output: -1 },
		Usage{ image_output: -1 }, Usage{ output: limit + 1 }, Usage{ input: limit, cache_read: 1 },
		Usage{ input: max_i64, cache_write: max_i64 }] {
		calculate_cost(ModelPricing{}, sample) or { continue }
		assert false, 'Accepted invalid counts'
	}
	for price in [ModelPricing{ base: ModelRates{ input: math.nan() } },
		ModelPricing{ base: ModelRates{ output: -0.1 } },
		ModelPricing{ base: ModelRates{ cache_read: math.inf(1) } },
		ModelPricing{ image_output: -1.0 },
		ModelPricing{ tiers: [PriceTier{ input_tokens_above: -1 }] },
		ModelPricing{ tiers: [PriceTier{ input_tokens_above: limit + 1 }] },
		ModelPricing{ tiers: [PriceTier{ input_tokens_above: 400, rates: ModelRates{ cache_write: -1.0 } }] },
		ModelPricing{ base: ModelRates{ output: 1e308 } }] {
		calculate_cost(price, Usage{ output: 2 }) or { continue }
		assert false, 'Accepted invalid rate or nonfinite amount'
	}
}

fn test_pricing_benchmark() ! {
	if os.getenv('HASHISH_PRICING_BENCH') != '1' { return }
	pi := price_reference()!
	mut ns := []i64{cap: 100}
	for round in 0 .. 110 {
		mut total := 0.0
		timer := time.new_stopwatch()
		for sample in pi.cases {
			total += calculate_cost(pi.prices[sample.table], sample.usage)!.total
		}
		elapsed := timer.elapsed().nanoseconds()
		assert total > 0
		if round >= 10 { ns << elapsed }
	}
	mut sorted := ns.clone()
	sorted.sort()
	println(encode(json2.Any({
		'estimates': json2.Any(pi.cases.len)
		'warmup':    10
		'samples':   ns.len
		'ns':        json2.Any(ns.map(json2.Any(it)))
		'p50Ns':     sorted[49]
		'p95Ns':     sorted[94]
		'p99Ns':     sorted[98]
	})))
}
