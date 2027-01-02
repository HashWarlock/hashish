module roomreviews

import hashish.internal.contracts
import hashish.internal.sqlite

// Pi markdown-documents/editing.ts and document-view.tsx (MIT).
// The preference stores only a flag, private to one person on one document.
// Lose write access and it becomes inactive. It never grants a capability.
pub struct ReadingPlace {
pub:
	top     string
	heading string
}

pub struct Reader {
pub:
	view     View
	writable bool
	may_send bool
	editing  bool
	redraw   bool
	blocks   []ReaderBlock
	restore  int
	target   int = -1
}

fn editing_slot(db &sqlite.Connection, principal string) !bool {
	if read_rows(db, 'PRAGMA user_version', [], 1)! != [['3']] { return false }
	return read_rows(db, 'SELECT 1 FROM editing WHERE owner=?', [principal], 1)!.len == 1
}

// The editing flag changes only when the exact revision has reached the
// owner. Concurrent edits and loss of authority leave the preference alone.
pub fn (w Editor) set_editing(revision int, editing bool) ! {
	if w.scope.kind != 'person' { return error(refused) }
	read := w.permit('read')!
	mut db, write := w.begin('type')!
	defer { db.close() }
	p := page(db)!
	owner := w.scope.principal
	mode := contracts.document_mode(true, true, true, read.grant.epoch == write.grant.epoch,
		editing_slot(db, owner)!)
	if !contracts.document_mode_change(mode, revision, p.rev, editing) { return error(conflict) }
	if editing {
		change(db, 'INSERT INTO editing(owner) VALUES(?)', [owner])!
	} else {
		change(db, 'DELETE FROM editing WHERE owner=?', [owner])!
	}
	if !w.current(read) { return error(refused) }
	w.finish(db, write)!
}

// Set previous to zero for a new pane. An unchanged revision need not
// cross the bridge as a second copy of the rendered document. Notes and
// capabilities are private, and are checked even on a no-change poll.
pub fn (w Editor) reader(previous int, place ReadingPlace) !Reader {
	if w.scope.kind != 'person' || previous < 0 || place.top.len > 96 || place.heading.len > 96 {
		return error(refused)
	}
	mut db, read := w.begin('read')!
	defer { db.close() }
	view := w.snapshot(db)!
	stored := editing_slot(db, w.scope.principal)!
	mut screen := Reader{view: view}
	if view.revision != previous {
		blocks := render_document(view.markdown)
		restore, target := place.resolve(blocks)
		screen = Reader{view: view, redraw: true, blocks: blocks, restore: restore, target: target}
	}
	mut mode := 1
	if write := w.permit('type') {
		mode = contracts.document_mode(true, true, w.current(write), read.grant.epoch == write.grant.epoch,
			stored)
	}
	mut may_send := false
	if send := w.permit('send') {
		may_send = send.grant.epoch == read.grant.epoch && w.current(send)
	}
	w.finish(db, read)!
	return Reader{...screen, writable: mode >= 2, editing: mode == 3, may_send: may_send}
}

// Use the ordinal of the same tag and text, falling back to the heading
// when the top paragraph changed. The client measures only DOM geometry.
pub fn (place ReadingPlace) resolve(blocks []ReaderBlock) (int, int) {
	mut top := -1
	mut heading := -1
	for i, block in blocks {
		if block.key == place.top && place.top != '' { top = i }
		if block.key == place.heading && block.is_heading && place.heading != '' { heading = i }
	}
	match contracts.document_restore(true, top >= 0, heading >= 0) {
		1 { return 1, top }
		2 { return 2, heading }
		else { return 0, -1 }
	}
}
