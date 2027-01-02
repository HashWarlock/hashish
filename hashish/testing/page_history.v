module testing

// In-memory page stand-ins can exercise the V route host. Keep the
// network browser's safe_path restrictions unchanged.
import hashish.internal.roomregistry

pub type PageBinding = roomregistry.PageHost
pub type PageResult = roomregistry.PageFrame

fn recorded_page(path string) bool {
	if safe_path(path) { return true }
	if path.len > 8192 { return false }
	link := roomregistry.page_link(path)
	if link.route.kind == 'unknown' || link.modal.kind == 'malformed' { return false }
	// Only fields defined by the page protocol may reach the fixture log.
	if path.contains('?') {
		for field in path.all_after_first('?').split('&') {
			if field.all_before('=') !in ['view', 'app', 'from', 'modal'] { return false }
		}
	}
	return true
}

// Render one history slot and commit at most one correction. A moved,
// hidden or denied page can never append a Back step during recovery.
pub fn (mut w RecordedWindow) resolve_page(host PageBinding, home string, pending bool) !PageResult {
	if w.closed || w.pending { return error('Page navigation unavailable') }
	slot := w.current()!
	frame := host.page(slot.location.path, home, pending)!
	if frame.display.kind != 'replace' { return PageResult(frame) }
	next := host.correction(frame, w.current()!.location.path)!
	if w.closed || w.pending || w.current()!.id != slot.id { return error('Page moved') }
	w.replace_state(next, slot.location.state)!
	return PageResult(host.page(next, home, pending)!)
}

// Apply one checked page move to the slot that issued it. Embedded
// providers and browser-owned actions do not write page history.
pub type PageMove = roomregistry.PageMove

pub fn (mut w RecordedWindow) apply_move(source HistorySlot, move PageMove) ! {
	if w.closed || w.pending || w.current()! != source { return error('Page moved') }
	if move.kind in ['open', 'browser'] { return }
	if move.path == '' || !recorded_page(move.path) { return error('Invalid test page address') }
	match move.kind {
		'push', 'reactivate' { w.push_state(move.path, 'null')! }
		'replace' { w.replace_state(move.path, source.location.state)! }
		'close' {
			if w.position > 0 && w.slots[w.position - 1].location.path == move.path {
				w.traverse(-1, false)
			} else {
				w.replace_state(move.path, source.location.state)!
			}
		}
		else { return error('Invalid page move') }
	}
}
