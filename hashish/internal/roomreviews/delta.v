module roomreviews

import encoding.utf16
import hashish.internal.contracts

// A reader may already have a different revision. A delta replaces
// [start,end) in its UTF-16 coordinates. A reset replaces the entire
// document. No deleted text needs to be stored or sent to new readers.
pub struct TextDelta {
pub:
	revision int
	reset    bool
	start    int
	end      int
	text     string
}

pub fn (w Editor) delta(previous int) !TextDelta {
	mut db, read := w.begin('read')!
	defer { db.close() }
	p := page(db)!
	if previous < 0 || previous > p.rev { return error(conflict) }
	mut result := TextDelta{revision: p.rev}
	if previous != p.rev {
		// A multi-step revision may overwrite its own intermediate text.
		// Only expose the final, authorized snapshot in that case.
		result = TextDelta{revision: p.rev, reset: true, text: p.body}
		if previous == p.rev - 1 && contracts.review_base(previous, p.floor, p.rev) {
			moves := movements(db, p, previous)!
			if moves.len == 1 {
				m := moves[0]
				body := utf16.encode(p.body)
				if !boundary(body, m.left) || !boundary(body, m.left + m.added) {
					return error(conflict)
				}
				result = TextDelta{p.rev, false, m.left, m.right, utf16.decode(body[m.left..m.left + m.added])}
			}
		}
	}
	w.finish(db, read)!
	return result
}
