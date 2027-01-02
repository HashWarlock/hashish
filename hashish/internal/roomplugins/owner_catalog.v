module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import json2

// Project the product catalog through the same owner surface as a live
// runtime. This adapter never claims a process was started. Turning on a
// reviewed manifest is pending until a runtime can report activation.
pub fn (host SourceHost) owner_panel() !OwnerPanel {
	s := host.host
	return owner_panel(s.root, s.principal, fn [host] () i64 {
		mut service := host.host
		service.gate.lock()
		defer { service.gate.unlock() }
		if !service.authorized() { return 0 }
		return service.control.desk.grant
	}, fn [host] (op string, request string, grant i64) !string {
		return host.panel_operation(op, request, grant)!
	})!
}

fn (s &PublicationHost) catalog_snapshot() !string {
	mut rows := []json2.Any{}
	mut pending := map[string]json2.Any{}
	for item in s.state.items {
		manifest := item.description()
		mut current := json2.Any({
			'kind': json2.Any('free')
			'on':   item.enabled
			'from': 'app'
		})
		if item.required {
			current = json2.Any({
				'kind': json2.Any('required')
				'why':  json2.Any({
					'kind': json2.Any('admin')
				})
			})
		}
		mut row := {
			'plugin':   json2.Any(source_repository(item.key) + '/package')
			'root':     json2.Any(s.scope)
			'origin':   json2.Any('yours')
			'manifest': manifest
			'switch':   current
			'verdict':  json2.Any({
				'kind': json2.Any('chosen')
			})
			'warnings': json2.Any([]json2.Any{})
			'label':    json2.Any(source_repository(item.key))
		}
		// A manifest review grants no access to files on the host.
		row['docs'] = json2.Any({
			'readme':    json2.Any(false)
			'changelog': false
		})
		if item.enabled { pending[item.name] = json2.Any('on') }
		rows << json2.Any(row)
	}
	return model.encode({
		'revision':   json2.Any(s.state.revision)
		'supervised': false
		'discovery':  json2.Any({
			'plugins':  json2.Any(rows)
			'problems': []json2.Any{}
		})
		'owed':       json2.Any({
			'plugins':      json2.Any(pending)
			'repositories': []json2.Any{}
		})
		'marks':      json2.Any({
			'dirty':   json2.Any([]json2.Any{})
			'install': []json2.Any{}
			'restart': []json2.Any{}
			'base':    []json2.Any{}
		})
		'policy':     json2.Any({
			'change': json2.Any({
				'kind': json2.Any('same')
			})
		})
	})
}

fn (host SourceHost) panel_operation(op string, request string, issued i64) !string {
	mut s := host.host
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.authorized() || s.control.desk.grant != issued { return error(owner_forbidden) }
	if op == 'recordBases' { return '{}' }
	s.refresh()!
	if op == 'snapshot' { return s.catalog_snapshot()! }
	if op != 'switch' { return error(owner_unavailable) }
	args := source_body(request)!
	names := source_names(source_value(args, 'plugins'))!
	revision := source_value(args, 'revision')
	if !source_uint(revision) || revision.i64() > 2147483647 || source_value(args, 'on') !is bool {
		return error(owner_invalid)
	}
	on := source_flag(args, 'on')
	leave := source_text(args, 'others') == 'leave'
	now := panel_view(s.catalog_snapshot()!)!
	extra, problems := now.proposal_for(names, on, leave)
	if !contracts.panel_switch(s.authorized(), revision.int(), s.state.revision, names.len, problems.len, extra.len, leave) {
		return error(publication_changed)
	}
	result := s.change_switches(json2.Any({
		'plugins': source_value(args, 'plugins')
		'on':      json2.Any(on)
	}), false)!
	if source_kind(result) != 'delivered' { return error(owner_unavailable) }
	return model.encode({
		'kind':     json2.Any('owed')
		'switched': source_value(result, 'switched')
		'record':   json2.Any(json2.null)
		'why':      'Saved in the product catalog. Runtime confirmation is pending.'
	})
}
