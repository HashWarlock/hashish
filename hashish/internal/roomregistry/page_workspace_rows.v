module roomregistry

// Pi's workspace-settings.tsx, kind-groups.ts and row-actions.ts
// (MIT, docs/vroom/PI-LICENSE). Inputs belong to one authorized read,
// ordered from the root to the current workspace. A bare management
// row must never contain a title the viewer cannot read.
import encoding.utf16
import hashish.internal.contracts
import hashish.internal.nativeicu

pub struct PageManagedRow {
pub:
	id       string
	name     string
	kind     string
	title    string
	group    string
	heading  string
	origin   string
	source   string
	single   bool
	hidden   bool
	fixed    bool
	kept     bool
	locked   bool
	admitted bool
	places   bool
	share    bool
	views    bool
	make     bool
}

pub struct PageRowActions {
pub:
	open     bool
	rename   bool
	move     bool
	override bool
	remove   bool
	hide     bool
}

pub struct PageListedRow {
pub:
	id      string
	name    string
	origin  string
	source  string
	aside   string
	idle    bool
	more    bool
	enable  bool
	actions PageRowActions
}

pub struct PageRowGroup {
pub:
	key    string
	name   string
	count  int
	folded bool
	rows   []PageListedRow
}

pub struct PageRowList {
pub:
	groups []PageRowGroup
	hidden []PageListedRow
}

pub struct PageListOptions {
pub:
	pane    bool
	phone   bool
	direct  bool
	here    bool
	omit    []string
}

fn (r PageManagedRow) actions(a PageWorkspaceRead, direct bool) PageRowActions {
	local := r.origin == ''
	return PageRowActions{
		open:     contracts.place_row_open(r.admitted, direct, r.views)
		rename:   contracts.place_row_rename(local, r.admitted, a.rename)
		move:     contracts.place_row_change(local, r.fixed, r.kept, r.places, a.move, true, r.admitted, r.share)
		override: contracts.place_row_override(local, r.hidden, r.single, r.make)
		remove:   contracts.place_row_change(local, r.fixed, r.kept, r.places, a.move, false, r.admitted, r.share)
		hide:     contracts.place_row_hide(local, a.hide, r.places, a.locks_ready, r.locked)
	}
}

fn (r PageManagedRow) display_name() string {
	return if r.name == '' { r.title } else { r.name }
}

fn (r PageManagedRow) listed(a PageWorkspaceRead, anchored bool, direct bool, aside bool, mode int) PageListedRow {
	common := PageListedRow{ id: r.id, name: r.display_name(), origin: r.origin, source: r.source }
	if mode == 3 {
		return PageListedRow{ ...common, enable: a.hide && r.places }
	}
	acts := r.actions(a, direct)
	return PageListedRow{
		...common
		actions: acts
		aside: if aside && r.title != common.name { r.title } else { '' }
		idle: mode == 2
		more: contracts.place_row_more(anchored, direct, r.admitted, acts != PageRowActions{})
	}
}

struct ListedMember {
	units []u16
	row   PageListedRow
}

// Pi's compareNames compares folded UTF-16 code units, then the ID.
// The outer group headings instead use the host's English collation.
fn member_order(a &ListedMember, b &ListedMember) int {
	for i := 0; i < a.units.len && i < b.units.len; i++ {
		if a.units[i] != b.units[i] { return int(a.units[i]) - int(b.units[i]) }
	}
	if a.units.len != b.units.len { return a.units.len - b.units.len }
	return compare_strings(a.row.id, b.row.id)
}

fn list_order(rows []ListedMember) []PageListedRow {
	mut sorted := rows.clone()
	sorted.sort_with_compare(member_order)
	return sorted.map(it.row)
}

struct PlaceGroup {
	key string
	title string
	shared bool
	order int
mut:
	members []int
	rank int = 1
	title_key string
	key_name string
	name string
	lower string
}

fn place_order(a &PlaceGroup, b &PlaceGroup) int {
	if a.key_name != b.key_name { return compare_strings(a.key_name, b.key_name) }
	if a.rank != b.rank { return a.rank - b.rank }
	if a.title_key != b.title_key { return compare_strings(a.title_key, b.title_key) }
	return a.order - b.order
}

