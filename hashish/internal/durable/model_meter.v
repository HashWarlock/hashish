module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, sorted_keys, str_field }
import json2

// Keep the original meter readable by old clients. Bound the sibling
// document even if a worker reports a new model identifier on every turn.
const max_room_models = 256

struct ModelMeter {
mut:
	state     UsageState
	responses map[string]i64
}

fn (mut meter ModelMeter) record(name string, row map[string]json2.Any) ! {
	count := field(row, 'responses').i64()
	next := contracts.durable_counter(meter.responses[name], count)
	if count <= 0 || next < 0 { return error('Invalid Vroom model response count') }
	input := field(row, 'inputTokens').i64()
	output := field(row, 'outputTokens').i64()
	meter.state.record(.models, name, Usage{
		input:        input
		output:       output
		total_tokens: contracts.durable_counter(input, output)
	})!
	meter.responses[name] = next
}

fn (meter ModelMeter) counts(name string) map[string]json2.Any {
	tokens := meter.state.models[name]
	return {
		'responses':    json2.Any(meter.responses[name])
		'inputTokens':  json2.Any(tokens.input)
		'outputTokens': json2.Any(tokens.output)
	}
}

// Reconcile each room separately. A surplus in one room must never hide
// a bad meter in another. No transcript scan or model inference is needed.
fn (mut meter ModelMeter) collect(value json2.Any, total map[string]json2.Any) !map[string]json2.Any {
	if value !is map[string]json2.Any || value.as_map().len !in 1 .. max_room_models + 1 {
		return error('Invalid Vroom model meter')
	}
	mut attributed := empty_usage()
	for name, entry in value.as_map() {
		row := usage_document(entry)!
		attributed = sum_usage(attributed, row)!
		meter.record(name, row)!
	}
	mut rest := empty_usage()
	for name, used in attributed {
		remaining := contracts.durable_remainder(field(total, name).i64(), used.i64())
		if remaining < 0 { return error('Inconsistent Vroom model totals') }
		rest[name] = remaining
	}
	if field(rest, 'responses').i64() == 0 && (field(rest, 'inputTokens').i64() != 0
		|| field(rest, 'outputTokens').i64() != 0) {
		return error('Inconsistent Vroom model totals')
	}
	return rest
}

fn put_usage(snapshot chord.Snapshot, key string, provider string, result map[string]json2.Any,
	mut put map[string]json2.Any) ! {
	previous := if key in snapshot.docs {
		usage_document(field(snapshot.docs, key))!
	} else {
		empty_usage()
	}
	item := {
		'responses':    json2.Any(i64(1))
		'inputTokens':  field(result, 'inputTokens')
		'outputTokens': field(result, 'outputTokens')
	}
	put[key] = stored_usage(sum_usage(previous, item)!)
	name := provider + '/' + str_field(result, 'model')
	subkey := 'models-' + key
	mut meter := ModelMeter{}
	if subkey in snapshot.docs { meter.collect(field(snapshot.docs, subkey), previous)! }
	if name !in meter.responses && meter.responses.len >= max_room_models { return }
	meter.record(name, item)!
	mut encoded := map[string]json2.Any{}
	for label, _ in meter.responses { encoded[label] = stored_usage(meter.counts(label)) }
	put[subkey] = encoded
}

fn read_meter(view chord.ReadView, product string, key string, mut meter ModelMeter) !(map[string]json2.Any, map[string]json2.Any) {
	subkey := 'models-' + key
	mut breakdown := map[string]json2.Any{}
	for snapshot in view.list(product, subkey)! {
		breakdown[snapshot.id] = field(snapshot.docs, subkey)
	}
	mut total := empty_usage()
	mut legacy := empty_usage()
	for snapshot in view.list(product, key)! {
		room := usage_document(field(snapshot.docs, key))!
		total = sum_usage(total, room)!
		rest := if snapshot.id in breakdown {
			meter.collect(field(breakdown, snapshot.id), room)!
		} else {
			room
		}
		legacy = sum_usage(legacy, rest)!
		breakdown.delete(snapshot.id)
	}
	if breakdown.len != 0 { return error('Missing Vroom usage totals') }
	return total, legacy
}

fn display_counts(counts map[string]json2.Any, attempts bool) map[string]json2.Any {
	if !attempts { return counts }
	return {
		'attempts':     field(counts, 'responses')
		'inputTokens':  field(counts, 'inputTokens')
		'outputTokens': field(counts, 'outputTokens')
	}
}

fn (meter ModelMeter) breakdown(legacy map[string]json2.Any, attempts bool) !map[string]json2.Any {
	mut models := []json2.Any{}
	for name in sorted_keys(meter.responses.keys()) {
		provider, model_id := name.split_once('/') or { return error('Invalid Vroom model key') }
		mut row := display_counts(meter.counts(name), attempts)
		row['provider'] = provider
		row['model'] = model_id
		row['totalTokens'] = meter.state.models[name].total_tokens
		models << json2.Any(row)
	}
	return {
		'models':       json2.Any(models)
		'unattributed': json2.Any(display_counts(legacy, attempts))
	}
}

fn (meter ModelMeter) attempts(total map[string]json2.Any, rest map[string]json2.Any) !map[string]json2.Any {
	mut report := meter.breakdown(rest, true)!
	for key, value in display_counts(total, true) { report[key] = value }
	return report
}

// One snapshot covers replies, tool proposals and explicitly metered failures.
// Keep the accepted response totals and their original shape for old clients.
pub fn usage_report(root string, product string, user string) !map[string]json2.Any {
	validate_scope(product)!
	key := meter_key(user)!
	mut view := chord.read_view(root)!
	defer { view.close() }
	mut accepted := ModelMeter{}
	total, legacy := read_meter(view, product, key, mut accepted)!
	mut report := {
		'usage':        json2.Any(total)
		'usageByModel': json2.Any(accepted.breakdown(legacy, false)!)
	}
	mut failed := ModelMeter{}
	failures, rest := read_meter(view, product, 'failed-' + key, mut failed)!
	if field(failures, 'responses').i64() > 0 {
		report['failedUsage'] = failed.attempts(failures, rest)!
		for name, _ in failed.responses { accepted.record(name, failed.counts(name))! }
		report['reportedUsage'] = accepted.attempts(sum_usage(total, failures)!, sum_usage(legacy, rest)!)!
	}
	return report
}
