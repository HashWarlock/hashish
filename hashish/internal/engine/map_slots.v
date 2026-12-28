module engine

import hashish.internal.canvas
import hashish.internal.contracts
import hashish.internal.model { digest, field, str_field, string_list, valid_principal }
import json2

// A browser preference may hide a contribution. Only the broker-filtered
// snapshot supplies eligible products. Do not put record identifiers or
// credentials into the browser's storage keys.
fn map_facets(user string, products []json2.Any, mut presentation map[string]json2.Any) {
	mut coding := []json2.Any{}
	mut rooms := []json2.Any{}
	mut parts := map[string]json2.Any{}
	valid := valid_principal(user)
	for raw in products {
		card := raw.as_map()
		id := str_field(card, 'id')
		same := str_field(card, 'user') == user
		permissions := string_list(card, 'permissions')
		view := 'map.view' in permissions
		nodes := field(card, 'nodes').as_array()
		show_code := contracts.facet_components(valid, same, view,
			nodes.any(str_field(it.as_map(), 'kind') in ['component', 'api']))
		show_rooms := contracts.slot_directory(valid, same, view, 'vroom.read' in permissions)
		if !contracts.slot_partition(valid, same, id != '', show_code, show_rooms) { continue }
		if show_code { coding << json2.Any(id) }
		if show_rooms { rooms << json2.Any(id) }
		parts[id] = digest([json2.Any('vroom.map.slot'), json2.Any(user), json2.Any(id)])[7..]
	}
	mut facets := map[string]json2.Any{}
	if coding.len > 0 { facets[canvas.component_plugin] = coding }
	if rooms.len > 0 { facets[canvas.room_plugin] = rooms }
	presentation['facets'] = facets
	presentation.delete('slotOwner')
	presentation.delete('slotParts')
	if parts.len > 0 {
		presentation['slotParts'] = parts
		presentation['slotOwner'] = digest([json2.Any('vroom.map.slots'), json2.Any(user)])[7..]
	}
}
