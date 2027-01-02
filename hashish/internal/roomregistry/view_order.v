module roomregistry

// Pi view-order.ts and app-cannot-show.tsx (MIT, docs/vroom/PI-LICENSE).
import hashish.internal.contracts

pub struct PageView {
pub:
	id       string
	nests    bool
	named    bool
	narrowed bool // an explicit empty list offers this view on no kinds
	kinds    []string
}

pub struct PageViews {
pub:
	target    string
	kind      string
	tab       bool
	asked     string
	preferred string
	own       []PageView
	wide      []PageView
}

pub struct PageSelection {
pub:
	face    PageFace
	choices []string
}

fn (v PageView) matches(kind string) bool {
	return (!v.narrowed && v.kinds.len == 0) || kind in v.kinds
}

fn (v PageViews) own_entries() ![]PageView {
	mut known := map[string]PageView{}
	for row in v.wide {
		if row.id == '' || row.named || row.id in known { return error(refused) }
		known[row.id] = row
	}
	mut rows := []PageView{}
	for row in v.own {
		if row.id == '' { return error(refused) }
		if !row.named {
			rows << row
		} else if named := known[row.id] {
			if named.matches(v.kind) { rows << named }
		}
	}
	return rows
}

// Own views, views restricted to this kind, then universal views. Filter
// first, so a non-nesting declaration cannot obscure a later tab entry.
pub fn (v PageViews) select_view() !PageSelection {
	if v.target !in ['workspace', 'thing', 'person', 'group'] { return error(refused) }
	workspace := v.target == 'workspace'
	settings := workspace || v.target == 'thing'
	if !workspace && (v.wide.len != 0 || v.own.any(it.named)) { return error(refused) }
	mut rows := v.own_entries()!
	if workspace {
		for narrowed in [true, false] {
			for row in v.wide {
				if (row.narrowed || row.kinds.len > 0) == narrowed && row.matches(v.kind) {
					rows << row
				}
			}
		}
	}
	mut seen := map[string]bool{}
	mut choices := []string{}
	for entry in rows {
		if !contracts.page_view_offer(!workspace || entry.matches(v.kind), workspace && v.tab,
			entry.nests, entry.id in seen) { continue }
		choices << entry.id
		seen[entry.id] = true
	}
	preferred := if settings { choices.index(v.preferred) } else { -1 }
	index := contracts.page_view_index(choices.len, choices.index(v.asked), preferred, settings)
	face := if index == -1 {
		PageFace{ kind: 'settings' }
	} else if index == -2 {
		PageFace{}
	} else {
		PageFace{ kind: 'view', id: choices[index] }
	}
	return PageSelection{face, choices}
}

pub fn (face PageFace) opened_view() string {
	if face.kind == 'view' { return face.id }
	return ''
}

// The replacement is an explicit view or Settings. Selecting an unnamed
// route here could reopen the very app which could not draw the target.
pub fn (face PageFace) fallback(target string, ready bool) PageFace {
	return match contracts.page_default_action(ready, face.kind == 'loading',
		face.kind == 'view' && face.id != '', face.kind == 'settings', target in ['workspace', 'thing']) {
		1 { PageFace{ kind: 'loading' } }
		2 { PageFace{ kind: 'view', id: face.id } }
		3 { PageFace{ kind: 'settings' } }
		else { PageFace{} }
	}
}
