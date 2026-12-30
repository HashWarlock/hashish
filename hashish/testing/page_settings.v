module testing

import context
import hashish.internal.model { encode }
import hashish.internal.roomregistry
import json2

// Both page APIs use the same signed person, product and room binding.
// The service rechecks placement and grants under its writer lock.
pub fn (w HeldWorkspace) page_settings(s roomregistry.PageSubject, options roomregistry.PageSettingsAccess,
	ctx context.Context) !roomregistry.PageSettingsAccess {
	page := w.page_invites(ctx)!
	t := page.check(s)!
	if s.target.kind != 'thing' { return error(unavailable) }
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	v := d.observer_view(ctx)!
	r := v.workspace_reader(w.actor, w.at)!
	id := s.target.id
	here := v.item_home(id) == w.at
	can := v.on_item(r.viewer, w.at, id)!
	rename := WorkspaceIntent{ actor: w.actor, at: w.at, item: id, method: 'renameThing' }
	remove := WorkspaceIntent{ actor: w.actor, at: w.at, item: id, method: 'removeThing' }
	mut renames := options.rename
	mut places := options.places
	v.authorize_workspace(rename) or { renames = false }
	v.authorize_workspace(remove) or { places = false }
	d.check_observer(v, r.viewer, w.actor, ctx)!
	return roomregistry.PageSettingsAccess{
		...options
		here:     here && options.here
		admitted: can.role != 'none' && options.admitted
		rename:   renames
		places:   places
		move:     r.right(3) && options.move
	}
}

pub fn (w HeldWorkspace) page_write(change roomregistry.PageSheetChange, signal roomregistry.PageSheetSignal,
	ctx context.Context) ! {
	page := w.page_invites(ctx)!
	page.check(change.subject)!
	target := change.subject.target
	if signal.aborted() || target.kind != 'thing' || change.action !in ['rename', 'delete'] {
		return error(unavailable)
	}
	mut parent := ctx
	request, cancel := context.with_cancel(mut parent)
	defer { cancel() }
	signal.on_abort(cancel)!
	mut args := {
		'thing': json2.Any(target.id)
	}
	if change.action == 'rename' { args['name'] = change.name }
	method := if change.action == 'rename' { 'renameThing' } else { 'removeThing' }
	if w.edit(method, encode(args), request)! != 'null' { return error(unavailable) }
}
