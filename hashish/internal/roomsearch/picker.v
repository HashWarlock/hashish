module roomsearch

// Pi providers/model-list.ts and search.ts (MIT, docs/vroom/PI-LICENSE).
// Index only display information. The host supplies a current grant revision
// per provider. A removed and regranted account requires a fresh listing.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativeicu

pub struct PickerRow {
pub:
	model    string
	name     string
	revision string
}

pub struct PickerAccount {
pub:
	provider      string
	name          string
	provider_name string
	models        []PickerRow
}

pub struct PickerMatch {
pub:
	key      string
	provider string
	label    string
	info     PickerRow
}

pub struct PickerResults {
pub:
	grouped bool
	matches []PickerMatch
}

pub type ModelGrant = fn (provider string) string

@[noinit]
pub struct ModelPicker {
	access ModelGrant @[required]
	groups []&PickerGroup
}

@[heap]
struct ListedModel {
	item    PickerMatch
	name    string
	id      string
	sort_by string
	sort_id string
	grant   string
}

@[heap]
struct PickerGroup {
	provider      string
	label         string
	provider_name string
	grant         string
	account       string
	source        string
	proximity     int
	original      []&ListedModel
	listed        []&ListedModel
}

const picker_error = 'Model catalog unavailable'

fn by_model_name(a &&ListedModel, b &&ListedModel) int {
	if a.sort_by != b.sort_by { return if a.sort_by < b.sort_by { -1 } else { 1 } }
	if a.sort_id == b.sort_id { return 0 }
	return if a.sort_id < b.sort_id { -1 } else { 1 }
}

fn (prior &ListedModel) same(input PickerAccount, grant string, item PickerRow) bool {
	return contracts.picker_keep(true, prior.grant == grant && prior.item.provider == input.provider,
		prior.item.label == input.name, prior.item.info == item)
}

fn listing(input PickerAccount, grant string, proximity int, known map[string]&ListedModel) !&PickerGroup {
	label := nativeicu.picker_text(input.name)!
	source := if input.name == input.provider_name { label } else { nativeicu.picker_text(input.provider_name)! }
	mut seen := map[string]bool{}
	mut missing := []string{}
	for item in input.models {
		// A worker without model IDs has one row named after its account.
		// Account names and opaque model IDs have different limits.
		alias_only := item.model == '' && input.models.len == 1 && item.name == input.provider
			&& item.revision == ''
		if (!alias_only && !model.valid_model_id(item.model)) || item.model in seen || item.name.len > 1024
			|| item.revision.len > 256 || !utf8.validate_str(item.revision) {
			return error(picker_error)
		}
		seen[item.model] = true
		id := input.provider + '\n' + item.model
		if prior := known[id] {
			if prior.same(input, grant, item) { continue }
		}
		missing << item.name
		missing << item.model
	}
	keys := if missing.len > 0 { nativeicu.picker_sort_keys(missing)! } else { []string{} }
	mut original := []&ListedModel{cap: input.models.len}
	mut cursor := 0
	for item in input.models {
		id := input.provider + '\n' + item.model
		if prior := known[id] {
			if prior.same(input, grant, item) {
				original << prior
				continue
			}
		}
		original << &ListedModel{
			item: PickerMatch{id, input.provider, input.name, item}
			name: nativeicu.picker_text(item.name)!
			id: nativeicu.picker_text(item.model)!
			sort_by: keys[cursor]
			sort_id: keys[cursor + 1]
			grant: grant
		}
		cursor += 2
	}
	mut sorted := original.clone()
	sorted.sort_with_compare(by_model_name)
	return &PickerGroup{input.provider, input.name, input.provider_name, grant, label, source,
		proximity, original, sorted}
}

pub fn model_picker(rows []PickerAccount, access ModelGrant) !ModelPicker {
	return ModelPicker{access: access}.refresh(rows)!
}

pub fn (p ModelPicker) refresh(rows []PickerAccount) !ModelPicker {
	if rows.len > 1024 { return error(picker_error) }
	mut known := map[string]&ListedModel{}
	for group in p.groups {
		for listed in group.listed { known[listed.item.key] = listed }
	}
	mut seen := map[string]bool{}
	mut groups := []&PickerGroup{}
	mut left := 32768
	for i, row in rows {
		id := row.provider
		if id == '' || id.len > 256 || !utf8.validate_str(id)
			|| id.runes().any(it < 32 || it == 127) || id in seen {
			return error(picker_error)
		}
		seen[id] = true
		grant := p.access(id)
		if grant == '' { continue }
		if grant.len > 256 || row.models.len > left || row.name.len > 1024
			|| row.provider_name.len > 1024 { return error(picker_error) }
		left -= row.models.len
		group := listing(row, grant, i, known)!
		if p.access(id) == grant { groups << group }
	}
	return ModelPicker{p.access, groups}
}

struct GroupUse {
	group   &PickerGroup
	current bool
	used    bool
	stamp   i64
}

pub fn (p ModelPicker) grouped(recent map[string]i64, current string) ModelPicker {
	mut use := []GroupUse{}
	for group in p.groups {
		id := group.provider
		use << GroupUse{group, id == current, id in recent, recent[id]}
	}
	use.sort_with_compare(fn (a &GroupUse, b &GroupUse) int {
		if a.group.proximity == b.group.proximity { return 0 }
		if contracts.picker_prior(a.current, b.current, a.used, b.used, a.stamp, b.stamp,
			a.group.proximity > b.group.proximity) { return -1 }
		return 1
	})
	return ModelPicker{p.access, use.map(it.group)}
}

fn (p ModelPicker) visible(g &PickerGroup) bool {
	return p.access(g.provider) == g.grant
}

fn starts_word(text string, term string) bool {
	return text.starts_with(term) || text.contains(' ' + term)
}

// Settings and server queries require a word prefix for every term and
// preserve the source's order. Blank input retains even empty providers.
pub fn (p ModelPicker) filtered(query string) ![]PickerAccount {
	needle := nativeicu.picker_text(query)!
	terms := if needle == '' { []string{} } else { needle.split(' ') }
	if terms.len > 128 { return error(picker_error) }
	mut out := []PickerAccount{}
	for g in p.groups {
		if !p.visible(g) { continue }
		mut required := []string{}
		for term in terms {
			if !starts_word(g.account, term) && !starts_word(g.source, term) { required << term }
		}
		mut rows := []PickerRow{}
		for entry in g.original {
			if required.all(starts_word(entry.name, it) || starts_word(entry.id, it)) {
				rows << entry.item.info
			}
		}
		if (terms.len == 0 || rows.len > 0) && p.visible(g) {
			out << PickerAccount{g.provider, g.label, g.provider_name, rows}
		}
	}
	return out
}
