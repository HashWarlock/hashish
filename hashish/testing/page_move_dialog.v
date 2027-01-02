module testing

// The page host sees labels, counts and opaque workspace rows. Private
// item IDs used by stored-choice readers stay on the directory side.
import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import hashish.internal.roomregistry
import json2

pub struct MovePageOptions {
pub:
	steps   []roomregistry.PageMoveOption
	message fn (WorkspaceChoiceLabel) string = fn (what WorkspaceChoiceLabel) string {
		return what.key
	}
	agent   string = 'An agent'
}

// Host configuration binds one signed source. The caller cannot choose
// a parent, principal, item kind or workspace handle in a UI event.
struct SignedMove {
	here      HeldWorkspace
	directory &PeopleDirectory
	source    roomregistry.PageMoveRequest
	options   MovePageOptions
	ctx       context.Context
}

pub fn (w HeldWorkspace) move_driver(thing string, options MovePageOptions, ctx context.Context) !roomregistry.PageMoveDriver {
	a := w.page_invites(ctx)!
	v, _, _, d := w.read_workspace(ctx)!
	subject := a.subject(thing)
	kind := v.row_kind(if thing == '' { w.at } else { thing })
	from := if thing == '' { v.parent_of(w.at) } else { w.at }
	request := roomregistry.PageMoveRequest{subject, from, kind, ''}
	binding := SignedMove{w, d, request, options, ctx}
	binding.access(request)!
	return roomregistry.PageMoveDriver{
		kind:    kind
		level:   binding.level
		read:    binding.preview
		write:   binding.commit
		watch:   binding.attach
		options: options.steps.clone()
	}
}

fn (b SignedMove) access(q roomregistry.PageMoveRequest) ! {
	w := b.here
	if q.subject != b.source.subject || q.from != b.source.from || q.kind != b.source.kind || q.from == '' {
		return error(unavailable)
	}
	w.page_invites(b.ctx)!.check(q.subject)!
	v, r, _, d := w.read_workspace(b.ctx)!
	if d != b.directory { return error(unavailable) }
	t := q.subject.target
	if t.kind == 'workspace' {
		if v.parent_of(w.at) != q.from || v.row_kind(w.at) != q.kind || !r.right(6)
			|| !v.workspace_reader(w.actor, q.from)!.right(3) {
			return error(unavailable)
		}
	} else {
		if t.kind != 'thing' || v.item_home(t.id) != w.at || v.row_kind(t.id) != q.kind
			|| !r.right(3) || !v.share_item(r.viewer, w.at, t.id)! {
			return error(unavailable)
		}
		// Check the source placement and guard without requesting deletion.
		v.placement_check(WorkspaceIntent{ actor: w.actor, at: w.at, method: 'removeThing', item: t.id }, r)!
	}
}

fn (b SignedMove) level(q roomregistry.PageMoveRequest, at string) !roomregistry.PageMoveLevel {
	if !label(at) { return error(unavailable) }
	b.access(q)!
	w := b.here
	d := b.directory
	d.gate.lock()
	defer { d.gate.unlock() }
	v := d.observer_view(b.ctx)!
	p := v.group_projection(w.actor)!
	if q.subject.target.kind == 'workspace' && v.below(at, w.at) { return error(unavailable) }
	paths := v.presence_paths(p)!
	kids := v.children_at(at, p, paths)!
	mut rows := []roomregistry.PageMoveChild{}
	for row in kids {
		rows << roomregistry.PageMoveChild{row.workspace, row.kind, row.name, row.leaf, str_field(row.presence.as_map(), 'kind') == 'present'}
	}
	// An inert level can reveal a route to an authorized descendant.
	// It cannot offer Move here.
	mut can := false
	if access := v.workspace_reader(w.actor, at) { can = access.right(3) }
	info := v.line_info(at, can).as_map()
	d.check_observer(v, p, w.actor, b.ctx)!
	return roomregistry.PageMoveLevel{at, str_field(info, 'parent'), str_field(info, 'kind'), str_field(info, 'name'), can, rows}
}

