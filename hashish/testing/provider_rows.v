module testing

import hashish.internal.chord
import hashish.internal.model
import json2

// The catalog is a followed member, independent of a management call.
// A deployment owns the source and closes it after its listeners stop.
@[noinit]
pub struct ProviderRows {
	state  chord.LiveState
	input  chord.LiveSource
	signal chord.LiveSignal
}

fn provider_order() chord.RowOrder {
	return chord.RowOrder{key: ['model'], order: ['name', 'model']}
}

fn ordered_models(rows []ModelRow) !json2.Any {
	if rows.len > 65536 { return error(unavailable) }
	mut values := []json2.Any{cap: rows.len}
	for row in rows {
		if !model.valid_model_id(row.model) { return error(unavailable) }
		values << model.parse_json(json2.encode(row))!
	}
	return json2.Any(provider_order().sorted(values)!)
}

pub fn provider_rows(initial []ModelRow) !ProviderRows {
	first := ordered_models(initial)!
	state := chord.new_live_state()
	mut ready := false
	defer { if !ready { state.close() or {} } }
	input := state.writable(first)!
	signal := state.derive([input.signal()], fn (values []json2.Any) !json2.Any {
		if values[0] !is []json2.Any { return error(unavailable) }
		return values[0]
	})!
	ready = true
	return ProviderRows{state, input, signal}
}

// An invalid batch never replaces the last good snapshot. Use fail()
// for an unavailable catalog. An empty list is a successful update.
pub fn (catalog ProviderRows) publish(rows []ModelRow) ! {
	catalog.input.set(ordered_models(rows)!)!
}

pub fn (catalog ProviderRows) fail() ! {
	catalog.input.set(json2.null)!
}

pub fn (catalog ProviderRows) close() ! {
	catalog.state.close()!
}

@[noinit]
pub struct ModelCatalogWatch {
	object ClientObject
}

pub struct ModelCatalogView {
pub:
	failed bool
	rows   []ModelRow
}

pub fn (client LocalClient) follow_models(address ProviderAddress) !ModelCatalogWatch {
	object := client.hold_following(provider_object_name, 2, provider_fingerprint(),
		address.params(), [0])!
	return ModelCatalogWatch{object}
}

// A lost grant or disconnected session returns an error. Only a provider
// outage can return a failed view, and that view contains no old rows.
pub fn (watch ModelCatalogWatch) current() !ModelCatalogView {
	state := watch.object.updates()!
	if 0 in state.failed { return ModelCatalogView{failed: true} }
	value := state.values[0] or { return error(unavailable) }
	if value !is []json2.Any { return error(unavailable) }
	rows := json2.decode[[]ModelRow](model.encode(value), strict: true) or {
		return error(unavailable)
	}
	return ModelCatalogView{rows: rows}
}

pub fn (watch ModelCatalogWatch) stop() ! {
	watch.object.release()!
}
