module roomroles

import hashish.internal.contracts
import json2
import time

struct OfferTrace {
	revision string
	catalogs []OfferInput
	cases    []OfferCase
	layers   []string
	diff     []PolicyDifference
}

struct OfferInput {
	kinds     []CreationKind
	policies  []OfferPolicy
	result    []string
	overrides []string
}

struct OfferPolicy {
	name   string
	gate   string
	locked string
}

struct OfferCase {
	line  int
	title string
	steps []OfferStep
}

struct OfferStep {
	op       string
	index    int
	other    int
	name     string
	rank     int
	worker   bool
	children bool
	left     []string
	right    []string
	expected string
}

struct PolicyDifference {
	left  int
	right int
	names []string
}

fn (data OfferInput) read() !CreationCatalog {
	mut limits := map[string]CreationLimit{}
	for p in data.policies {
		rule := CreationPolicy{ gate: p.gate, locked: p.locked }
		limits[p.name] = rule.effective()!
	}
	catalog := creation_catalog(data.kinds, limits)!
	mut rows := []string{}
	for k in catalog.kinds {
		limit := catalog.limits[k.name]
		rows << [k.name, creation_reasons[limit.code], limit.by].join('/')
	}
	assert rows == data.result
	assert catalog.kinds.filter(it.single).map(it.name) == data.overrides
	return catalog
}

fn test_creation_offers() ! {
	trace := json2.decode[OfferTrace]($embed_file('testdata/creation_offers.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.cases.len == 10 && trace.catalogs.len == 15 && trace.diff.len == 9
	mut catalogs := []CreationCatalog{}
	for row in trace.catalogs { catalogs << row.read()! }
	mut total := 0
	mut previous := 0
	for c in trace.cases {
		assert c.line > previous && c.title.len > 0 && c.steps.len > 0
		previous = c.line
		for s in c.steps {
			item := catalogs[s.index]
			actual := match s.op {
				'offers' {
					mut occupied := map[string]bool{}
					for name in s.left { occupied[name] = true }
					json2.encode(item.offers(s.name, s.rank, s.worker, occupied))
				}
				'permission' {
					kinds := item.kinds.filter(it.name == s.name)
					assert kinds.len == 1
					(kinds[0].refusal(item.limits[s.name], s.rank, s.worker, s.children, false) == 0).str()
				}
				'in' { (s.name in s.left).str() }
				'names' { (s.left == s.right).str() }
				'catalog' {
					diff := item.changes(catalogs[s.other])
					(!diff.reload && diff.names.len == 0).str()
				}
				else { return error('unknown creation step') }
			}
			assert actual == s.expected, c.title + ' / ' + s.op
			total++
		}
	}
	assert total == 47
	for delta in trace.diff {
		changed := catalogs[delta.left].changes(catalogs[delta.right])
		assert !changed.reload && changed.names == delta.names
	}
	assert trace.layers.len == 32
	for mask, expected in trace.layers {
		p := CreationPolicy{
			invalid: if mask & 1 != 0 { 'pi' } else { '' }
			blocked: if mask & 2 != 0 { 'organization' } else { '' }
			listed:  if mask & 4 != 0 { 'organization' } else { '' }
			gate:    if mask & 8 != 0 { 'admin' } else { '' }
			locked:  if mask & 16 != 0 { 'pi' } else { '' }
		}
		value := p.effective()!
		assert creation_reasons[value.code] + '/' + value.by == expected
	}
	println('PASS creation offers 10 callbacks, 47 steps, 15 catalogs, 32 policy combinations, 9 policy changes')
}

fn test_creation_refusals() {
	expected := $embed_file('testdata/creation_grid.txt').to_string().replace('\n', '')
	assert expected.len == 51200
	mut counts := []int{len: 12}
	mut elapsed := []i64{}
	for round in 0 .. 35 {
		watch := time.new_stopwatch()
		for i, c in expected {
			policy := i / 10240
			audience := (i / 2560) % 4
			rank := (i / 512) % 5
			minimum := (i / 128) % 4 + 1
			refusal := contracts.creation_refusal(policy, audience, i & 1 != 0, rank, minimum, i & 2 != 0, i & 4 != 0,
				i & 8 != 0, i & 16 != 0, i & 32 != 0, i & 64 != 0)
			assert c == '0123456789ab'[refusal], 'creation decision ' + i.str()
			if round == 0 { counts[refusal]++ }
		}
		duration := watch.elapsed().microseconds()
		if round >= 5 { elapsed << duration }
	}
	assert counts.all(it > 0)
	println('PASS 51200 first refusals and approvals ' + counts.str())
	println('Creation decisions (microseconds) ' + json2.encode(elapsed))
}