fn place_lower(name string) !string {
	if name.is_pure_ascii() { return name.to_lower() }
	return utf16.decode_strict(nativeicu.lowercase(utf16.encode(name))!)!
}

fn place_identifier(id string) bool {
	return id.len > 0 && id.len <= 256 && id.bytes().all(it.is_alnum() || it in [45, 46, 58, 64, 95])
}

fn (a PageWorkspaceRead) modes(o PageListOptions) ![]int {
	if !a.present || a.rows.len > 16384 || o.omit.len > 512 { return error(refused) }
	mut seen := map[string]bool{}
	mut single := map[string]bool{}
	mut nearest := map[string]int{}
	mut local := map[string]bool{}
	for i, row in a.rows {
		if !place_identifier(row.id) || row.id in seen || !place_identifier(row.kind)
			|| (row.origin != '' && !place_identifier(row.origin)) || (row.origin == '' && row.source != '')
			|| (row.group != '' && !place_identifier(row.group)) || (row.group == '') != (row.heading == '')
			|| !sheet_name(row.name) || !sheet_name(row.source) || !sheet_name(row.title) || !sheet_name(row.heading)
			|| (row.kind in single && single[row.kind] != row.single) { return error(refused) }
		seen[row.id] = true
		single[row.kind] = row.single
		if !row.single { continue }
		if local[row.kind] { return error(refused) }
		if row.origin == '' { local[row.kind] = true }
		if contracts.place_applies(row.admitted, row.hidden) { nearest[row.kind] = i + 1 }
	}
	mut modes := []int{cap: a.rows.len}
	for i, row in a.rows {
		skip := row.kind in o.omit || (o.here && row.origin != '')
		modes << contracts.place_row(skip, row.origin == '', row.hidden, row.single && !o.here, nearest[row.kind] == i + 1)
	}
	return modes
}

fn (a PageWorkspaceRead) listing(o PageListOptions, expanded []string) !PageRowList {
	modes := a.modes(o)!
	mut hidden := []ListedMember{}
	mut groups := []PlaceGroup{}
	mut index := map[string]int{}
	for i, row in a.rows {
		if modes[i] == 0 { continue }
		if modes[i] == 3 {
			hidden << ListedMember{nativeicu.folded_name(row.name)!, row.listed(a, false, false, false, 3)}
			continue
		}
		shared := row.group != ''
		key := if shared { row.group } else { row.kind }
		title := if shared { row.heading } else { row.title }
		if key !in index {
			index[key] = groups.len
			groups << PlaceGroup{ key: key, title: title, shared: shared, order: groups.len }
		}
		at := index[key]
		if groups[at].title != title || groups[at].shared != shared { return error(refused) }
		groups[at].members << i
		if row.single { groups[at].rank = 0 }
	}
	mut counts := map[string]int{}
	mut names := []string{cap: 2 * groups.len}
	for mut g in groups {
		g.name = if g.members.len == 1 { a.rows[g.members[0]].display_name() } else { g.title }
		g.lower = place_lower(g.name)!
		counts[g.lower]++
		names << g.name
		names << g.title
	}
	if groups.len > 1 {
		keys := nativeicu.picker_sort_keys(names)!
		for i, mut group in groups {
			group.key_name = if o.here { '' } else { keys[i * 2] }
			group.title_key = keys[i * 2 + 1]
		}
		groups.sort_with_compare(place_order)
	}
	anchored := !o.phone && !o.here && (o.pane || a.parent == '')
	mut result := []PageRowGroup{cap: groups.len}
	for g in groups {
		fold := g.members.len > 1 && g.key !in expanded
		mut members := []ListedMember{}
		if !fold {
			for i in g.members {
				r := a.rows[i]
				aside := if g.members.len > 1 { g.shared } else { counts[g.lower] > 1 }
				member := r.listed(a, anchored, o.direct, aside, modes[i])
				members << ListedMember{nativeicu.folded_name(r.name)!, member}
			}
		}
		result << PageRowGroup{g.key, g.name, g.members.len, fold, list_order(members)}
	}
	return PageRowList{result, list_order(hidden)}
}
