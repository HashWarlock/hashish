module testing

// A local, trusted test fixture for one registered Things kind. The server
// owns sign-ins and its worker instances. No network route exposes setup.
import context
import hashish.internal.model
import json2
import sync

pub struct KindPlugin {
pub:
	plugin Plugin
	kind MakeKind
	bind fn (KindAccess) !KindBinding @[required]
	part ?fn (Host, KindWorkspace, []KindReference) ![]Tool
}

pub struct KindAccess {
	lock_attempt string
	withholds []string
	revision int
pub:
	actor Actor
	workspace string
	thing string
	kind string
	role string
	depth int
}

pub struct KindBinding {
pub:
	// An enforced lock requires every callable method to name its tick.
	// Leave unmapped methods inaccessible when ticks are withheld.
	method_ticks map[int]string
	object ObjectBinding
	granted []string
}

@[heap]
struct KindState {
	gate &sync.Mutex = sync.new_mutex()
	plugin KindPlugin
	ctx context.Context @[required]
mut:
	epoch i64 = 1
	serial i64
	closed bool
	reloading bool
	leases map[i64]Cleanup
	workers map[string]Host
	building map[string]chan bool
}

@[noinit]
pub struct KindServer {
	state &KindState
	writes StoreWrites
pub:
	host Host
	things TestThings
	pi string
}

pub fn kind_server(spec KindPlugin, ctx context.Context, beside []Plugin) !KindServer {
	return kind_server_on(spec, ctx, beside, true)!
}

pub fn kind_server_on(spec KindPlugin, ctx context.Context, beside []Plugin, recording bool) !KindServer {
	if thing_cancelled(ctx) || !spec.kind.name.starts_with(spec.plugin.name + '.') {
		return error(unavailable)
	}
	mut plugins := [people_plugin(PeopleConfig{user:'owner', places:true})!]
	plugins << beside
	plugins << spec.plugin
	host := test_server(Options{plugins:plugins, recording:recording})!
	mut ready := false
	defer { if !ready { host.close() or {} } }
	things := host.things_store(ctx)!
	things.bind_make_kind(spec.kind, ctx)!
	state := &KindState{plugin:spec, ctx:ctx}
	cases := new_case_waits(spec.kind.name)
	server := KindServer{state, StoreWrites{ctx, cases, things, things.pi}, host, things, things.pi}
	host.on_close(fn [server, cases] () ! {
		cases.end(false)
		server.reset(true)!
	})!
	ready = true
	return server
}

fn (server KindServer) reset(stopping bool) ! {
	mut s := server.state
	s.gate.lock()
	if s.closed {
		s.gate.unlock()
		return error(unavailable)
	}
	s.epoch++
	s.closed = stopping
	leases := s.leases.values()
	s.leases.clear()
	mut workers := []Host{}
	if stopping {
		workers = s.workers.values()
		s.workers.clear()
	}
	s.gate.unlock()
	// Cleanup may itself use the fixture. Never call plugins while locked.
	mut failed := false
	for end in leases { end() or { failed = true } }
	for worker in workers { worker.close() or { failed = true } }
	if failed { return error(failed_stop) }
}

fn (s KindServer) generation() !i64 {
	if thing_cancelled(s.state.ctx) || !s.host.instance.allows_hooks(s.state.plugin.plugin.name) {
		return error(unavailable)
	}
	s.state.gate.lock()
	defer { s.state.gate.unlock() }
	if s.state.closed || s.state.reloading { return error(unavailable) }
	return s.state.epoch
}

pub fn (s KindServer) close() ! {
	s.host.close()!
}

// Rebind new references against the original store. References from the
// previous generation never gain access to a replacement implementation.
pub fn (s KindServer) reload() ! {
	s.generation()!
	mut st := s.state
	st.gate.lock()
	if st.closed || st.reloading {
		st.gate.unlock()
		return error(unavailable)
	}
	st.reloading = true
	st.gate.unlock()
	defer {
		st.gate.lock()
		st.reloading = false
		st.gate.unlock()
	}
	plugin := st.plugin.plugin
	if load := plugin.server {
		previous := s.host.server_revision(plugin.name)!
		s.host.apply_server(plugin.name,previous,load) or {
			// Publication may have succeeded before retirement failed.
			if s.host.server_revision(plugin.name)! != previous { s.reset(false)! }
			return err
		}
	}
	s.reset(false)!
	s.things.bind_make_kind(s.state.plugin.kind, s.state.ctx)!
}

pub fn (s KindServer) count(name string) !int {
	return s.host.count(name)!
}

pub fn (s KindServer) person(name string, workspace string) !PagePerson {
	s.generation()!
	where := if workspace == '' { s.pi } else { workspace }
	return s.things.person(name, [where], 'editor', s.state.ctx)!
}

pub fn (s KindServer) workspace(session string) !string {
	s.generation()!
	if !world_id(session) { return error(unavailable) }
	id := s.writes.workspace(session, s.pi, '')!
	s.role(id, id, { 'kind': json2.Any('agent'), 'session': session }, 'editor')!
	return id
}

@[params]
pub struct KindMake {
pub:
	name string = 'Thing'
	input string = '{}'
}

pub fn (s KindServer) thing_in(where string, opts KindMake) !string {
	s.generation()!
	return s.things.make_registered(ServerMake{workspace:where, kind:s.state.plugin.kind.name,
		name:opts.name, plugin:'test.maker', input:opts.input}, s.state.ctx)!
}

// An absent override restores inheritance. The explicit role 'none'
// denies access even where an ancestor would otherwise allow it.
pub fn (s KindServer) role(where string, thing string, party json2.Any, role ?string) ! {
	s.generation()!
	if where == '' || thing == '' { return error(unavailable) }
	if value := role {
		if value == '' { return error(unavailable) }
	}
	s.writes.role(model.encode(party), role or { '' }, where, if thing == where { '' } else { thing })!
}

// A failed factory leaves no cached partial worker. Concurrent requests
// for the same session wait on its build without holding the state lock.
pub fn (s KindServer) worker(session string) !Host {
	mut st := s.state
	if !world_id(session) || st.plugin.plugin.worker == none { return error(unavailable) }
	for {
		s.generation()!
		st.gate.lock()
		if st.closed {
			st.gate.unlock()
			return error(unavailable)
		}
		if worker := st.workers[session] {
			st.gate.unlock()
			if !worker.instance.live() { return error(unavailable) }
			return worker
		}
		if pending := st.building[session] {
			st.gate.unlock()
			_ := <-pending or { continue }
			continue
		}
		if st.building.len + st.workers.len >= 128 {
			st.gate.unlock()
			return error(unavailable)
		}
		done := chan bool{}
		st.building[session] = done
		st.gate.unlock()
		defer {
			st.gate.lock()
			st.building.delete(session)
			st.gate.unlock()
			done.close()
		}
		mut host := s.host.instance
		host.enter()!
		defer { host.work.done() }
		// A worker must never start the server's handlers or declarations.
		owner := st.plugin.plugin
		plugin := Plugin{name:owner.name, worker:owner.worker, tools:owner.tools,
			declarations:owner.declarations.filter(it.kind in [.worker_runtime, .worker_busy])}
		worker := test_plugin(plugin, Facet{kind:'worker', session:session})!
		st.gate.lock()
		if st.closed || !host.live() || thing_cancelled(st.ctx) {
			st.gate.unlock()
			worker.close()!
			return error(unavailable)
		}
		st.workers[session] = worker
		st.gate.unlock()
		return worker
	}
	return error(unavailable)
}
