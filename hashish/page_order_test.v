module hashish

import json2
import time

fn test_registered_product_app_and_fallback() ! {
	registry := open_vroom_registry('sha256:' + 'd'.repeat(64), 'dispatch',
		'00000000-0000-0000-0000-000000000001', .page_apps, fn (_ VroomRegistryCheck) VroomRegistryGrant {
			return VroomRegistryGrant{true, true, true, 1, time.now().unix_milli() + 60000}
		})!
	defer { registry.close() or {} }
	owner := VroomRegistryOwner{ plugin: 'release' }
	handle := registry.register(owner, [VroomRegistryItem{
		key: 'release.board'
		reference: 'board'
		app: VroomAppOptions{ settings: true, piece: ['preferences'] }
	}])!
	snapshot := registry.page_apps()!
	face := snapshot.apps.home('', '', false)!
	assert face.id == 'release.board'
	path := [VroomPageRow{ workspace: 'dispatch', app: face.id }]
	address := snapshot.apps.arrive('workspace', VroomPageFace{ kind: 'settings' }, face.id,
		path, ['stale'])!
	assert address.piece == ['preferences']
	assert snapshot.apps.pick(address.face, path)!.root == 'dispatch'
	entry := VroomRegistryEntry(snapshot.entries[0])
	value := registry.draw_app(entry, fn (current VroomRegistryEntry) !json2.Any {
		return json2.Any(current.item.reference)
	})!
	assert value.str() == 'board'
	handle.remove()!
	assert registry.page_apps()!.apps.tiles('')!.len == 0
	views := VroomPageViews{
		target: 'workspace'
		own: [VroomPageView{ id: 'overview', nests: true }]
	}
	selection := views.select_view()!
	assert selection.face.fallback('workspace', true).id == 'overview'
	println('PASS public V product app, Settings, draw, withdrawal and explicit overview')
}
