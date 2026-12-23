module engine

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field }
import json2

const view_a = '2ac32198-cc1e-491e-8fb7-e34ac8cf57ce'
const view_b = 'b994d747-f44a-48da-8779-7ff3d655817a'
const view_room = 'bbdf252b-5f63-4261-91bd-54adfd2b6282'

fn test_view_protocol_rejects_overrides_and_worker_controls() ! {
	for action in ['attach', 'renew', 'retry', 'release'] {
		mut args := { 'id': json2.Any(view_room), 'view': view_a, 'action': action }
		mut request := { 'tool': json2.Any('vroom.worker'), 'args': args, 'product': 'orders' }
		assert view_request(request)! == ViewRequest{'orders', view_room, view_a, action}
		args['actor'] = 'other'
		request['args'] = args
		if _ := view_request(request) { assert false }
		args.delete('actor')
		for invalid in ['', '../', view_a.to_upper()] {
			args['view'] = invalid
			request['args'] = args
			if _ := view_request(request) { assert false }
		}
		request['args'] = 1
		if _ := view_request(request) { assert false }
		assert contracts.worker_view_action(action, true, false, 1) == 0
	}
	for invalid in ['stop', 'shutdown', 'hold', 'reload', 'status', ''] {
		assert !contracts.worker_view_route(invalid, 3, 3, true, true, true)
	}
	assert !contracts.worker_view_route('attach', 4, 3, true, true, true)
	assert !contracts.worker_view_route('attach', 3, 3, false, true, true)
	assert contracts.worker_view_action('attach', false, false, 255) == 1
	assert contracts.worker_view_action('attach', false, false, 256) == 0
	assert contracts.worker_view_action('attach', true, true, 256) == 2
	assert contracts.worker_view_action('renew', true, true, 256) == 2
	assert contracts.worker_view_action('retry', true, true, 256) == 4
	assert contracts.worker_view_action('release', false, false, 256) == 3
	assert contracts.worker_view_action('renew', false, false, 0) == 5
	assert contracts.worker_view_action('retry', false, false, 0) == 5
}

// The signed-in integration tests exercise launch and broker checks. These
// fixtures model holds on addresses without creating native processes.
fn held_view_room(id string, count int) !&SupervisedRoom {
	mut room := &SupervisedRoom{ id: id, embedded: true, route: chord.worker_route(5000) }
	for _ in 0 .. count { room.route.request('hold', 0)! }
	return room
}

fn test_view_expiry_releases_an_entire_batch_without_another_request() ! {
	mut router := view_router([MapSource{ product: 'orders' }])
	room := held_view_room(view_room, 256)!
	router.products[0].rooms << room
	for i in 0 .. 255 {
		router.views[i.str()] = RoomView{0, view_room, 0}
	}
	router.views[view_a] = RoomView{0, view_room, 500}
	router.expire(34999)!
	assert room.route.view().holds == 256
	router.expire(35000)!
	assert room.route.view().holds == 1
	assert router.views.len == 1 && view_a in router.views
	router.release('7')!
	router.expire(35499)!
	assert room.route.view().holds == 1
	router.expire(35500)!
	assert !room.route.reserved() && router.views.len == 0
	assert contracts.worker_view_expired(10, 9)
	assert contracts.worker_view_expired(-1, 0)
	assert !contracts.worker_view_expired(max_i64 - 34999, max_i64)
}

fn test_views_are_scoped_to_portfolio_source_and_room_even_on_release() ! {
	mut router := view_router([MapSource{ product: 'orders' }, MapSource{ product: 'returns' }])
	first := held_view_room(view_room, 1)!
	second := held_view_room(view_room, 1)!
	router.products[0].rooms << first
	router.products[1].rooms << second
	router.views[view_a] = RoomView{0, view_room, 0}
	router.views[view_b] = RoomView{1, view_room, 0}
	for action in ['release', 'renew', 'retry', 'attach'] {
		for request in [ViewRequest{'returns', view_room, view_a, action},
			ViewRequest{'orders', view_b, view_a, action}, ViewRequest{'unknown', view_room, view_b, action}] {
			if _ := router.apply(request) { assert false }
		}
	}
	assert first.route.view().holds == 1 && second.route.view().holds == 1
	release := ViewRequest{'orders', view_room, view_a, 'release'}
	assert field(router.apply(release)!.as_map(), 'released').bool()
	assert field(router.apply(release)!.as_map(), 'released').bool()
	for action in ['renew','retry'] {
		assert field(router.apply(ViewRequest{ ...release, action: action })!.as_map(), 'expired').bool()
	}
	assert first.route.view().holds == 0 && second.route.view().holds == 1
	assert router.views.len == 1 && view_b in router.views
}

fn test_view_capacity_is_shared_across_products_and_checks_the_exact_address() ! {
	mut router := view_router([MapSource{ product: 'orders' }, MapSource{ product: 'returns' }])
	for i in 0 .. 8 { router.products[i % 2].rooms << held_view_room('address-' + i.str(), 1)! }
	assert router.capacity(0, 'address-0')
	assert !router.capacity(1, 'address-0')
	assert !router.capacity(0, 'new')
	for i in 8 .. 64 { router.products[i % 2].rooms << held_view_room('address-' + i.str(), 0)! }
	router.products[0].rooms[0].route.request('release', 1)!
	assert router.capacity(0, 'address-0')
	assert !router.capacity(0, 'new')
}

fn test_embedded_supervisor_channel_can_shutdown_and_forget_closed_views() ! {
	inbox := chan ViewMessage{}
	owner := spawn serve_views([MapSource{ product: 'orders' }], inbox)
	defer {
		inbox <- ViewMessage{}
		owner.wait()
	}
	app := WorkerMap{ session: MapSession{}, inbox: inbox }
	for action in ['renew', 'release'] {
		result := app.handle({
			'tool': json2.Any('vroom.worker')
			'product': 'orders'
			'args': { 'action': json2.Any(action), 'id': view_room, 'view': view_a }
		})!
		key := if action == 'renew' { 'expired' } else { 'released' }
		assert field(result.as_map(), key).bool()
	}
}
