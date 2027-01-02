module roomplugins

import hashish.internal.model
import json2
import time

struct PaneCase {
	plan    PanePlan
	listed  []string
	bands   []PaneBand
	shown   []string
	mounted []string
	focus   string
}

struct LayoutDrop {
	pane   string
	group  string
	before string
	edge   string
	kind   string
}

struct LayoutSwipe {
	dx          int
	dy          int
	kind        string
	destination string
}

struct LayoutClose {
	pane     string
	action   string
	disabled bool
	closed   []string
}

struct LayoutScope {
	id       string
	hosted   bool
	place    string
	handlers []string
}

struct LayoutReference {
	revision string
	plans    []PaneCase
	moves    []LayoutDrop
	swipes   []LayoutSwipe
	closing  []LayoutClose
	scopes   []LayoutScope
}

fn layout_reference() !LayoutReference {
	f := json2.decode[LayoutReference]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-pane-host.json').to_string(),
		strict: true
	)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.plans.len == 10 && f.moves.len == 24 && f.swipes.len == 14
	assert f.closing.len == 12 && f.scopes.len == 12
	return f
}

fn projected_panes(plan PanePlan, names []string) !PaneLayout {
	mut parts := []json2.Any{}
	mut forms := map[string]json2.Any{}
	for name in names {
		parts << json2.Any({
			'plugin': json2.Any(name)
			'title':  name
			'lines':  model.strings_any(['Data ' + name])
		})
		forms[name] = model.parse_json('{"buttons":[{"key":"save","label":"Save","disabled":false},{"key":"refresh","label":"Refresh","disabled":false}]}')!
	}
	return compose_panes(plan, 'outer', 4, parts, forms)!
}

fn test_compare_pinned_bands_and_chips() ! {
	ref := layout_reference()!
	for spec in ref.plans {
		display := projected_panes(spec.plan, spec.listed)!
		v := display.projection()!
		assert v.focused == spec.focus
		assert v.bands == spec.bands
		assert v.bodies.map(it.pane) == spec.mounted
		assert v.bodies.filter(it.shown).map(it.pane) == spec.shown
		for body in v.bodies {
			if !body.shown {
				assert body.buttons.len == 0 && body.lines.len == 0
			} else {
				assert body.lines == ['Data ' + body.pane]
			}
		}
	}
	println('PASS 10 pinned tab bands, phone chips, group ends, visibility, zoom and kept bodies')
}

fn test_compare_pinned_routing_and_close_lists() ! {
	ref := layout_reference()!
	first := ref.plans[0]
	desktop := projected_panes(first.plan, first.listed)!
	event := PaneEvent{ layout: 'outer', revision: 4, target: 'outer' }
	for movement in ref.moves {
		e := PaneEvent{ ...event, kind: 'drop', pane: movement.pane, edge: movement.edge, group: movement.group, before: movement.before }
		got := desktop.route(e)!
		assert got.kind == movement.kind
		assert got.history == ''
		if got.kind == 'split' {
			assert got.edge == movement.edge
		}
		if got.kind == 'move' {
			assert got.before == movement.before
		}
		assert desktop.route(PaneEvent{ ...e, target: 'inner' })!.kind == 'ignore'
	}
	phone := projected_panes(PanePlan{ ...first.plan, phone: true, focused: 'design' }, first.listed)!
	for s in ref.swipes {
		// The browser captures only uncancelled gestures begun on the
		// same pointer. The controller rejects nested layouts as well.
		e := PaneEvent{
			...event
			kind:   'swipe'
			pane:   'design'
			touch:  s.kind in ['touch', 'pen', 'nested']
			target: if s.kind == 'nested' { 'inner' } else { 'outer' }
			dx:     s.dx
			dy:     s.dy
		}
		answer := phone.route(e)!
		assert answer.pane == s.destination
		assert (answer.history == 'push') == (s.destination != '')
	}
	for c in ref.closing {
		reply := phone.route(PaneEvent{ ...event, kind: 'close', pane: c.pane, action: c.action })!
		assert reply.closed == c.closed && (!c.disabled || reply.kind == 'ignore')
		assert 'review' !in reply.closed
	}
	assert desktop.route(PaneEvent{ ...event, kind: 'press', pane: 'delivery' })!.kind == 'ignore'
	assert desktop.route(PaneEvent{ ...event, kind: 'press', pane: 'review' })!.history == 'replace'
	assert desktop.route(PaneEvent{ ...event, kind: 'tab', pane: 'design' })!.history == 'push'
	assert desktop.route(PaneEvent{ ...event, kind: 'keep', pane: 'design' })!.kind == 'keep'
	println('PASS 24 Pi drops, 24 nested refusals, 14 swipes, 12 close actions and focus history')
}

fn test_compare_pinned_scope_walk() ! {
	ref := layout_reference()!
	for s in ref.scopes {
		slot := PaneSlot{ plugin: s.id, header: ['refresh'], hosted: s.hosted }
		group := PaneGroup{ id: 'build', active: s.id, tabs: [slot] }
		for phone in [false, true] {
			plan := PanePlan{ groups: [group], focused: s.id, phone: phone }
			view := projected_panes(plan, [s.id])!
			mut handlers := []string{}
			for action in ['refresh', 'save', 'archive'] {
				e := PaneEvent{
					layout:   'outer'
					revision: 4
					kind:     'command'
					action:   action
					pane:     if s.place == 'default' { '' } else { s.id }
					header:   s.place == 'header'
				}
				if d := view.route(e) { handlers << action + ' @ ' + d.scope }
			}
			assert handlers == s.handlers
		}
	}
	println('PASS 12 Pi command walks on both layouts, including default, view and header scope')
}

fn test_layout_input_guards_and_stale_events() ! {
	c := layout_reference()!.plans.first()
	group := c.plan.groups.first()
	for bad in [PaneGroup{ ...group, id: '__proto__' }, PaneGroup{ ...group, active: 'unknown' },
		PaneGroup{ ...group, end: 'Bearer private' },
		PaneGroup{ ...group, tabs: [group.tabs[0], group.tabs[0]] },
		PaneGroup{ id: 'x', tabs: [PaneSlot{ plugin: '../../outside' }] }] {
		if _ := projected_panes(PanePlan{ groups: [bad] }, c.listed) {
			assert false
		}
	}
	if _ := projected_panes(PanePlan{ groups: [group, group] }, c.listed) {
		assert false
	}
	host := projected_panes(c.plan, c.listed)!
	base := PaneEvent{ layout: 'outer', revision: 4, kind: 'tab', pane: 'review' }
	for bad in [PaneEvent{ ...base, layout: 'inner' }, PaneEvent{ ...base, revision: 3 },
		PaneEvent{ ...base, pane: 'restricted' }, PaneEvent{ ...base, kind: 'unknown' },
		PaneEvent{ ...base, kind: 'press', pane: 'design' },
		PaneEvent{ ...base, kind: 'drop', target: 'outer', group: 'primary', before: 'delivery', edge: 'tabs' }] {
		if _ := host.route(bad) {
			assert false
		}
	}
	mut time_it := time.new_stopwatch()
	for _ in 0 .. 10000 {
		assert host.route(base)!.kind == 'activate'
	}
	println('TIMING 10000 scoped tab decisions in ' + time_it.elapsed().microseconds().str() + ' us')
}
