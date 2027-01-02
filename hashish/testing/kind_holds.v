module testing

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomroles
import json2

@[noinit]
pub struct KindReference {
	server KindServer
	serial i64
	epoch i64
	held ObjectBinding
pub:
	access KindAccess
	granted []string
}

pub fn (r KindReference) str() string {
	return 'KindReference(' + r.access.kind + ')'
}

@[noinit]
pub struct KindHolders {
pub:
	held []KindReference
}

fn (s KindServer) forget(token string) {
	mut host := s.host.instance
	host.gate.lock()
	host.issued.delete(token)
	host.gate.unlock()
}

// The same directory revision supplies parent edges, visibility and
// roles for the entire batch. The caller can never supply its own depth.
fn (s KindServer) answers(actor Actor, at string, ids []string) ![]KindAccess {
	d := s.things.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(s.state.ctx) || ids.len > 256 { return error(unavailable) }
	v := PeopleView{locks:d.settings.locks,config:d.config, now:d.config.clock()!, docs:d.settings.cache,
		boards_absent:d.settings.boards_absent, extra_absent:d.settings.extra_absent,
		session_absent:d.settings.session_absent}
	signed := d.host.signed_action(actor, 'scopeAccess')
	if !signed { return PluginRefusal{reason:'forbidden'} }
	p := if actor.kind == 'worker' {
		if !v.permitted_party(at, 'agent/' + actor.id) { return PluginRefusal{reason:'forbidden'} }
		v.project_party('agent/' + actor.id)!
	} else {
		if 'person/' + actor.id !in v.docs { return PluginRefusal{reason:'forbidden'} }
		v.projection(actor)!
	}
	walk := v.walk(at) or { return PluginRefusal{reason:'forbidden'} }
	in_scope := roomroles.decide(p.own, p.groups, walk, p.grants)!.role != 'none'
	if !in_scope { return PluginRefusal{reason:'forbidden'} }
	kind := s.state.plugin.kind.name
	mut out := []KindAccess{cap:ids.len}
	for id in ids {
		visible := v.row_kind(id) == kind && v.available_item(at,id)
		depth := walk.map(it.at).index(v.item_home(id))
		role := if visible { v.on_item(p, at, id)!.role } else { 'none' }
		if !contracts.fixture_kind_access(d.delivery_live(s.state.ctx), signed, visible, in_scope,
			roomroles.ranks.index(role), depth) {
			return PluginRefusal{reason:'forbidden'}
		}
		policy := v.locks[kind]
		in_force := policy.state == 'locked'
		out << KindAccess{
			revision: d.settings.access_revision
			lock_attempt: if in_force { policy.attempt } else { '' }
			withholds: if in_force { policy.withholds.clone() } else { []string{} }
			actor: actor
			workspace: at
			thing: id
			kind: kind
			role: role
			depth: depth
		}
	}
	return out
}

fn (r KindReference) check() ! {
	s := r.server
	if s.generation()! != r.epoch || !r.held.live() { return error(unavailable) }
	current := s.answers(r.access.actor, r.access.workspace, [r.access.thing])!
	if current[0] != r.access { return PluginRefusal{reason:'forbidden'} }
	st := s.state
	st.gate.lock()
	defer { st.gate.unlock() }
	if st.epoch != r.epoch || r.serial !in st.leases { return error(unavailable) }
}

fn (r KindReference) release() ! {
	mut st := r.server.state
	st.gate.lock()
	end := st.leases[r.serial] or {
		st.gate.unlock()
		return
	}
	st.leases.delete(r.serial)
	st.gate.unlock()
	end()!
}

pub fn (h KindHolders) release() ! {
	mut failed := false
	for r in h.held { r.release() or { failed = true } }
	if failed { return error(failed_stop) }
}

fn (s KindServer) open_kind(principal Actor, at string, id string) !KindReference {
	if principal.sign_in != '' { return error(unavailable) }
	epoch := s.generation()!
	token := s.host.token(principal.kind, principal.id)!
	mut transferred := false
	defer { if !transferred { s.forget(token) } }
	actor := s.host.authenticate('Bearer ' + token) or { return error(unavailable) }
	access := s.answers(actor, at, [id])![0]
	binding := s.state.plugin.bind(access)!
	obj := binding.object
	mut watches := []chord.LiveObservation{}
	defer {
		if !transferred {
			for watch in watches { watch.dispose() }
			obj.close() or {}
		}
	}
	if !obj.live() || !checked_slots(obj.methods) || !checked_slots(obj.permissions)
		|| obj.members.len + obj.followed.len > 256 || binding.granted.len > 256
		|| obj.events.len > 0 || obj.payloads.len > 0 { return error(unavailable) }
	mut members := map[int]json2.Any{}
	for slot, value in obj.members {
		if slot < 0 || slot > 255 || slot in obj.followed { return error(unavailable) }
		members[slot] = thing_json(model.encode(value))!
	}
	for slot, signal in obj.followed {
		if slot < 0 || slot > 255 { return error(unavailable) }
		watches << signal.observe(fn (_ string, _ json2.Any) ! {})!
	}
	mut names := map[string]bool{}
	for name in binding.granted {
		if !label(name) || name in names { return error(unavailable) }
		names[name] = true
	}
	mut methods := obj.methods.clone()
	if access.withholds.len != 0 {
		for name in access.withholds { names.delete(name) }
		methods = methods.filter(binding.method_ticks[it] in names)
	}
	bound := ObjectBinding{...obj, members:members, followed:obj.followed.clone(), methods:methods}
	cleanup := fn [s, token, watches, bound] () ! {
		s.forget(token)
		for watch in watches { watch.dispose() }
		bound.close()!
	}
	mut st := s.state
	st.gate.lock()
	if st.closed || st.epoch != epoch || st.leases.len >= 256 {
		st.gate.unlock()
		return error(unavailable)
	}
	st.serial++
	serial := st.serial
	st.leases[serial] = cleanup
	transferred = true
	st.gate.unlock()
	r := KindReference{s,serial,epoch,bound,access,model.sorted_keys(names.keys())}
	r.check() or {
		r.release() or {}
		return err
	}
	mut host := s.host.instance
	host.count('chord.query.runs')
	return r
}

