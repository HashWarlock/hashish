module testing

import context
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2
import rand

// A held request retains its session and id only. No response, reply
// rights, or bearer token survive a role change or directory reload.
@[noinit]
pub struct HeldRequest {
	host  Host
	actor Actor
	id    string
}

pub fn (w HeldWorkspace) raise_request(raw string, ctx context.Context) !string {
	t := w.host.things_store(ctx)!
	return t.question_call(w.actor, w.at, 'raise', raw, ctx)!
}

// Trusted store callers may administer a live workspace. They cannot
// impersonate a person by asking through the workspace interface.
pub fn (t TestThings) server_workspace_rights(at string, ctx context.Context) !string {
	return t.question_call(Actor{ kind: 'server' }, at, 'serverRights', '{}', ctx)!
}

pub fn (t TestThings) raise_as_server(raw string, ctx context.Context) !string {
	return t.question_call(Actor{ kind: 'server' }, '', 'raise', raw, ctx)!
}

pub fn (t TestThings) request_outcome(id string, ctx context.Context) !string {
	return t.question_call(Actor{ kind: 'server' }, id, 'outcome', '{}', ctx)!
}

pub fn (t TestThings) request_inbox(header string, method string, raw string, ctx context.Context) !string {
	if method !in ['page', 'actionablePage', 'revision', 'count'] { return error(unavailable) }
	return t.question_call(t.people_identity(header)!, '', method, raw, ctx)!
}

pub fn (h Host) hold_request(header string, id string, ctx context.Context) !HeldRequest {
	t := h.things_store(ctx)!
	actor := t.people_identity(header) or { return error('forbidden/notGiven') }
	t.question_call(actor, id, 'read', '{}', ctx)!
	return HeldRequest{h, actor, id}
}

pub fn (r HeldRequest) call(method string, raw string, ctx context.Context) !string {
	if method !in ['read', 'rights', 'answer', 'decline', 'withdraw'] { return error(unavailable) }
	t := r.host.things_store(ctx)!
	return t.question_call(r.actor, r.id, method, raw, ctx)!
}

// A trusted test owner can simulate the restore interval. The token is
// scoped to the bound directory. Reads remain available throughout.
pub fn (t TestThings) begin_request_restore(ctx context.Context) !string {
	return t.question_call(Actor{ kind: 'server' }, '', 'beginRestore', '{}', ctx)!
}

pub fn (t TestThings) end_request_restore(token string, ctx context.Context) ! {
	t.question_call(Actor{ kind: 'server' }, token, 'endRestore', '{}', ctx)!
}

// Call under d.gate. Reuse the already validated directory only at the
// exact Chord revision that populated it. On an outside write, re-read
// and validate every row. Publication still checks the original revision
// and the time-dependent grants under the SQLite writer.
fn (d &PeopleDirectory) question_snapshot() !PeopleView {
	head := chord.select_docs(d.host.tree.dirs.state, record_scope, directory_object, ['machine'])!
	if head.revision < d.settings.head || head.revision == 0 { return error(unavailable) }
	if head.revision != d.settings.head { return d.load(false)! }
	cache := d.settings.cache
	machine := cache['machine'] or { return error(unavailable) }
	if machine != field(head.docs, 'machine') { return error(unavailable) }
	return PeopleView{
		locks: d.settings.locks
		config:         d.config
		now:            d.config.clock()!
		machine:        str_field(machine.as_map(), 'person')
		last:           d.settings.directory_last
		declarations:   d.settings.declarations
		boards_absent:  d.settings.boards_absent
		extra_absent:   d.settings.extra_absent
		session_absent: d.settings.session_absent
		make_catalog:   d.available_makers()
		before:         chord.Snapshot{ id: directory_object, revision: head.revision, docs: cache }
		docs:           cache.clone()
	}
}

fn (t TestThings) question_call(actor Actor, target string, method string, raw string, ctx context.Context) !string {
	args := thing_args(raw) or { return error('invalid/requestArgs') }
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	d.gate.lock()
	mut released := false
	defer {
		if !released {
			d.gate.unlock()
			host.work.done()
		}
	}
	if d.registry.closed || !host.live() || !host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	server := actor.kind == 'server'
	if !server && !host.signed_person(actor) { return error('forbidden/notGiven') }
	mut settings := d.settings
	if server && method == 'endRestore' {
		if target == '' || target != settings.request_restore { return error(unavailable) }
		now := d.config.clock()!
		settings.request_restore = ''
		d.refresh_locks(true, now)
		d.schedule_radius()
		settings.jobs.signal()
		settings.wake_request_bridge()
		d.expire_due(ctx, false)!
		return 'null'
	}
	if settings.request_restore != '' && method in ['raise', 'answer', 'decline', 'withdraw',
		'beginRestore'] {
		return error('unavailable/restoreInProgress')
	}
	if server && method == 'beginRestore' {
		settings.restore_epoch++
		settings.radius_gateway = ''
		settings.jobs.cancel_all()
		settings.claims.wake_all()
		settings.request_restore = rand.uuid_v4()
		// Retain each claim until its callback returns, but invalidate
		// the right to acknowledge across a completed restore.
		for key in settings.request_sending.keys() {
			settings.request_sending[key] = false
		}
		return settings.request_restore
	}
	mut v := d.question_snapshot()!
	if !server && 'person/' + actor.id !in v.docs && method !in ['page', 'actionablePage', 'count',
		'revision'] {
		return error('forbidden/notGiven')
	}
	if server && method == 'outcome' {
		row := v.row('request/' + target) or { return '{"kind":"gone"}' }
		if !question_closed(row) { return '{"kind":"open"}' }
		return encode(field(row, 'outcome'))
	}
	if server && method == 'serverRights' {
		if !v.live_place(target) { return error(unavailable) }
		return encode({
			'present': json2.Any(contracts.workspace_right(4, false, 1))
			'share':   contracts.workspace_right(4, false, 6)
			'request': contracts.request_authority(1, false, true, 4, false, false)
		})
	}
	if method == 'rights' {
		row := v.row('request/' + target) or { return error('forbidden/notGiven') }
		if args.len != 0 || !v.question_member(row, actor.id) { return error('forbidden/notGiven') }
		rank := v.question_rank(actor.id, str_field(row, 'workspace'))!
		return encode({
			'respond':  json2.Any(v.may_reply(row, rank, actor.id in question_members(row)))
			'withdraw': question_asker(row, actor.id)
		})
	}
	if method == 'read' {
		if args.len != 0 { return error('invalid/requestArgs') }
		row := v.row('request/' + target) or { return error('forbidden/notGiven') }
		return encode(v.question_view(row, actor.id)!)
	}
	if method == 'count' {
		if args.len != 0 { return error('invalid/requestArgs') }
		return d.count_inbox(v, actor.id)!.str()
	}
	if method in ['page', 'actionablePage', 'revision'] {
		return encode(v.question_inbox(actor.id, method, args)!)
	}
	if method in ['answer', 'decline'] {
		row := v.row('request/' + target) or { return error('forbidden/notGiven') }
		if str_field(row, 'type') == make_request_type {
			if method == 'answer' {
				turn := d.plan_make(actor, mut v, row, args)!
				d.gate.unlock()
				host.work.done()
				released = true
				return t.perform_make(turn, ctx)!
			}
			op := d.make_intent(actor, row, '')!
			d.make_boundary(op, v, v.now, ctx)!
			v.make_intent = op
		}
	}
	result := if method == 'raise' {
		v.raise_question(actor, target, args)!
	} else {
		v.respond_question(actor, target, method, args)!
	}
	v.validate()!
	d.publish(v, ctx)!
	return encode(result)
}
