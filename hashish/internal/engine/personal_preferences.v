module engine

import hashish.internal.canvas
import hashish.internal.contracts
import hashish.internal.model { field, str_field, string_list, valid_principal }
import hashish.internal.roomlocale
import hashish.internal.roomplugins
import json2

// Like the dashboard, personal settings belong to the primary map host.
// They follow a person across its products and never enter shared snapshots.
fn (session MapSession) handle_personal(tool string, args json2.Any) !json2.Any {
	first := session.sources[0]
	same := session.sources.all(it.host.user == first.host.user)
	if !same || !valid_principal(first.host.user) { return error('Map user changed') }
	return first.host.call(first.root, Operation{
		action: 'map.' + tool
		request: {
			'product': json2.Any(first.product)
			'args':    args
			'user':    first.host.user
		}
	}) or {
		if err.msg().starts_with(roomplugins.personal_conflict + ' (trace ') {
			return error(roomplugins.personal_conflict)
		}
		return error('Personal preference unavailable. Refresh and check access.')
	}
}

fn (h Harness) personal_action(host Host, op Operation, skills map[string]string) !json2.Any {
	if !contracts.personal_access(valid_principal(host.user), 'vroom.read' in skills,
		host.user == str_field(op.request, 'user')) {
		return error('Vroom access denied')
	}
	return roomplugins.personal_preference(h.root, host.user, op.action == 'map.preferences.save',
		field(op.request, 'args').as_map())!
}

// Called only after every map source has revalidated the signed-in user.
// A broken personal store must not prevent opening a Vroom.
fn (session MapSession) personal_view(view json2.Any, primary json2.Any, device roomlocale.Device) json2.Any {
	card := field(primary.as_map(), 'product').as_map()
	first := session.sources[0]
	authorized := contracts.personal_access(valid_principal(first.host.user),
		'vroom.read' in string_list(card, 'permissions'), first.host.user == str_field(card, 'user'))
	mut result := view.as_map().clone()
	mut settings := map[string]json2.Any{}
	if authorized {
		settings = roomplugins.page_preferences(first.root, first.host.user) or { map[string]json2.Any{} }
		if detail := settings[roomplugins.detail_key] { result['personalDetail'] = detail }
	}
	if device.requested {
		if page := roomlocale.page(device, authorized, settings) {
			mut presentation := page.as_map().clone()
			presentation['facets'] = map_facets(first.host.user, field(result, 'products').as_array())
			result['presentation'] = presentation
		}
	}
	return result
}

// Use only the broker-filtered map snapshot. The client cannot nominate
// a plugin, an artifact, or the products eligible for a contribution.
fn map_facets(user string, products []json2.Any) json2.Any {
	mut ids := []json2.Any{}
	for raw in products {
		card := raw.as_map()
		nodes := field(card, 'nodes').as_array()
		if contracts.facet_components(valid_principal(user), str_field(card, 'user') == user,
			'map.view' in string_list(card, 'permissions'),
			nodes.any(str_field(it.as_map(), 'kind') in ['component', 'api'])) {
			ids << json2.Any(str_field(card, 'id'))
		}
	}
	if ids.len == 0 { return json2.Any(map[string]json2.Any{}) }
	return json2.Any({ canvas.component_plugin: json2.Any(ids) })
}
