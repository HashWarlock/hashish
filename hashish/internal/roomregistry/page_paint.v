module roomregistry

// PageViewPart, useHostedRoute and usePageStep from Pi Things
// (MIT, docs/vroom/PI-LICENSE). Compute a render first. Only publish
// the result after checking the lease, page and history entry again.
import hashish.internal.contracts
import json2

pub struct PageLocation {
pub:
	slot    i64
	address string
	current bool
}

// A registered shape parses its route value and any remaining segments.
// The start also supplies its complete canonical representation, including
// any remaining segments. An absent shape has only the empty start.
pub struct PagePiece {
pub:
	valid     bool
	value     string
	inner     []string
	canonical []string
}

pub struct PageProps {
pub:
	mount   i64
	kind    string
	drawing string // name of the app drawing the page, empty on a target face
	view    string
	root    string
	path    []string
	inert   []string
	target  PageTarget
	focus   PageTarget // empty at home or at the app's own root
	value   string
	inner   []string
}

pub struct PagePainter {
pub:
	// Change this revision if the component or its route codec changes.
	revision i64
	location fn () !PageLocation @[required]
	parse    ?fn (PageFrame, []string) !PagePiece
	render   fn (PageProps, Entry) !json2.Any @[required]
}

pub struct PageCommit {
pub:
	location    PageLocation
	mount       i64
	redraw      bool
	output      json2.Any
	replacement string
}

struct PagePaintState {
	revision   i64
	mount      i64
	page       BoundPage
	parsed     PagePiece
	malformed  bool
	fixed_slot i64
}

fn (p PagePainter) parse_piece(frame PageFrame, segments []string) !PagePiece {
	if parse := p.parse {
		result := parse(detached_frame(frame), segments.clone()) or { return error(refused) }
		if !result.valid { return PagePiece{} }
		if result.value.len > page_limit { return error(refused) }
		write_segments(result.inner)!
		write_segments(result.canonical)!
		return PagePiece{ ...result, inner: result.inner.clone(), canonical: result.canonical.clone() }
	}
	return PagePiece{ valid: segments.len == 0 }
}

fn (p PagePainter) route(frame PageFrame) !(PagePiece, bool) {
	if frame.display.kind !in ['view', 'app'] { return PagePiece{}, false }
	parsed := p.parse_piece(frame, frame.display.piece)!
	if parsed.valid { return parsed, false }
	start := p.parse_piece(frame, [])!
	if !start.valid { return error(refused) }
	// Never point a malformed address at another unparseable address.
	back := if start.canonical.len == 0 { start } else { p.parse_piece(frame, start.canonical)! }
	same := back.valid && back.value == start.value && back.inner == start.inner
	if contracts.page_parse_result(false, start.valid, same) != 2 { return error(refused) }
	return start, true
}

fn (p PagePaintState) props() PageProps {
	f := p.page.frame
	show := f.display
	return PageProps{
		mount:   p.mount
		kind:    show.kind
		drawing: if show.kind == 'app' { show.id } else { '' }
		view:    if show.kind == 'view' { show.id } else { '' }
		root:    show.root
		path:    p.page.request.path.clone()
		inert:   p.page.inert.clone()
		target:  f.target
		focus:   if show.focused { f.target } else { PageTarget{} }
		value:   p.parsed.value
		inner:   p.parsed.inner.clone()
	}
}

fn (doc &Document) prepare_paint(before BoundPage, painter PagePainter) !(PagePaintState, bool) {
	last := doc.paint
	f := before.frame
	old := last.page.frame
	same := painter.revision == last.revision && before.entry == last.page.entry
		&& f.display.kind == old.display.kind && f.display.id == old.display.id
	keep := contracts.page_paint_keep(last.mount > 0, f.display.kind == 'app', f.target == old.target,
		same, before.version == last.page.version)
	redraw := contracts.page_paint_redraw(keep, before.same_props(last.page))
	if !redraw {
		return PagePaintState{ ...last, page: before }, false
	}
	if !keep && doc.mounts == 9223372036854775807 { return error(refused) }
	mount := if keep { last.mount } else { doc.mounts + 1 }
	parsed, malformed := painter.route(f)!
	return PagePaintState{painter.revision, mount, before, parsed, malformed, 0}, true
}

fn (p PagePaintState) fix(at PageLocation) !string {
	link := page_link(at.address)
	current := contracts.page_paint_current(at.current, p.page.frame.held != '', p.page.address == link.page)
	if !p.malformed || !current { return '' }
	to := p.page.request.change(p.parsed.canonical, true, false)!
	if !contracts.page_paint_fix(p.malformed, current, p.fixed_slot == at.slot, to != link.page) {
		return ''
	}
	if link.modal.kind == 'modal-route' {
		return page_link(to).overlay(link.modal.id, link.modal.piece)
	}
	return to
}

fn (p PagePainter) position() !PageLocation {
	at := p.location() or { return error(refused) }
	link := page_link(at.address)
	if at.slot <= 0 || link.page == '' || link.modal.kind == 'malformed' { return error(refused) }
	return at
}

// Call on the committed page or a page the frame is still drawing. The
// host must apply a replacement only to the returned location. Renderers
// compute output without touching history or performing actions.
pub fn (h PageHost) paint(frame PageFrame, painter PagePainter) !PageCommit {
	if frame.embedded || painter.revision <= 0 { return error(refused) }
	mut doc := h.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	before, approval := doc.recheck(frame, false, true, none)!
	mut published := false
	defer {
		if !published { doc.retire_frame() }
	}
	at := painter.position()!
	first := page_link(at.address)
	if at.current && frame.held == '' && first.page != before.address { return error(refused) }
	prepared, redraw := doc.prepare_paint(before, painter)!
	mut output := json2.Any(json2.null)
	if redraw {
		// A route reader may itself have invalidated the binding.
		checked, _ := doc.recheck(frame, false, true, approval)!
		if !before.same_props(checked) { return error(refused) }
		output = painter.render(prepared.props(), before.entry) or { return error(refused) }
	}
	now := painter.position()!
	after, _ := doc.recheck(frame, false, true, approval)!
	if !contracts.page_paint_publish(at.slot, now.slot, first.page == page_link(now.address).page,
		at.current == now.current, before.same_props(after), doc.registry.core.allowed(lease)) {
		return error(refused)
	}
	replace := prepared.fix(now)!
	doc.paint = PagePaintState{
		...prepared
		fixed_slot: if replace == '' {
			prepared.fixed_slot
		} else {
			now.slot
		}
	}
	doc.mounts = prepared.mount
	published = true
	return PageCommit{now, prepared.mount, redraw, output, replace}
}
