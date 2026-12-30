module engine

import hashish.internal.dashboard
import hashish.internal.durable
import hashish.internal.model { field, sorted_keys, str_field, strings_any }
import json2

// Snapshot only the direct map permissions and room summaries needed by
// the dashboard. Discovery uses the same grants and store as map.view.
fn (h Harness) dashboard_action(host Host, op Operation, skills map[string]string) !json2.Any {
	mut card := {
		'id':          json2.Any(h.broker.product_id)
		'permissions': strings_any(sorted_keys(skills.keys()))
	}
	if !host.settings.snapshot().grouped_panes('map.view' in skills) {
		card['tabsDisabled'] = true
	}
	if 'vroom.read' in skills {
		card['vrooms'] = durable.list(h.root, h.broker.product_id)!
	}
	if op.action == 'map.dashboard.card' { return card }
	mut cards := [json2.Any(card)]
	cards << field(op.request, 'others').as_array()
	args := field(op.request, 'args').as_map()
	if str_field(args, 'view') == 'panes' {
		for item in cards {
			if 'tabsDisabled' in item.as_map() { return error('Grouped panes unavailable') }
		}
		if op.action == 'map.dashboard.save' {
			return dashboard.save_panes(h.root, host.user, cards, args)!
		}
		if op.action == 'map.dashboard.read' && args.len == 1 {
			return dashboard.read_panes(h.root, host.user, cards)!
		}
		return error('Invalid pane request')
	}
	if op.action == 'map.dashboard.save' {
		return dashboard.save(h.root, host.user, cards, args)!
	}
	if op.action != 'map.dashboard.read' || args.len != 0 {
		return error('Invalid dashboard request')
	}
	return dashboard.read(h.root, host.user, cards)!
}

// Only the launcher chooses products and principals. Each source rechecks
// the pinned user and policy, then the primary owns the private transaction.
fn (session MapSession) dashboard_request(tool string, args json2.Any) !json2.Any {
	first := session.sources[0]
	mut others := []json2.Any{}
	for source in session.sources[1..] {
		if source.host.user != first.host.user { return error('Dashboard user changed') }
		others << source.host.call(source.root, Operation{
			action:  'map.dashboard.card'
			request: {
				'product': json2.Any(source.product)
			}
		})!
	}
	return first.host.call(first.root, Operation{
		action:  'map.' + tool
		request: {
			'product': json2.Any(first.product)
			'others':  others
			'args':    args
		}
	})!
}

fn (session MapSession) handle_dashboard(tool string, args json2.Any) !json2.Any {
	return session.dashboard_request(tool, args) or {
		if err.msg().starts_with(dashboard.conflict + ' (trace ') {
			return error(dashboard.conflict)
		}
		return error('Dashboard request declined. Refresh and check access and tiles.')
	}
}
