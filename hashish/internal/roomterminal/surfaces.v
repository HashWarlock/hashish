module roomterminal

// One trusted UI event loop owns the host, its clients and all callbacks.
// Callbacks may detach or close synchronously. Other nested calls are refused.
// See Chord surfaces/{page-state,reloads}.ts and docs/vroom/PI-LICENSE.
import hashish.internal.contracts
import hashish.internal.model { valid_principal }
import hashish.internal.roomfs
import json2

const surface_denied = 'Vroom surface unavailable'

struct MountedView {
	settings SurfaceSettings
	data     map[string]json2.Any
	draw     fn (SurfaceFrame) ! @[required]
	frame    SurfaceFrame
}

struct SurfaceState {
	principal string
	product   string
	room      string
mut:
	authorize fn (string, string, string, string, string) bool @[required]
	assets    SurfaceAssets
	views     map[i64]MountedView
	listeners map[i64]fn (i64, bool)
	serial    i64
	revision  i64
	busy      bool
	applying  bool
	closed    bool
}

@[noinit]
pub struct Surfaces {
	state &SurfaceState
}

@[noinit]
pub struct SurfaceClient {
	host Surfaces
	id   i64
}

@[noinit]
pub struct SurfaceRef {
	client   SurfaceClient
	revision i64
}

@[noinit]
pub struct SurfaceSubscription {
	host Surfaces
	id   i64
}

// Empty plugin and build ask for current room read access. Every other
// request is for this principal's exact approved plugin and build digest.
pub fn new_surfaces(principal string, product string, room string, authorize fn (string, string, string, string, string) bool) !Surfaces {
	if !valid_principal(principal) || !roomfs.valid_product(product) || !roomfs.valid_room(room)
		|| !authorize(principal, product, room, '', '') {
		return error(surface_denied)
	}
	return Surfaces{&SurfaceState{ principal: principal, product: product, room: room, authorize: authorize }}
}

fn (mut s SurfaceState) retire() {
	s.closed = true
	s.assets = SurfaceAssets{}
	s.views = map[i64]MountedView{}
	s.listeners = map[i64]fn (i64, bool){}
	s.authorize = fn (_ string, _ string, _ string, _ string, _ string) bool { return false }
}

pub fn (host Surfaces) close() {
	mut s := host.state
	s.retire()
}

fn (mut s SurfaceState) enter() ! {
	if s.busy || s.closed { return error(surface_denied) }
	s.busy = true
}

fn (mut s SurfaceState) leave() {
	s.busy = false
}

fn (s &SurfaceState) registered(bindings map[string]string) bool {
	for plugin, build in bindings {
		if s.closed || !s.authorize(s.principal, s.product, s.room, plugin, build) { return false }
	}
	return !s.closed
}

// Losing the current grant closes the session, including held references.
// A rejected proposed pack alone does not disturb the installed set.
fn (mut s SurfaceState) permitted() bool {
	packs := s.registered(s.assets.bindings)
	viewer := !s.closed && s.authorize(s.principal, s.product, s.room, '', '')
	if !packs || !viewer { s.retire() }
	return contracts.surface_access(viewer, packs, s.closed, s.applying)
}

fn (mut s SurfaceState) ticket() !i64 {
	if s.serial >= 9007199254740991 || s.views.len + s.listeners.len >= 256 || !s.permitted() {
		return error(surface_denied)
	}
	s.serial++
	return s.serial
}

pub fn (host Surfaces) on_reload(callback fn (i64, bool)) !SurfaceSubscription {
	mut s := host.state
	s.enter()!
	defer { s.leave() }
	id := s.ticket()!
	s.listeners[id] = callback
	return SurfaceSubscription{host, id}
}

pub fn (sub SurfaceSubscription) stop() {
	mut s := sub.host.state
	s.listeners.delete(sub.id)
}

