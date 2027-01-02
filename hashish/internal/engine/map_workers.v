module engine

import hashish.internal.canvas
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.roomfs
import hashish.internal.roomplugins
import hashish.internal.roomservice
import json2
import time

const view_denied = 'Room worker unavailable. Refresh the room and check access.'

// Only the loopback browser session can speak this protocol. The session
// supplies all roots, policies and principals. A view ID is a correlation
// key for one tab, never a credential or the source of a product grant.
struct ViewRequest {
	product string
	id      string
	view    string
	action  string
}

fn view_request(request map[string]json2.Any) !ViewRequest {
	product := str_field(request, 'product')
	args := field(request, 'args').as_map()
	id := str_field(args, 'id')
	view := str_field(args, 'view')
	action := str_field(args, 'action')
	if str_field(request, 'tool') != 'vroom.worker'
		|| !contracts.worker_view_route(action, request.len, args.len, product != '',
			roomfs.valid_room(id), roomfs.valid_room(view)) {
		return error(view_denied)
	}
	return ViewRequest{product, id, view, action}
}

struct RoomView {
	product int
	room    string
	renewed i64
}

// One serial owner for the whole portfolio. This protects the process handles
// and the relationship between per-tab views and per-address reference counts.
struct ViewRouter {
	clock time.StopWatch
mut:
	products []&RoomSupervisor
	views    map[string]RoomView
}

fn view_router(sources []MapSource) ViewRouter {
	timer := time.new_stopwatch()
	mut products := []&RoomSupervisor{}
	for source in sources {
		products << &RoomSupervisor{
			source: source
			clock: timer
			idle_ms: 5000
			embedded: true
			automatic: true
		}
	}
	return ViewRouter{ clock: timer, products: products }
}

fn (router &ViewRouter) now() i64 {
	return router.clock.elapsed().milliseconds()
}

fn (router &ViewRouter) capacity(product int, id string) bool {
	mut active := 0
	mut known := 0
	mut existing := false
	mut reserved := false
	for i, controller in router.products {
		for room in controller.rooms {
			known++
			if room.route.reserved() { active++ }
			if product == i && room.id == id {
				existing = true
				reserved = room.route.reserved()
			}
		}
	}
	return contracts.worker_capacity(active, known, existing, reserved)
}

fn (mut router ViewRouter) release(view string) ! {
	item := router.views[view] or { return }
	mut controller := router.products[item.product]
	controller.transition(SupervisorRequest{'release', item.room})!
	router.views.delete(view)
}

fn (mut router ViewRouter) expire(now i64) ! {
	// Removing many entries can compact a V map midway through iteration.
	mut expired := []string{}
	for view, item in router.views {
		if contracts.worker_view_expired(item.renewed, now) { expired << view }
	}
	for view in expired { router.release(view)! }
}

fn (mut router ViewRouter) apply(request ViewRequest) !json2.Any {
	router.expire(router.now())!
	mut product := -1
	for i, controller in router.products {
		if controller.source.product == request.product { product = i }
	}
	if product < 0 { return error(view_denied) }
	known := request.view in router.views
	current := router.views[request.view]
	matches := current.product == product && current.room == request.id
	step := contracts.worker_view_action(request.action, known, matches, router.views.len)
	match step {
		1 {
			if !router.capacity(product, request.id) { return error(view_denied) }
		}
		2, 4 {}
		3 {
			router.release(request.view)!
			return { 'released': json2.Any(true) }
		}
		5 { return { 'expired': json2.Any(true) } }
		else { return error(view_denied) }
	}
	mut controller := router.products[product]
	kind := if step == 1 { 'hold' } else if step == 4 { 'retry' } else { 'status' }
	state := controller.transition(SupervisorRequest{kind, request.id}) or {
		// Failed reauthorization drops the caller's reference immediately.
		// Siblings have their own grants checked on their next heartbeat.
		if known { router.release(request.view)! }
		return error(view_denied)
	}
	router.views[request.view] = RoomView{product, request.id, router.now()}
	return map_worker_state(request.id, state)
}

// The pipe reports the native process state. A signed-in map view reports
// whether its hold is usable during the same supervisor turn. Keep the
// existing six fields and never send the PID or the reason for denial.
fn map_worker_state(id string, view chord.WorkerView) json2.Any {
	mut reply := supervisor_state(id, view).as_map()
	if view.binding == .suspended && view.status != .stopping {
		reply['status'] = 'stopped'
	} else if view.status == .running && view.binding != .live {
		reply['status'] = 'reconnecting'
		reply['idle'] = false
	}
	return reply
}

fn (mut router ViewRouter) poll(applied bool) ! {
	router.expire(router.now())!
	for mut controller in router.products {
		controller.poll_workers(applied)!
	}
}

fn (mut router ViewRouter) shutdown() {
	for mut controller in router.products {
		controller.stop_all() or {}
	}
	for mut controller in router.products {
		for controller.poll() or { false } {
			time.sleep(10 * time.millisecond)
		}
		for mut room in controller.rooms { room.dispose() }
	}
}

// Only the service listener can construct this in-process message. There
// is no corresponding browser action, route, payload or local file path.
struct ViewRollout {
	ticket roomservice.Ticket
	result roomservice.Applied
	ack    chan bool
}

struct ViewMessage {
	rollout ?ViewRollout
	request ViewRequest
	reply   chan json2.Any
}

// The HTTP server serializes browser mutations. A separate event loop keeps
// draining child pipes and expires abandoned views even with no HTTP traffic.
fn serve_views(sources []MapSource, inbox chan ViewMessage) {
	mut router := view_router(sources)
	defer { router.shutdown() }
	for {
		mut applied := false
		select {
			message := <-inbox {
				if update := message.rollout {
					a := update.result
					applied = contracts.runner_apply(update.ticket.current(), a.compared, a.rejected,
						a.policy, a.base)
					update.ack <- applied
				} else {
					if message.request.action == '' { return }
					result := router.apply(message.request) or { json2.Any(json2.null) }
					message.reply <- result
				}
			}
			50 * time.millisecond {}
		}
		router.poll(applied) or {
			// A broken local controller cannot retain stale references.
			router.shutdown()
			router = view_router(sources)
		}
	}
}

struct WorkerMap {
	session MapSession
	inbox   chan ViewMessage
}

fn (app WorkerMap) handle(request map[string]json2.Any) !json2.Any {
	tool := str_field(request, 'tool')
	if tool == 'vroom.worker' {
		view := view_request(request)!
		response := chan json2.Any{cap: 1}
		app.inbox <- ViewMessage{request: view, reply: response}
		result := <-response
		if result !is map[string]json2.Any { return error(view_denied) }
		return result
	}
	result := app.session.handle(request)!
	if tool != 'map.view' { return result }
	mut snapshot := result.as_map().clone()
	snapshot['roomWorkers'] = true
	return snapshot
}

fn serve_worker_map(session MapSession, control ?canvas.Lifecycle, inbox chan ViewMessage, pages []roomplugins.ProductPage) ! {
	owner := spawn serve_views(session.sources, inbox)
	defer {
		inbox <- ViewMessage{}
		owner.wait()
	}
	serve_product_pages(session, WorkerMap{session, inbox}, pages, control)!
}
