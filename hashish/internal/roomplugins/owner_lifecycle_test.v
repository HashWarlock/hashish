module roomplugins

import hashish.internal.model
import json2
import os
import time

@[heap]
struct PanelHarness {
mut:
	generation i64    = 5
	snapshot   string = '{"revision":1,"supervised":true,"discovery":{"plugins":[]}}'
	check      string = '{"kind":"ready"}'
	calls      []string
	seq        int
	lost       bool
	revoke     string
}

fn (mut demo PanelHarness) panel() !OwnerPanel {
	return owner_panel(os.norm_path(os.real_path(os.temp_dir())), model.sha('owner'), fn [demo] () i64 {
		return demo.generation
	},
		fn [mut demo] (op string, payload string, grant i64) !string {
			assert grant == 5
			demo.calls << op
			if demo.revoke == op { demo.generation++ }
			return match op {
				'recordBases', 'restart' { '{}' }
				'startCheck' { demo.check }
				'snapshot' { demo.snapshot }
				'apply' {
					assert payload == '{"revision":1}'
					demo.seq++
					if demo.lost { return error('private detail') }
					'{"seq":${demo.seq}}'
				}
				else { return error(owner_invalid) }
			}
		})!
}

fn test_owner_refuses_untrusted_identity_and_does_not_revive_expired_handles() ! {
	mut demo := &PanelHarness{}
	panel := demo.panel()!
	defer { panel.close() }
	for kind in ['server', 'agent', 'worker', 'owner', ''] {
		if _ := panel.hold(kind, model.sha('owner')) {
			assert false
		}
	}
	if _ := panel.hold('person', model.sha('other')) {
		assert false
	}
	assert demo.calls.len == 0
	a := panel.hold('person', model.sha('owner'))!
	b := panel.hold('person', model.sha('owner'))!
	assert demo.calls.filter(it == 'recordBases').len == 1
	a.watch('plugins', true)!
	b.watch('plugins', true)!
	a.watch('problems', true)!
	assert panel.interests()['discovery'] == 3
	a.release()
	assert panel.interests()['discovery'] == 2
	if _ := a.poll() {
		assert false
	}
	demo.generation++
	if _ := b.poll() {
		assert false
	}
	demo.generation = 5
	if _ := b.poll() {
		assert false
	}
	if _ := panel.hold('person', model.sha('owner')) {
		assert false
	}
	assert panel.interests().len == 0
}

fn test_owner_restart_ack_is_single_use_and_never_transferable() ! {
	mut demo := &PanelHarness{}
	panel := demo.panel()!
	defer { panel.close() }
	a := panel.hold('person', model.sha('owner'))!
	b := panel.hold('person', model.sha('owner'))!
	token := a.prepare_restart()!
	assert 'restart' !in demo.calls
	if _ := b.prepare_restart() {
		assert false
	}
	if _ := b.finish_restart(token, true) {
		assert false
	}
	if _ := a.finish_restart(token + 1, true) {
		assert false
	}
	a.finish_restart(token, false)!
	if _ := a.finish_restart(token, true) {
		assert false
	}
	assert 'restart' !in demo.calls
	next := b.prepare_restart()!
	b.finish_restart(next, true)!
	if _ := b.finish_restart(next, true) {
		assert false
	}
	lost := a.prepare_restart()!
	a.release()
	if _ := a.finish_restart(lost, true) {
		assert false
	}
	late := b.prepare_restart()!
	demo.generation = 0
	if _ := b.finish_restart(late, true) {
		assert false
	}
	assert demo.calls.filter(it == 'restart').len == 1
}

fn test_owner_apply_abandons_unconfirmed_results_and_refuses_late_snapshots() ! {
	for fault in ['lost', 'wrong', 'grant', 'backwards'] {
		mut demo := &PanelHarness{
			lost:   fault == 'lost'
			revoke: if fault == 'grant' {
				'apply'
			} else {
				''
			}
		}
		panel := demo.panel()!
		v := panel.hold('person', model.sha('owner'))!
		if fault == 'backwards' {
			demo.snapshot = '{"revision":0,"supervised":true,"discovery":{"plugins":[]}}'
		}
		if _ := v.call('apply', '{}') {
			assert false
		} else {
			assert !err.msg().contains('private detail')
		}
		if _ := v.call('apply', '{}') {
			assert false
		}
		assert demo.seq == if fault == 'backwards' { 0 } else { 1 }
		assert panel.interests().len == 0
		panel.close()
	}
}

fn owner_population(n int) string {
	mut rows := []json2.Any{}
	for i in 0 .. n {
		name := 'p' + i.str()
		rows << json2.Any({
			'plugin':   json2.Any(name)
			'root':     'local'
			'origin':   'yours'
			'manifest': json2.Any({
				'name':     json2.Any('team.' + name)
				'requires': []json2.Any{}
			})
			'switch':   json2.Any({
				'kind': json2.Any('free')
				'on':   true
				'from': 'default'
			})
			'verdict':  json2.Any({
				'kind': json2.Any('chosen')
			})
		})
	}
	return model.encode({
		'revision':   json2.Any(1)
		'supervised': false
		'discovery':  json2.Any({
			'plugins': json2.Any(rows)
		})
		'marks':      json2.Any({
			'dirty': json2.Any([json2.Any('p999')])
		})
	})
}

fn test_panel_counts_hidden_changes_and_clears_the_window_on_last_release() ! {
	mut demo := &PanelHarness{ snapshot: owner_population(1000) }
	panel := demo.panel()!
	defer { panel.close() }
	first := panel.hold('person', model.sha('owner'))!
	if _ := first.more() {
		assert false
	}
	first.watch('plugins', true)!
	a := source_body(first.poll()!)!
	assert source_value(a, 'toApply').int() == 1
	assert source_list(source_value(a, 'plugins'), 'rows').len == 200
	assert !model.encode(source_value(a, 'plugins')).contains('p999"')
	assert first.poll()! == '{}'
	first.more()!
	b := source_body(first.poll()!)!
	assert b.as_map().len == 1 && source_list(source_value(b, 'plugins'), 'rows').len == 400
	first.watch('plugins', false)!
	assert first.poll()! == '{}'
	first.watch('plugins', true)!
	assert source_body(first.poll()!)!.as_map().len == 1
	first.release()
	assert panel.interests().len == 0
	second := panel.hold('person', model.sha('owner'))!
	second.watch('plugins', true)!
	c := source_body(second.poll()!)!
	assert source_list(source_value(c, 'plugins'), 'rows').len == 200
	second.release()
}

fn test_owner_timings() ! {
	if os.getenv('HASHISH_PANEL_BENCH') != '1' { return }
	mut demo := &PanelHarness{ snapshot: owner_population(201) }
	panel := demo.panel()!
	defer { panel.close() }
	for i in 0 .. 105 {
		view := panel.hold('person', model.sha('owner'))!
		view.watch('plugins', true)!
		mut clock := time.new_stopwatch()
		result := view.poll()!
		initial := clock.elapsed().nanoseconds()
		assert result.contains('"moreAfter":true')
		clock.restart()
		unchanged := view.poll()!
		cached := clock.elapsed().nanoseconds()
		assert unchanged == '{}'
		view.release()
		if i >= 5 { println('panel_ns ${initial} ${cached}') }
	}
}
