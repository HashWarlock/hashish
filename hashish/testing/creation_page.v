module testing

import context
import hashish.internal.contracts
import hashish.internal.nativeicu

// Rows are in their hierarchy order, with the nearest workspace last.
// IDs are references, not grants. Opening a reference still requires
// a signed read in the destination workspace.
pub struct ItemDefaults {
pub:
	effective string
	here      bool
	overrides string
	hidden    []string
	change    bool
	mine      string
	use_above bool @[json: 'useAbove']
	show      bool
	after     string
}

pub fn (s ItemListing) defaults(kind string, makes []string, move bool, hide bool) ItemDefaults {
	mut effective, mut after, mut mine := '', '', ''
	mut local, mut fixed, mut places := false, false, true
	mut hidden := []string{}
	mut first := true
	mut can_show := true
	for row in s.rows {
		if row.kind != kind { continue }
		if first {
			can_show = row.places
			first = false
		}
		if row.from == '' && mine == '' {
			mine, fixed, places = row.thing, row.fixed, row.places
		} else if row.from != '' && row.hidden {
			hidden << row.thing
		}
		effect := contracts.page_effect(row.let_in, row.hidden, row.from == '')
		if effect == 0 { continue }
		effective = row.thing
		local = effect == 2
		if !local { after = row.thing }
	}
	return ItemDefaults{
		effective: effective
		here:      local
		overrides: if local { '' } else { effective }
		hidden:    hidden
		change:    contracts.page_setting(1, mine != '', kind in makes, fixed, move, hide, places)
		mine:      mine
		use_above: contracts.page_setting(2, mine != '', false, fixed, move, hide, places)
		show:      contracts.page_setting(3, false, false, false, false, hide, can_show)
		after:     after
	}
}

pub struct PageKind {
pub:
	name      string
	plugin    string
	title     string
	face      string
	workspace bool
	single    bool
}

pub struct PageOffer {
pub:
	makes      string
	kind       string
	plugin     string
	face       string
	title      string
	overrides  string
	overriding bool
}

// Derive offers solely from names the caller may make. A stale catalog
// or a missing list cannot supply an override by guessing its value.
pub fn (options CreationOptions) page_offers(catalog []PageKind, wanted string, known bool, current ItemListing) []PageOffer {
	mut entries := map[string]PageKind{}
	for k in catalog {
		if k.workspace || k.name !in entries { entries[k.name] = k }
	}
	mut active := map[string]ItemListRow{}
	if known {
		for row in current.rows {
			if contracts.page_effect(row.let_in, row.hidden, row.from == '') != 0 {
				active[row.kind] = row
			}
		}
	}
	mut output := []PageOffer{}
	for name in options.kinds {
		k := entries[name]
		chosen := wanted == '' || wanted == name || wanted == k.face
		decision := contracts.page_offer(true, chosen, k.workspace, name in entries, k.single, known)
		if decision == 0 { continue }
		row := active[name]
		applies := decision == 3 && name in active
		overrides := if applies && row.from != '' { row.thing } else { '' }
		output << PageOffer{if decision == 1 { 'workspace' } else { 'thing' }, name, k.plugin, k.face, k.title, overrides, applies}
	}
	return output
}

pub struct PageChoice {
pub:
	face   string
	title  string
	folded bool
	offers []PageOffer
}

pub struct PageSections {
pub:
	recommended   []PageOffer
	places        []PageOffer
	things        []PageChoice
	configuration []PageChoice
}

pub struct CreatePage {
pub:
	wanted      string
	recommended []string
	folded      []string
	query       string
	headings    map[string]string
	titles      map[string]string
	interfaces  map[string]string
}

struct TitleKey {
	value []u16
	index int
}

fn compare_offer_title(a &TitleKey, b &TitleKey) int {
	d := compare_party_text(a.value, b.value)
	return if d == 0 { a.index - b.index } else { d }
}

fn offer_matches(title string, words []string) !bool {
	if words.len == 0 { return true }
	own := nativeicu.picker_text(title)!.split(' ')
	for word in words {
		if !own.any(it.starts_with(word)) { return false }
	}
	return true
}

fn ordered_titles(offers []PageOffer) ![]TitleKey {
	mut keys := []TitleKey{cap: offers.len}
	for i, item in offers { keys << TitleKey{nativeicu.folded_name(item.title)!, i} }
	keys.sort_with_compare(compare_offer_title)
	return keys
}

