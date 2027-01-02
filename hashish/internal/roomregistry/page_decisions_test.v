module roomregistry

import json2

struct PageStep {
	kind string
	path string
}

struct DecisionCase {
	path      string
	read      PageRead
	ancestors map[string]PageRead
	registry  int
	known     bool
	preferred string
	pending   bool
	expected  PageDisplay
	steps     []PageStep
}

struct RetentionCase {
	display  string
	address  string
	prior    string
	loading  bool
	live     bool
	changed  bool
	reloaded bool
	expected string
}

struct PageCases {
	revision   string
	checks     []string
	registries []PageApps
	cases      []DecisionCase
	kept       []RetentionCase
}

fn test_pinned_page_decisions() ! {
	source := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-page-host.json').to_string()
	pi := json2.decode[PageCases](source)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.checks.len == 6 && pi.cases.len == 332 && pi.kept.len == 17
	mut steps := 0
	for i, row in pi.cases {
		route := page_link(row.path).route
		d := PageDecision{route, row.read, pi.registries[row.registry], row.known, row.preferred, row.pending}
		answer := d.decide(fn [row] (t PageTarget) PageRead {
			r := row.ancestors[t.workspace] or { return PageRead{} }
			return PageRead{ ...r, version: 1 }
		})!
		assert answer == row.expected, '#${i} ${row.path}'
		if answer.kind !in ['app', 'view'] {
			assert row.steps.len == 0
			continue
		}
		mut changes := []PageStep{}
		for current in [true, false] {
			for push in [false, true] {
				path := route.change(['new', 'here:2'], current, push) or {
					assert !current && !push
					continue
				}
				changes << PageStep{if push { 'push' } else { 'replace' }, path}
			}
		}
		assert changes == row.steps
		steps += changes.len
	}
	assert steps == 75
	for row in pi.kept {
		last := page_link(row.prior).route
		request := page_link(row.address).route
		apps := PageApps{
			loading: row.loading
			entries: if row.live { [PageApp{ id: last.face.id }] } else { []PageApp{} }
		}
		result := last.retention(request, row.display, apps, row.changed, row.reloaded)
		assert result == row.expected
	}
	println('PASS 332 page decisions, 75 address changes, 17 retention cases with all 6 Pi callbacks')
}
