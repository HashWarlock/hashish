module roomtranscript

import hashish.internal.contracts

// One watch per authorized reader. The host increments revision for a
// committed entry, page, ledger, model window or locale change. Preview
// pieces reuse the current revision. Never retain the feed or callback.
pub struct FigureWatch {
mut:
	retired bool
	visible bool
	last    i64
}

pub struct FigurePatch {
pub:
	changed bool
	failed  bool
	markup  string
}

// Apply changed patches including empty ones. A failed draw clears the old
// text and permits retry at that revision. A revoked watch cannot resume.
pub fn (mut w FigureWatch) update(granted bool, ready bool, revision i64, render fn () !string) FigurePatch {
	step := contracts.figure_frame(w.retired, granted, ready, w.visible, w.last, revision)
	if step == -1 {
		w.retired = true
		w.visible = false
		return FigurePatch{ changed: true }
	}
	if w.retired { return FigurePatch{} }
	if revision > w.last { w.last = revision }
	if step == 0 { return FigurePatch{} }
	w.visible = false
	if step == 2 { return FigurePatch{ changed: true } }
	markup := render() or { return FigurePatch{ changed: true, failed: true } }
	w.visible = true
	return FigurePatch{ changed: true, markup: markup }
}