pub fn (r KindReference) member(slot int) !json2.Any {
	r.check()!
	if refresh := r.held.refresh { refresh()! }
	mut result := json2.Any(json2.null)
	if signal := r.held.followed[slot] {
		result = signal.read()!
	} else if value := r.held.members[slot] {
		result = thing_json(model.encode(value))!
	} else {
		return PluginRefusal{reason:'forbidden'}
	}
	r.check()!
	return result
}

pub fn (r KindReference) call(method int, params json2.Any) !json2.Any {
	r.check()!
	if method !in r.held.methods { return PluginRefusal{reason:'forbidden'} }
	raw := model.encode(params)
	if raw.len > 1_048_576 { return error(unavailable) }
	answer := r.held.invoke(method, thing_json(raw)!)!
	r.check()!
	return thing_json(model.encode(answer))!
}

pub fn (s KindServer) holders(principals []Actor, at string, id string) !KindHolders {
	s.generation()!
	if principals.len > 256 { return error(unavailable) }
	mut refs := []KindReference{}
	for who in principals {
		r := s.open_kind(who, at, id) or {
			KindHolders{refs}.release() or {}
			return err
		}
		refs << r
	}
	for r in refs {
		r.check() or {
			KindHolders{refs}.release() or {}
			return err
		}
	}
	return KindHolders{refs}
}

pub fn (s KindServer) holding(principal Actor, at string, id string, run fn (KindReference) !json2.Any) !json2.Any {
	r := s.open_kind(principal, at, id)!
	defer { r.release() or {} }
	answer := run(r)!
	r.check()!
	r.release()!
	return answer
}

pub fn (s KindServer) granted(principal Actor, at string, id string) ![]string {
	r := s.open_kind(principal, at, id)!
	defer { r.release() or {} }
	r.check()!
	r.release()!
	return r.granted.clone()
}

// A worker sees only the workspace and its explicitly held references.
// Neither a session agent nor the host's setup operations are exposed.
@[noinit]
pub struct KindWorkspace {
	server KindServer
	actor Actor
	epoch i64
	ids []string
	active fn () bool @[required]
pub:
	workspace string
}

pub fn (w KindWorkspace) access(id string) !KindAccess {
	if id !in w.ids || !w.active() || w.server.generation()! != w.epoch { return error(unavailable) }
	result := w.server.answers(w.actor,w.workspace,[id])![0]
	if !w.active() { return error(unavailable) }
	return result
}

// One isolated worker per session. Check all answers before the first
// plugin call, then reject any change during acquisition or callback.
pub fn (s KindServer) giving(session string, at string, ids []string, run fn ([]Tool, []KindReference) !json2.Any) !json2.Any {
	epoch := s.generation()!
	build := s.state.plugin.part or { return error('Missing worker part') }
	worker := s.worker(session)!
	token := s.host.token('worker',session)!
	defer { s.forget(token) }
	actor := s.host.authenticate('Bearer ' + token) or { return error(unavailable) }
	answers := s.answers(actor, at, ids)!
	mut refs := []KindReference{}
	defer { KindHolders{refs}.release() or {} }
	for access in answers {
		r := s.open_kind(actor, at, access.thing)!
		refs << r
		if r.access != access { return PluginRefusal{reason:'forbidden'} }
	}
	for r in refs { r.check()! }
	active := fn [s,token] () bool { return s.host.authenticate('Bearer ' + token) != none }
	part := build(worker,KindWorkspace{s,actor,epoch,ids.clone(),active,at},refs)!
	if s.generation()! != epoch || !worker.instance.live() { return error(unavailable) }
	for r in refs { r.check()! }
	answer := run(part,refs)!
	for r in refs { r.check()! }
	if s.generation()! != epoch || !worker.instance.live() || s.answers(actor, at, ids)! != answers { return error(unavailable) }
	KindHolders{refs}.release()!
	return answer
}
