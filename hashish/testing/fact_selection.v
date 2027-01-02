module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, str_field }

// A direct-child selection sorted by one numeric summary field. The
// declaration is resolved on every read so a removed field can come back.
@[noinit]
pub struct SummaryView {
	store      TestThings
	actor      Actor
	under      string
	kind       string
	key        string
	descending bool
}

pub fn (t TestThings) open_summary_view(header string, under string, kind string, key string, descending bool, ctx context.Context) !SummaryView {
	d := t.service.directory or { return error(unavailable) }
	actor := t.people_identity(header)!
	if kind !in summary_kinds || key.len !in 1 .. 73 || !key[0].is_letter() || !key.bytes().all(it.is_alnum()) {
		return error(unavailable)
	}
	d.gate.lock()
	defer { d.gate.unlock() }
	opened := d.activity_scope(actor, under, ctx)!
	if !opened.can_select(actor, kind) { return error(unavailable) }
	return SummaryView{t, actor, under, kind, key, descending}
}

fn (v &PeopleView) can_select(actor Actor, kind string) bool {
	// Pi reserves World selections of things to owners. Other people
	// read their items through the workspace's authorized lists.
	return kind !in ['test.noted', 'test.board'] || v.owner_flag(actor.id)
}

fn (s SummaryView) visible(v &PeopleView, id string, roles PeopleRoles) !bool {
	if v.row_kind(id) != s.kind { return false }
	if v.known(id) {
		return v.parent_of(id) == s.under && v.live_place(id) && v.scope_access(s.actor, id)!.present
	}
	return v.item_home(id) == s.under && v.available_item(s.under, id) && v.on_item(roles, s.under, id)!.role != 'none'
}

fn (s SummaryView) candidates(d &PeopleDirectory, ctx context.Context) !(FactRead, []string) {
	d.gate.lock()
	defer { d.gate.unlock() }
	v := d.activity_scope(s.actor, s.under, ctx)!
	read := d.start_read(v)
	declared := s.kind in d.settings.summaries
	mut sortable := false
	if spec := d.settings.summaries[s.kind] {
		sortable = spec.fields[s.key] in ['integer', 'integer?', 'number', 'number?']
	}
	action := contracts.fact_selection(d.host.signed_person(s.actor) && v.can_select(s.actor, s.kind), declared, sortable)
	if action == 0 { return error(unavailable) }
	if action == 1 { return read, []string{} }
	mut ids := []string{}
	p := v.projection(s.actor)!
	for key, _ in v.docs {
		if !key.starts_with('thing/') && !key.starts_with('workspace/') { continue }
		id := key.all_after('/')
		if s.visible(v, id, p) or { false } { ids << id }
	}
	return read, ids
}

struct FactPosition {
	id         string
	raw        string
	has        bool
	value      f64
	descending bool
}

fn compare_facts(a &FactPosition, b &FactPosition) int {
	relation := if a.value < b.value {
		-1
	} else if a.value > b.value {
		1
	} else {
		0
	}
	order := contracts.fact_order(a.has, b.has, relation, a.descending)
	if order != 0 { return order }
	return if a.id < b.id {
		-1
	} else if a.id > b.id {
		1
	} else {
		0
	}
}

pub fn (s SummaryView) rows(ctx context.Context) ![]string {
	d := s.store.service.directory or { return error(unavailable) }
	read, ids := s.candidates(d, ctx)!
	// Plugin code runs outside the directory gate.
	lines := s.store.facts_of(ids, ctx)!
	mut ordered := []FactPosition{cap: lines.len}
	for raw in lines {
		line := thing_args(raw)!
		summary := field(line, 'summary').as_map()
		value := field(summary, s.key)
		has := scalar_value('number', value)
		ordered << FactPosition{str_field(line, 'row'), raw, has, if has {
			value.f64()
		} else {
			0.0
		}, s.descending}
	}
	ordered.sort_with_compare(compare_facts)
	d.gate.lock()
	defer { d.gate.unlock() }
	v := d.release_read(read, s.actor, s.under, ctx)!
	p := v.projection(s.actor)!
	if !v.can_select(s.actor, s.kind) || ids.len != ordered.len { return error(unavailable) }
	for id in ids {
		if !s.visible(v, id, p)! { return error(unavailable) }
	}
	return ordered.map(it.raw)
}