fn (mut s SurfaceState) edge(revision i64, applying bool) {
	s.revision = revision
	s.applying = applying
	for id in s.listeners.keys() {
		// Lifecycle signals carry only revision and phase. During an apply
		// there is no readable or deliverable frame.
		s.permitted()
		if s.closed { return }
		if notify := s.listeners[id] { notify(revision, applying) }
	}
}

fn (mut s SurfaceState) install(packs []SurfacePack, end i64) ! {
	s.edge(end - 1, true)
	defer { s.edge(end, false) }
	if s.closed { return error(surface_denied) }
	candidate := surface_assets(packs)!
	if !s.registered(candidate.bindings) { return error(surface_denied) }
	s.permitted()
	if s.closed { return error(surface_denied) }
	s.assets = candidate
}

// Replace the full contribution list. Both a successful apply and a failed
// one retire prior references. An individual display failure removes only
// its view. The other views still receive the committed change.
pub fn (host Surfaces) reload(packs []SurfacePack) ! {
	mut s := host.state
	s.enter()!
	defer { s.leave() }
	end := contracts.surface_reload(s.revision, s.applying, s.closed)
	if end < 0 || !s.permitted() { return error(surface_denied) }
	s.install(packs, end)!
	if !s.permitted() { return error(surface_denied) }
	for id in s.views.keys() {
		view := s.views[id] or { continue }
		s.deliver(id, view, false) or {
			s.views.delete(id)
			if s.closed { return error(surface_denied) }
		}
	}
}

fn (mut s SurfaceState) deliver(id i64, view MountedView, initial bool) ! {
	before := s.permitted()
	if !before || id !in s.views { return error(surface_denied) }
	frame := s.assets.render(view.settings, view.data)!
	after := s.permitted()
	attached := id in s.views
	send := contracts.surface_delivery(before, after, attached, initial, frame != view.frame)
	if !after || !attached { return error(surface_denied) }
	s.views[id] = MountedView{ ...view, frame: frame }
	if send {
		view.draw(frame.detached()) or {
			s.views.delete(id)
			return error('Surface display failed')
		}
		if !s.permitted() || id !in s.views { return error(surface_denied) }
	}
}

pub fn (host Surfaces) mount(settings SurfaceSettings, data map[string]json2.Any, draw fn (SurfaceFrame) !) !SurfaceClient {
	mut s := host.state
	s.enter()!
	defer { s.leave() }
	view := MountedView{ settings: settings.checked()!, data: surface_data(data)!, draw: draw }
	id := s.ticket()!
	s.views[id] = view
	s.deliver(id, view, true) or {
		s.views.delete(id)
		return err
	}
	return SurfaceClient{host, id}
}

pub fn (client SurfaceClient) set(data map[string]json2.Any) ! {
	mut s := client.host.state
	s.enter()!
	defer { s.leave() }
	view := s.views[client.id] or { return error(surface_denied) }
	s.deliver(client.id, MountedView{ ...view, data: surface_data(data)! }, false)!
}

pub fn (client SurfaceClient) choose(settings SurfaceSettings) ! {
	mut s := client.host.state
	s.enter()!
	defer { s.leave() }
	view := s.views[client.id] or { return error(surface_denied) }
	s.deliver(client.id, MountedView{ ...view, settings: settings.checked()! }, false)!
}

pub fn (client SurfaceClient) unmount() {
	mut s := client.host.state
	s.views.delete(client.id)
}

// References hold neither rendered content nor plugin handlers. A read
// looks up the current page in the same generation on the same host.
pub fn (client SurfaceClient) hold() !SurfaceRef {
	mut s := client.host.state
	s.enter()!
	defer { s.leave() }
	if !s.permitted() || client.id !in s.views { return error(surface_denied) }
	return SurfaceRef{client, s.revision}
}

pub fn (held SurfaceRef) read() !SurfaceFrame {
	mut s := held.client.host.state
	s.enter()!
	defer { s.leave() }
	allowed := s.permitted()
	id := held.client.id
	if !contracts.surface_read(id in s.views, allowed, s.revision, held.revision) {
		return error(surface_denied)
	}
	return s.views[id].frame.detached()
}
