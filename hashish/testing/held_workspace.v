module testing

import context
import hashish.internal.model { encode }
import json2

// Keep a session and a place, never an authorization decision or a token.
// Each operation resolves the currently admitted Things service.
@[noinit]
pub struct HeldWorkspace {
	host  Host
	actor Actor
	at    string
}

pub fn (h Host) hold_workspace(header string, workspace string, ctx context.Context) !HeldWorkspace {
	t := h.things_store(ctx)!
	actor := t.group_identity(header)!
	at := if workspace == '' { t.pi } else { workspace }
	if !t.scope_access(header, at, ctx)!.present { return error(unavailable) }
	return HeldWorkspace{h, actor, at}
}

pub fn (w HeldWorkspace) invite(offer InviteOffer, ctx context.Context) !InvitePath {
	t := w.host.things_store(ctx)!
	return t.offer_invite(w.actor, w.at, offer, ctx)!
}

pub fn (w HeldWorkspace) set_role(person string, role string, item string, ctx context.Context) ! {
	t := w.host.things_store(ctx)!
	mut args := {
		'workspace': json2.Any(w.at)
		'role':      role
		'person':    person
	}
	if item != '' { args['thing'] = item }
	if t.people_as(w.actor, 'offerRole', encode(args), ctx)! != 'null' { return error(unavailable) }
}

// Retire the old directory under its operation lock. On the next bind
// reload Chord, including provider suspension. Old raw handles stay closed.
pub fn (h Host) reload_people(ctx context.Context) ! {
	mut s := h.instance
	s.enter()!
	defer { s.work.done() }
	s.binding.lock()
	defer { s.binding.unlock() }
	if !s.plan.plugins.any(it.name == 'pi.things' && it.people != none)
		|| !s.live() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	bound := s.things or { return error(unavailable) }
	bound.service.close()!
	s.things = none
	s.policies.signal()
}
