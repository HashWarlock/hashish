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

fn test_map_worker_state_follows_one_hold_across_disconnection_and_failure() ! {
	mut r := chord.worker_route(5000)
	r.request('hold', 0)!
	for i in 1 .. 3 {
		id := u64(i)
		r.begin(true, false, i)!
		r.report(id, .started, false, i)!
		r.report(id, .ready, true, i)!
		live := map_worker_state(view_room, r.view()).as_map()
		assert live.len == 6 && live['status']!.str() == 'running'
		assert live['generation']!.int() == i && live['holds']!.int() == 1
		r.link_ended(id, false, false, i)!
		assert supervisor_state(view_room, r.view()).as_map()['status']!.str() == 'running'
		down := map_worker_state(view_room, r.view()).as_map()
		assert down.len == 6 && down['status']!.str() == 'reconnecting'
		assert !down['idle']!.bool() && down['generation']!.int() == i
		r.reaped(id, 0, i)!
	}
	assert map_worker_state(view_room, r.view()).as_map()['status']!.str() == 'failed'
	r.request('stop', 3)!
	assert map_worker_state(view_room, r.view()).as_map()['status']!.str() == 'stopped'
	assert r.recover_rollout(4, false)!
	assert map_worker_state(view_room, r.view()).as_map()['status']!.str() == 'stopped'
	assert !r.wants_worker()
	r.request('retry', 5)!
	assert r.wants_worker()
}

fn test_worker_rollout_rechecks_failed_holds_and_honors_suspension() ! {
	for stopped in [false, true] {
		mut router := view_router([MapSource{ product: 'no_session' }])
		mut controller := router.products[0]
		mut room := held_view_room(view_room, 1)!
		controller.rooms << room
		room.route.begin(true, false, 0)!
		assert room.route.reaped(1, 1, 0)! == .failed
		if stopped { room.route.request('stop', 0)! }
		router.poll(false)!
		assert room.route.view().status == .failed
		router.poll(true)!
		// An active hold was denied fresh admission. A suspended hold
		// never reached launch. Neither can attach to an old generation.
		assert room.route.view().status == .empty
		assert room.route.view().binding == .suspended
		assert room.route.view().generation == 1
		assert !room.route.wants_worker() && room.process == none
		router.poll(true)!
		assert room.route.view().generation == 1
		assert !room.route.wants_worker()
	}
}

fn test_rollout_requires_a_current_clean_apply_and_rejects_browser_injection() {
	for ticket in [false,true] {
		for compared in [false,true] {
			for policy in [-1,0,1,2,3] {
				for rejected in [-1,0,1] {
					for changed in [false,true] {
						assert contracts.runner_apply(ticket, compared, rejected, policy, changed) ==
							(ticket && compared && policy == 0 && rejected == 0 && !changed)
					}
				}
			}
		}
	}
	assert !contracts.worker_view_route('apply', 3, 3, true, true, true)
}
