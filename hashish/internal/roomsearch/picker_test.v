module roomsearch

import json2
import os
import time

struct PickerBatch {
	rows     []PickerAccount
	previous int
	groups   []string
	keys     []string
	kept     []string
	folded   []string
}

struct PickerOrder {
	batch   int
	recent  map[string]i64
	current string
	groups  []string
}

struct PickerQuery {
	batch   int
	order   int
	query   string
	grouped bool
	keys    []string
}

struct PickerFilter {
	rows   []PickerAccount
	query  string
	groups []string
	keys   []string
}

struct PickerTrace {
	revision string
	cases    []string
	listings []PickerBatch
	orders   []PickerOrder
	queries  []PickerQuery
	filters  []PickerFilter
}

fn picker_reference() !PickerTrace {
	input := $embed_file('@VMODROOT/hashish/internal/roomsearch/testdata/pi-picker.json').to_string()
	trace := json2.decode[PickerTrace](input, strict: true)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.cases.len == 18 && trace.listings.len == 9 && trace.orders.len == 7
	assert trace.queries.len == 46 && trace.filters.len == 19
	return trace
}

fn approved_account(_ string) string { return 'account-1' }

fn (p ModelPicker) listed_ids() []string {
	return p.groups.filter(it.listed.len > 0).map(it.provider)
}

fn test_picker_compares_listing_identity_order_rank_and_filter_with_pi() ! {
	trace := picker_reference()!
	mut batches := []ModelPicker{}
	mut orders := []ModelPicker{}
	for item in trace.listings {
		mut previous := map[string]&ListedModel{}
		if item.previous >= 0 {
			for g in batches[item.previous].groups {
				for entry in g.listed { previous[entry.item.key] = entry }
			}
		}
		p := if item.previous < 0 {
			model_picker(item.rows, approved_account)!
		} else {
			batches[item.previous].refresh(item.rows)!
		}
		assert p.listed_ids() == item.groups
		mut kept := []string{}
		mut folded := []string{}
		for g in p.groups {
			if g.listed.len == 0 { continue }
			folded << [g.account, g.source]
			for entry in g.listed {
				folded << [entry.name, entry.id]
				if old := previous[entry.item.key] {
					if voidptr(old) == voidptr(entry) { kept << entry.item.key }
				}
			}
		}
		assert kept == item.kept
		assert folded == item.folded
		assert p.rank('')!.matches.map(it.key) == item.keys
		batches << p
	}
	for item in trace.orders {
		ordered := batches[item.batch].grouped(item.recent, item.current)
		assert ordered.listed_ids() == item.groups
		orders << ordered
	}
	for item in trace.queries {
		source := if item.order >= 0 { orders[item.order] } else { batches[item.batch] }
		results := source.rank(item.query)!
		assert results.grouped == item.grouped, item.query
		if !item.grouped { assert results.matches.map(it.key) == item.keys, item.query }
	}
	for item in trace.filters {
		results := model_picker(item.rows, approved_account)!.filtered(item.query)!
		assert results.map(it.provider) == item.groups, item.query
		mut keys := []string{}
		for result in results {
			for option in result.models { keys << result.provider + '\n' + option.model }
		}
		assert keys == item.keys, item.query
	}
	eprintln('Matched 9 listings, 7 account orders, 46 rankings and 19 prefix filters against Pi.')
}

@[heap]
struct PickerAuthority {
mut:
	stamp string = 'first'
	remaining int = -1
}

fn (mut access PickerAuthority) read(id string) string {
	if id != 'a' || access.remaining == 0 { return '' }
	if access.remaining > 0 { access.remaining-- }
	return access.stamp
}

fn test_picker_revocation_cannot_leak_through_a_cached_group() ! {
	rows := picker_reference()!.listings[0].rows
	mut access := &PickerAuthority{}
	p := model_picker(rows, fn [mut access] (id string) string { return access.read(id) })!
	assert p.rank('')!.matches.len == 2
	assert p.rank('openai')!.matches.len == 0
	access.remaining = 1
	assert p.rank('son')!.matches.len == 0
	access.remaining = 1
	assert p.filtered('')!.len == 0
	access.remaining = -1
	access.stamp = 'second'
	assert p.rank('')!.matches.len == 0
	assert p.filtered('')!.len == 0
	q := p.refresh(rows)!
	assert q.rank('son')!.matches.len == 1
	assert voidptr(p.groups[0].listed[0]) != voidptr(q.groups[0].listed[0])
	if _ := q.refresh([rows[0], rows[0]]) { assert false }
	if _ := q.refresh([PickerAccount{...rows[0], provider: 'a\nb'}]) { assert false }
	first := rows[0].models[0]
	for invalid in [PickerRow{name: 'another'}, PickerRow{model: 'x'.repeat(129), name: 'a'},
		PickerRow{name: 'a', revision: 'v1'}] {
		if _ := q.refresh([PickerAccount{...rows[0], models:[invalid]}]) { assert false }
	}
	if _ := q.refresh([PickerAccount{...rows[0], models:[first, PickerRow{name: 'a'}]}]) { assert false }
	if _ := q.refresh([PickerAccount{...rows[0], models:[first,first]}]) { assert false }
	for bad in ['x'.repeat(8193), 'q '.repeat(129), [u8(0xff)].bytestr()] {
		if _ := q.rank(bad) { assert false }
		if _ := q.filtered(bad) { assert false }
	}
	assert q.rank('son')!.matches.len == 1
}

fn test_repeated_model_search() ! {
	mut rows := []PickerRow{}
	for i in 0 .. 500 {
		rows << PickerRow{'review-' + i.str(), 'Review model ' + i.str(), 'v1'}
	}
	start := time.new_stopwatch()
	p := model_picker([PickerAccount{'local','Billing','Tools',rows}], approved_account)!
	build := start.elapsed().nanoseconds()
	mut elapsed := []i64{}
	rounds := if os.getenv('HASHISH_PICKER_BENCH') == '1' { 33 } else { 1 }
	for i in 0 .. rounds {
		t := time.new_stopwatch()
		result := p.rank('bllng/rvw42')!
		n := t.elapsed().nanoseconds()
		assert result.matches.len > 0 && result.matches[0].info.model == 'review-42'
		if i >= 3 { elapsed << n }
	}
	if elapsed.len > 0 { println(json2.encode({'build': [build], 'queries': elapsed})) }
}
