module hashish

import json2
import time

fn test_public_product_page_host() ! {
	r := open_vroom_registry('sha256:' + 'e'.repeat(64), 'fulfillment',
		'00000000-0000-0000-0000-000000000002', .page_apps, fn (_ VroomRegistryCheck) VroomRegistryGrant {
			return VroomRegistryGrant{true, true, true, 1, time.now().unix_milli() + 60000}
		})!
	defer { r.close() or {} }
	handle := r.register(VroomRegistryOwner{ plugin: 'delivery' }, [
		VroomRegistryItem{ key: 'delivery.orders', reference: 'orders' },
	])!
	host := r.page_host(fn (t VroomPageTarget) VroomPageRead {
		if t.workspace != 'fulfillment' { return VroomPageRead{} }
		return VroomPageRead{
			state:   'ready'
			version: 22
			rows:    [VroomPageRow{ workspace: 'fulfillment', app: 'delivery.orders' }]
			views:   VroomPageViews{ own: [VroomPageView{ id: 'delivery.overview', nests: true }] }
		}
	})!
	first := host.page('/at/w/fulfillment', '', false)!
	address := host.correction(first, '/at/w/fulfillment?modal=delivery.add')!
	assert address == '/w/fulfillment?app=delivery.orders&modal=delivery.add'
	link := vroom_page_link(address)
	assert link.page == link.route.address()!
	frame := host.page(address, '', false)!
	assert frame.scope == 'app delivery.orders' && !frame.display.focused
	assert host.step(frame, ['orders', 'new'], true)! == '/w/fulfillment/-/orders/new?app=delivery.orders'
	value := host.render(VroomPageFrame(frame), fn (view VroomPageFrame, e VroomRegistryEntry) !json2.Any {
		return json2.Any(e.item.reference + ' ' + view.target.workspace)
	})!
	assert value.str() == 'orders fulfillment'
	handle.remove()!
	if _ := host.step(frame, [], false) {
		assert false
	}
	fallback := host.page(address, '', false)!
	assert fallback.display.replacement == '/w/fulfillment?view=delivery.overview'
	target := VroomPageTarget{ kind: 'workspace', workspace: 'fulfillment' }
	tab := host.tab(target, '', ['summary'])!
	assert tab.display.id == 'delivery.overview' && tab.embedded
	assert tab.display.piece == ['summary']
	host.close()!
	if _ := host.page(address, '', false) {
		assert false
	}
	println('PASS public V page host, app dispatch, modal, withdrawal, view fallback, tab and closure')
}
