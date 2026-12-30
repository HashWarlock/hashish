module main

import hashish
import json2

// One reviewed server facet owns the native plugin group for both rooms.
// The broker and process host still enforce each room's installation grant.
fn release_inventory(spec hashish.VroomPluginSpec) string {
	manifest := '{"name":"ext.release","title":"Release","version":"1.0.0","description":"Billing deployment"}'
	return json2.encode(json2.Any({
		'plugins':  json2.Any([json2.Any({
			'plugin':   json2.Any('release')
			'root':     'approved'
			'manifest': manifest
			'base':     false
			'single':   false
			'approved': true
			'facets':   json2.Any({
				'server': json2.Any(spec.digest)
			})
		})])
		'problems': []json2.Any{}
	}))
}

fn panel_deployment(root string, host hashish.VroomPluginHost, one hashish.VroomPluginSpec, two hashish.VroomPluginSpec) ! {
	mount := fn [host, one, two] (request string) !string {
		data := json2.decode[map[string]json2.Any](request)!
		require(data['term']!.int() == 1 && data['grant']!.int() == 1 && data['kind']!.str() == 'server', 'host binding')!
		loads := data['load']!.as_array()
		require(loads.len == 1 && data['remove']!.as_array().len == 0, 'change count')!
		entry := loads[0].as_map()
		digest := entry['digest']!.str()
		require(entry['name']!.str() == one.name && entry['plugin']!.str() == 'release' && digest in [
			one.digest,
			two.digest,
		], 'artifact binding')!
		spec := if digest == one.digest { one } else { two }
		host.apply(host.revision(), spec) or {
			return '{"failed":[{"plugin":"release","lines":["Approved binary not installed"]}]}'
		}
		return '{"failed":[]}'
	}
	base := hashish.open_vroom_plugin_deployment(root, billing, actor, fn () i64 { return 1 }, mount, release_inventory(one))!
	defer { base.close() }
	panel := base.owner_panel()!
	defer { panel.close() }
	view := panel.hold('person', actor)!
	view.watch('plugins', true)!
	view.poll()!
	snapshot(host, 1, 'v1', 1)!
	base.inspect(release_inventory(two))!
	require(view.call('apply', '{}')! == '{"seq":1}', 'first rollout')!
	failed := view.poll()!
	require(failed.contains('Approved binary not installed') && failed.contains('"changedSince":true'), 'missing failure')!
	snapshot(host, 1, 'v1', 2)!
	require(view.call('apply', '{}')! == '{"seq":2}', 'retry')!
	repaired := view.poll()!
	require(repaired.contains('"kind":"loaded"') && !repaired.contains('Approved binary not installed'), 'missing repair')!
	snapshot(host, 2, 'v2', 1)!
	require(view.call('apply', '{}')! == '{"seq":3}', 'empty rollout')!
	snapshot(host, 2, 'v2', 2)!
	// Opening the same product with a new server invalidates old views.
	reopened := hashish.open_vroom_plugin_deployment(root, billing, actor, fn () i64 { return 1 },
		fn [host, two] (_ string) !string {
			require(host.apply(host.revision(), two)! == 2, 'restart identity')!
			return '{"failed":[]}'
		}, release_inventory(two))!
	defer { reopened.close() }
	if _ := view.poll() { return error('Expired view published a second time') }
	require(reopened.snapshot()!.contains('"seq":3'), 'missing deployment record')!
}
