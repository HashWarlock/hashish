module testing

// The isolated page host uses the authenticated fixture person. Bind the
// page to that host instance and session. A target never selects an actor.
import context
import hashish.internal.model { encode, field, sha, sorted_keys, str_field }
import hashish.internal.roomregistry
import json2

@[noinit]
pub struct PageInvites {
	w   HeldWorkspace
	ctx context.Context
}

pub fn (w HeldWorkspace) page_invites(ctx context.Context) !PageInvites {
	if w.actor.kind != 'person' || w.actor.sign_in == '' || !w.host.instance.signed_action(w.actor, 'scopeAccess') {
		return error(unavailable)
	}
	return PageInvites{w, ctx}
}

pub fn (a PageInvites) subject(item string) roomregistry.PageSubject {
	w := a.w
	return roomregistry.PageSubject{
		principal: sha(w.actor.id + '/' + w.actor.sign_in)
		product:   'fixture'
		room:      w.host.instance.identity
		target:    roomregistry.PageTarget{
			kind:      if item == '' { 'workspace' } else { 'thing' }
			workspace: w.at
			id:        item
		}
	}
}

fn (a PageInvites) check(s roomregistry.PageSubject) !TestThings {
	if s != a.subject(s.target.id) || !a.w.host.instance.signed_action(a.w.actor, 'scopeAccess') {
		return error(unavailable)
	}
	return a.w.host.things_store(a.ctx)!
}

pub fn (a PageInvites) issue(offer roomregistry.PageInvite) !string {
	t := a.check(offer.subject)!
	return t.offer_invite(a.w.actor, a.w.at, InviteOffer{
		role:      offer.role
		target:    offer.subject.target.id
		unlimited: offer.unlimited
		expires:   offer.expires_ms
	}, a.ctx)!.url
}

fn page_invite_row(raw string) !roomregistry.PageInviteRow {
	r := thing_args(raw)!
	target := field(r, 'target').as_map()
	group := field(r, 'group').as_map()
	uses := field(r, 'uses')
	return roomregistry.PageInviteRow{
		id:         str_field(r, 'invite')
		note:       str_field(r, 'note')
		role:       str_field(r, 'role')
		target:     str_field(target, 'thing')
		name:       str_field(target, 'name')
		group:      str_field(group, 'group')
		group_name: str_field(group, 'name')
		creator:    str_field(field(r, 'by').as_map(), 'name')
		expires:    people_time(field(r, 'expiresAt'))!
		used:       people_time(field(r, 'used'))!
		uses:       if uses == json2.Any('unlimited') { i64(0) } else { people_time(uses)! }
	}
}

// List, people, and revision all come from one committed directory view.
pub fn (a PageInvites) read(s roomregistry.PageSubject, id string) !roomregistry.PageInviteSnapshot {
	t := a.check(s)!
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	v := d.observer_view(a.ctx)!
	w := a.w
	p := v.group_projection(w.actor)!
	if !v.workspace_admin(p, w.at)! || !v.share_item(p, w.at, s.target.id)! {
		return error(unavailable)
	}
	r := v.sharing_scope(w.actor, p, v.walk(w.at)!, w.at, '', true)
	visible := v.visible_invitations(r)!
	mut rows := []roomregistry.PageInviteRow{}
	mut people := []roomregistry.PageLinkPerson{}
	for key in sorted_keys(visible.keys()) {
		row := page_invite_row(visible[key])!
		if s.target.kind == 'thing' && s.target.id != row.target { continue }
		rows << row
	}
	loaded := id != '' && rows.any(it.id == id)
	if loaded {
		brought := v.invited_people(r, id)!
		for key in sorted_keys(brought.keys()) {
			item := thing_args(brought[key])!
			people << roomregistry.PageLinkPerson{
				id:    key
				name:  str_field(item, 'name')
				opens: field(item, 'opens') == json2.Any(true)
				goes:  field(item, 'goes') == json2.Any(true)
			}
		}
	}
	d.check_observer(v, p, w.actor, a.ctx)!
	return roomregistry.PageInviteSnapshot{
		revision: d.settings.head
		now:      v.now
		rows:     rows
		loaded:   loaded
		people:   people
	}
}

pub fn (a PageInvites) fetch(s roomregistry.PageSubject, id string) !string {
	if !a.read(s, id)!.loaded { return error(unavailable) }
	t := a.check(s)!
	value := t.people_as(a.w.actor, 'inviteLink', encode({
		'workspace': json2.Any(a.w.at)
		'invite':    id
	}), a.ctx)!
	if value == 'null' { return error(unavailable) }
	return invite_path + json2.decode[string](value, strict: true)!
}

pub fn (a PageInvites) revoke(q roomregistry.PageRevoke) ! {
	view := a.read(q.subject, q.id)!
	if !view.loaded || view.revision != q.revision { return error(unavailable) }
	t := a.check(q.subject)!
	value := t.people_as(a.w.actor, 'revokeInvite', encode({
		'workspace':    json2.Any(a.w.at)
		'invite':       q.id
		'removePeople': q.remove_people
		'revision':     q.revision
	}), a.ctx)!
	if value != 'null' { return error(unavailable) }
}

// Intersect the remote page grant with the held session's current rights.
// Either authority can remove a command. Neither can add one on its own.
pub fn (a PageInvites) authorize(s roomregistry.PageSubject, ceiling roomregistry.PageCommandGrant) roomregistry.PageCommandGrant {
	return a.limit(s, ceiling) or { roomregistry.PageCommandGrant{} }
}

fn (a PageInvites) limit(s roomregistry.PageSubject, ceiling roomregistry.PageCommandGrant) !roomregistry.PageCommandGrant {
	t := a.check(s)!
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	v := d.observer_view(a.ctx)!
	w := a.w
	p := v.group_projection(w.actor)!
	present := v.scope_access(w.actor, w.at)!.present
	visible := present && (s.target.id == '' || v.on_item(p, w.at, s.target.id)!.role != 'none')
	share := visible && v.share_item(p, w.at, s.target.id)!
	d.check_observer(v, p, w.actor, a.ctx)!
	return roomregistry.PageCommandGrant{
		...ceiling
		visible: ceiling.visible && visible
		share:   ceiling.share && share
	}
}