fn (b SignedMove) preview(q roomregistry.PageMoveRequest, signal roomregistry.PageSheetSignal) !roomregistry.PageMoveRead {
	if signal.aborted() || !label(q.to) { return error(unavailable) }
	b.access(q)!
	w := b.here
	mut ctx := b.ctx
	child, cancel := context.with_cancel(mut ctx)
	defer { cancel() }
	signal.on_abort(cancel)!
	if q.subject.target.kind == 'thing' {
		to := HeldWorkspace{w.host, w.actor, q.to}
		v, reader, _, current := to.read_workspace(child) or { return roomregistry.PageMoveRead{ state: 'unavailable' } }
		need := if contracts.placement_action(true, true, v.guarded_item(q.subject.target.id), reader.rank) == 2 {
			'admin'
		} else {
			''
		}
		if current != b.directory || !reader.right(3) {
			return roomregistry.PageMoveRead{ state: 'unavailable' }
		}
		return roomregistry.PageMoveRead{ state: 'ready', needs: need }
	}
	parent := HeldWorkspace{w.host, w.actor, q.from}
	report := parent.move_report(w.at, q.to, child) or {
		return roomregistry.PageMoveRead{ state: if err.msg().starts_with('forbidden/') {
			'unavailable'
		} else {
			'failed'
		} }
	}
	mut names := map[string]string{}
	for thing in report.things { names[thing.thing] = thing.name }
	mut people := []string{}
	for party in report.parties {
		people << if field(party, 'unnamed') == json2.Any(true) {
			b.options.agent
		} else {
			str_field(party, 'name')
		}
	}
	mut choices := []roomregistry.PageMoveChoice{}
	for choice in report.choices {
		choices << roomregistry.PageMoveChoice{b.options.message(choice.what), choice.count, names[choice.thing]}
	}
	return roomregistry.PageMoveRead{
		state:  'ready'
		impact: roomregistry.PageMoveImpact{
			items:             report.things.map(it.name)
			people:            people
			unseen_items:      report.unseen_things
			unseen_people:     report.unseen_parties
			group_uses:        report.group_uses.roles + report.group_uses.invites
			choices:           choices
			archived_left_out: report.archived_left_out
		}
	}
}

fn (b SignedMove) commit(q roomregistry.PageMoveRequest, signal roomregistry.PageSheetSignal) ! {
	if signal.aborted() || !label(q.to) || q.to == q.from { return error(unavailable) }
	b.access(q)!
	mut ctx := b.ctx
	child, cancel := context.with_cancel(mut ctx)
	defer { cancel() }
	signal.on_abort(cancel)!
	w := b.here
	if q.subject.target.kind == 'workspace' {
		parent := HeldWorkspace{w.host, w.actor, q.from}
		parent.edit('moveWorkspace', encode({
			'workspace': json2.Any(w.at)
			'to':        q.to
		}), child)!
	} else {
		destination := HeldWorkspace{w.host, w.actor, q.to}
		destination.edit('moveThing', encode({
			'thing': json2.Any(q.subject.target.id)
			'from':  w.at
		}), child)!
	}
}

// One coalescing invalidation per mounted dialog, never a per-row hold.
// Refreshes use the authenticated APIs. No titles or IDs cross this queue.
fn (b SignedMove) attach(q roomregistry.PageMoveRequest) !roomregistry.PageMoveEvents {
	b.access(q)!
	d := b.directory
	d.gate.lock()
	defer { d.gate.unlock() }
	mut index := d.observers
	if index.next >= 2147483647 || index.readers.len + index.items.len + index.shares.len >= 256 {
		return error(unavailable)
	}
	v := d.observer_view(b.ctx)!
	p := v.group_projection(b.here.actor)!
	d.check_observer(v, p, b.here.actor, b.ctx)!
	index.next++
	id := index.next
	entry := &WorkspaceListener{ actor: b.here.actor, at: q.from, source: 'move', key: p.own }
	index.readers[id] = entry
	mut seen := &MovePulse{ generation: d.settings.generation }
	return roomregistry.PageMoveEvents{
		changed: fn [b, d, id, entry, mut seen] () bool {
			d.gate.lock()
			defer { d.gate.unlock() }
			if id !in d.observers.readers || d.registry.closed || !d.host.signed_action(entry.actor, 'scopeAccess')
				|| thing_cancelled(b.ctx) {
				if seen.retired { return false }
				seen.retired = true
				return true
			}
			mut dirty := seen.generation != d.settings.generation
			seen.generation = d.settings.generation
			select {
				flag := <-entry.wake {
					dirty = dirty || flag
				}
				else {
				}
			}
			return dirty
		}
		close:   fn [d, id] () {
			d.gate.lock()
			defer { d.gate.unlock() }
			mut observers := d.observers
			observers.detach(id)
		}
	}
}

@[heap]
struct MovePulse {
mut:
	generation u64
	retired    bool
}

// A trusted stored-choice plugin can invalidate the live report when
// its own references change without a directory write.
pub fn (t TestThings) move_references_changed(ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	d.observer_view(ctx)!
	for _, r in d.observers.readers {
		if r.source == 'move' { r.signal() }
	}
}
