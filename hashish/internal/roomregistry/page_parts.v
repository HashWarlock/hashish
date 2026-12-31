module roomregistry

// Pi thing-part.ts and hosted-route.ts (MIT, docs/vroom/PI-LICENSE).
import hashish.internal.contracts

// The trusted lookup derives the available components from the located
// kind. A bare row may have a generic Settings face but no embedded part.
pub struct PageParts {
pub:
	bare     bool
	settings bool
	status   bool
	kept     string
}

fn (read PageRead) part(route PageRoute) PageDisplay {
	name := route.face.id
	settings := name == 'Settings'
	standard := settings || name == 'Status'
	present := if settings { read.parts.settings } else { read.parts.status }
	offered := read.views.own.any(it.id == name && !it.named)
	match contracts.page_part_action(read.visible(route.target), !read.parts.bare && read.order == '',
		standard, present, offered) {
		1 {
			return PageDisplay{
				kind:   'part'
				id:     name
				locked: route.face.kind == 'readonly'
				kept:   read.parts.kept
			}
		}
		2 { return PageDisplay{ kind: 'view', id: name, piece: route.piece.clone() } }
		else { return PageDisplay{ kind: 'empty' } }
	}
}

// Calling part again on the same mount keeps its local navigation.
// A different target, part or grant begins at the start.
pub fn (h PageHost) part(target PageTarget, name string, locked bool) !PageFrame {
	if target.kind != 'thing' || (name !in ['Settings', 'Status'] && !view_name(name)) {
		return error(refused)
	}
	target.key()!
	face := PageFace{ kind: if locked { 'readonly' } else { 'part' }, id: name }
	request := PageRoute{ kind: 'part', target: target, face: face }
	mut doc := h.doc
	return doc.refresh(request, '', true, '', false)
}

// No browser history operation occurs here. Give the updated local
// route a fresh token so a late click from another item is harmless.
pub fn (h PageHost) move_part(frame PageFrame, piece []string) !PageFrame {
	write_segments(piece)!
	mut doc := h.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	before := doc.check(frame, false)!
	if before.request.kind != 'part' || frame.display.kind != 'view' { return error(refused) }
	route := PageRoute{ ...before.request, piece: piece.clone() }
	apps := doc.registry.page_apps()!
	read := doc.read(route.target)
	display := read.part(route)
	if before.version != read.version || display.kind != 'view' || !doc.registry.core.allowed(lease) {
		return error(refused)
	}
	doc.retire_sheets()
	doc.previous = new_binding(route, '', read.version, display, apps, true, '')!
	return detached_frame(doc.previous.frame)
}

fn (current BoundPage) same_props(last BoundPage) bool {
	return current.frame.display.mountable() && current.frame.display == last.frame.display
		&& current.frame.embedded == last.frame.embedded && current.frame.mount == last.frame.mount
		&& current.request.path == last.request.path && current.version == last.version
		&& current.entry == last.entry && current.inert == last.inert
}

// Call after a typed route parse on each commit. A held page defers its
// automatic correction, and a current page emits the replacement once.
pub fn (h PageHost) repair(frame PageFrame, malformed bool, piece []string) !string {
	mut doc := h.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	before := doc.check(frame, false)!
	if !malformed {
		doc.repaired = false
		return ''
	}
	if !contracts.page_correction_due(true, doc.repair_piece == piece, frame.held == '', doc.repaired) {
		return ''
	}
	path := before.request.change(piece, true, false)!
	if !doc.registry.core.allowed(lease) { return error(refused) }
	doc.repaired = true
	doc.repair_piece = piece.clone()
	return path
}