pub fn (page CreatePage) interface_offers(offers []PageOffer, face string) ![]PageOffer {
	mut pinned := map[string]bool{}
	for name in page.recommended { pinned[name] = true }
	mut entries := []PageOffer{}
	for item in offers {
		if item.makes == 'thing' && item.face == face && item.kind !in pinned {
			entries << item
		}
	}
	return ordered_titles(entries)!.map(entries[it.index])
}

// Fold once per sort key. Grouping, recommendations and the configuration
// section are built with keyed lookups. Search also matches members by
// their own word prefixes while preserving matches on interface headings.
pub fn (page CreatePage) sections(offers []PageOffer) !PageSections {
	if offers.len > 4096 || page.folded.len > 4096 || page.recommended.len > 4096 {
		return error(unavailable)
	}
	query := nativeicu.picker_text(page.query)!
	search := query != ''
	words := if search { query.split(' ') } else { []string{} }
	mut wanted := map[string]bool{}
	mut folded := map[string]bool{}
	for name in page.recommended { wanted[name] = true }
	for name in page.folded { folded[name] = true }
	keys := ordered_titles(offers)!
	mut matched := map[string]bool{}
	mut preferred := map[string]PageOffer{}
	for key in keys {
		o := offers[key.index]
		if offer_matches(o.title, words)! {
			matched[o.kind] = true
			if o.kind in wanted { preferred[o.kind] = o }
		}
	}
	mut recommended := []PageOffer{}
	for name in page.recommended { if pref := preferred[name] { recommended << pref } }
	mut groups := map[string][]PageOffer{}
	for key in keys {
		o := offers[key.index]
		if o.makes == 'thing' && o.face != '' && o.face in page.headings && o.kind !in preferred {
			groups[o.face] << o
		}
	}
	mut choices := []PageChoice{}
	mut order := []TitleKey{}
	mut places := []PageOffer{}
	for face, group in groups {
		title := page.headings[face]
		if group.len <= 1 || !offer_matches(title, words)! { continue }
		order << TitleKey{nativeicu.folded_name(title)!, choices.len}
		choices << PageChoice{face, title, group.all(it.kind in folded), group}
	}
	for key in keys {
		o := offers[key.index]
		target := contracts.page_section(o.kind in matched, o.kind in preferred, o.makes == 'workspace',
			groups[o.face].len > 1, search, o.kind in folded)
		if target == 2 {
			places << o
		} else if target in [3, 4] {
			order << TitleKey{key.value, choices.len}
			choices << PageChoice{'', o.title, o.kind in folded, [o]}
		}
	}
	order.sort_with_compare(compare_offer_title)
	mut things := []PageChoice{}
	mut configuration := []PageChoice{}
	for key in order {
		choice := choices[key.index]
		if contracts.page_section(true, false, false, false, search, choice.folded) == 4 {
			configuration << choice
		} else {
			things << choice
		}
	}
	return PageSections{recommended, places, things, configuration}
}

// Resolve local names, definitions and effective settings at one revision.
// Page labels never choose which kinds are enabled or which are overrides.
pub fn (m CreationMenu) page(page CreatePage, ctx context.Context) !PageSections {
	w := m.held
	v, r, before, origin := w.read_workspace(ctx)!
	b := v.creation_input(w.at, r)
	options := CreationOptions{ kinds: b.catalog.offers(b.here, b.rank, b.worker, b.occupied) }
	mut catalog := []PageKind{}
	mut inherited := map[string]bool{}
	for k in b.catalog.kinds {
		if k.single { inherited[k.name] = true }
		title := page.titles[k.name] or { k.name }
		catalog << PageKind{k.name, k.name.all_before_last('.'), title, page.interfaces[k.name], k.workspace, k.single}
	}
	scope := v.item_scope(ItemQuery{ at: w.at }, r.viewer, r.worker)!
	mut cache := map[string]OrderedItem{}
	for key, _ in v.docs {
		if !key.starts_with('thing/') { continue }
		id := key.all_after('/')
		if v.row_kind(id) !in inherited { continue }
		entry := v.list_item(scope, id)!
		if entry.placement > 0 { cache[id] = entry }
	}
	offers := options.page_offers(catalog, page.wanted, true, scope.snapshot(cache))
	result := page.sections(offers)!
	_, reader, after, active := w.read_workspace(ctx)!
	if !contracts.page_prior_read(origin == active, before.serial == after.serial, before.generation == after.generation,
		reader == r, after.opened >= before.opened) {
		return error(unavailable)
	}
	return result
}
