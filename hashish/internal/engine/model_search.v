module engine

import hashish.internal.model { field, sorted_keys, str_field }
import hashish.internal.roomsearch
import json2

// Catalogs are rebuilt from the authenticated policy for this request.
// Never accept provider rows, revisions, permissions or scores from a client.
fn (h Harness) provider_hits(actor string, provider string, query string) ![]json2.Any {
	mut accounts := []roomsearch.PickerAccount{}
	for name in sorted_keys(h.broker.skills.keys()) {
		if !h.model_allowed(actor, name) { continue }
		worker := h.broker.skills[name].worker
		mut rows := []roomsearch.PickerRow{}
		for id in worker.model_ids { rows << roomsearch.PickerRow{model: id, name: id} }
		// Single-model workers have only their public alias. Never invent a
		// model ID on the wire or expose the extension name.
		if rows.len == 0 {
			rows << roomsearch.PickerRow{name: name}
		}
		accounts << roomsearch.PickerAccount{name, name, name, rows}
	}
	picker := roomsearch.model_picker(accounts, fn [h, actor] (name string) string {
		if !h.model_allowed(actor, name) { return '' }
		return name
	})!
	ranked := picker.grouped(map[string]i64{}, provider).rank(query)!
	mut result := []json2.Any{}
	for hit in ranked.matches {
		mut row := {'provider': json2.Any(hit.provider)}
		if hit.info.model != '' { row['modelId'] = hit.info.model }
		result << json2.Any(row)
	}
	return result
}

fn (h Harness) provider_menu(host Host, id string, args map[string]json2.Any) !json2.Any {
	if 'query' !in args { return h.room_with_provider(host, id, true)! }
	raw := field(args, 'query')
	if raw !is string || raw.str().trim_space() == '' || raw.str().runes().len > 500 {
		return error('Invalid model search')
	}
	room := h.room_with_provider(host, id, true)!
	mut row := room.as_map().clone()
	if field(row, 'archived') != json2.Any(false) { return error('Model search unavailable') }
	current := str_field(row, 'defaultProvider')
	hits := h.provider_hits(host.actor, current, raw.str())!
	// Reopen after ranking. A policy or signed-in identity can change
	// during the read. A new selection still needs approval at commit.
	if host.identify()!.principal()! != host.user { return error('Vroom account changed') }
	live := host.open(h.root, false)!
	grants := live.grants(host.user, host.actor)!
	skills := live.map_skills(host.actor, grants.workflow_only)
	if live.broker.product_id != h.broker.product_id || live.broker.pin != h.broker.pin
		|| 'vroom.read' !in skills || 'vroom.generate' !in skills
		|| hits.any(!live.model_allowed(host.actor, str_field(it.as_map(), 'provider'))) {
		return error('Model provider access changed')
	}
	row['modelMatches'] = json2.Any(hits)
	return json2.Any(row)
}
