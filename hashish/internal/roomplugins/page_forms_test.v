module roomplugins

import hashish.internal.model
import hashish.internal.storage
import json2
import os
import rand

@[heap]
struct ReviewProbe {
mut:
	epoch     i64   = 1
	approve   i64   = 4
	allow     bool  = true
	hook      fn () = fn () {}
	checks    int
	refuse_at int
	changes   int
}

fn (mut q ReviewProbe) allowed() bool {
	q.checks++
	return q.allow && q.checks != q.refuse_at
}

fn (mut q ReviewProbe) editor(host PluginDeployment, user string) !ProductPage {
	return host.mount_page('orders', model.sha(user), fn () i64 { return 1 }, fn [q] (_ PageScript) i64 {
		return q.epoch
	}, fn [mut q] (script PageScript) ComponentLoad {
		if script.digest == model.sha('broken') { return ComponentLoad{ failed: ['unavailable'] } }
		return ComponentLoad{
			component: PageComponent{
				view:     fn () !ComponentView { return ComponentView{'Orders', []string{}} }
				close:    fn () {}
				controls: PageControls{
					initial:    'First'
					authorize:  fn [q] (key string) i64 {
						if key == 'hidden' { return 0 }
						return q.approve
					}
					render:     fn (state string) !PageForm {
						return PageForm{
							legend:  'Review'
							summary: state
							fields:  [
								PageField{ key: 'note', label: 'Note', required: true, value: state },
								PageField{
									key:     'choice'
									label:   'Choice'
									kind:    'select'
									options: [
										'One',
										'Two',
									]
									value:   'One'
								},
								PageField{ key: 'checked', label: 'Confirmed', kind: 'checkbox', required: true, value: 'false' },
							]
							buttons: [
								PageButton{ key: 'save', label: 'Save' },
								PageButton{ key: 'disabled', label: 'Disabled', disabled: true },
								PageButton{ key: 'hidden', label: 'Private' },
							]
						}
					}
					transition: fn [mut q] (_ string, action string, fields map[string]string) !string {
						q.changes++
						q.hook()
						if action != 'save' || fields['note'] == 'fail' {
							return error('internal error')
						}
						if fields['note'] == 'unsafe' { return 'Bearer secret' }
						return fields['note']
					}
				}
			}
		}
	})!
}

fn review_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-forms-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn review_set(release string) string {
	return model.encode({
		'problems': json2.Any([]json2.Any{})
		'plugins':  json2.Any([json2.Any({
			'plugin':   json2.Any('review')
			'root':     'local'
			'base':     false
			'single':   false
			'approved': true
			'manifest': '{"name":"team.review","title":"Review","version":"1","description":"Releases"}'
			'facets':   json2.Any({
				'web': json2.Any(model.sha(release))
			})
		})])
	})
}

fn review_service(root string) !PluginDeployment {
	h := plugin_deployment(root, 'orders', model.sha('owner'), fn () i64 { return 1 },
		fn (_ string) !string { return '{"failed":[]}' }, review_set('first'))!
	h.start_web()!
	return h
}

fn review_form(page ProductPage) !map[string]json2.Any {
	parts := page.refresh()!
	assert parts.len == 1
	return model.field(parts[0].as_map(), 'form').as_map()
}

fn review_save(form map[string]json2.Any, note string) map[string]json2.Any {
	return {
		'handle': model.field(form, 'handle')
		'action': json2.Any('save')
		'fields': json2.Any({
			'note':    json2.Any(note)
			'checked': 'true'
			'choice':  'Two'
		})
	}
}

fn (mut q ReviewProbe) denied(p ProductPage, args map[string]json2.Any) ! {
	p.submit(args, q.allowed) or {
		assert !err.msg().contains('internal error')
		return
	}
	return error('unexpected save')
}

fn test_review_durable_projection_and_duplicate_saves() ! {
	root := review_root()!
	defer { os.rmdir_all(root) or {} }
	h := review_service(root)!
	defer { h.close() }
	mut q := &ReviewProbe{}
	p := q.editor(h, 'a')!
	other := q.editor(h, 'b')!
	second := q.editor(h, 'a')!
	first := review_form(p)!
	assert model.str_field(first, 'summary') == 'First'
	assert !model.encode(first).contains('Private')
	assert model.str_field(first, 'handle').len == 48
	assert review_form(p)! == first
	stale := review_save(review_form(second)!, 'Old')
	args := review_save(first, 'Next')
	q.denied(other, args)!
	q.denied(second, args)!
	frame := p.render_frame()!
	p.submit(args, q.allowed)!
	if _ := frame.release() {
		assert false
	}
	q.denied(p, args)!
	q.denied(second, stale)!
	assert q.changes == 1
	assert model.str_field(review_form(other)!, 'summary') == 'First'
	assert model.str_field(review_form(second)!, 'summary') == 'Next'
	repeat := review_save(review_form(p)!, 'Next')
	p.submit(repeat, q.allowed)!
	q.denied(p, repeat)!
	assert model.str_field(review_form(p)!, 'handle') != model.str_field(repeat, 'handle')
	h.close()
	restarted := review_service(root)!
	defer { restarted.close() }
	resumed := q.editor(restarted, 'a')!
	assert model.str_field(review_form(resumed)!, 'summary') == 'Next'
	q.denied(resumed, repeat)!
	restarted.apply(restarted.inspect(review_set('fixed'))!, '', '')!
	assert model.str_field(review_form(resumed)!, 'summary') == 'First'
	println('PASS saved review survives restart, isolated by person and release. Replays and stale second mounts denied.')
}

fn test_review_rejects_invalid_forged_and_expired_input() ! {
	root := review_root()!
	defer { os.rmdir_all(root) or {} }
	h := review_service(root)!
	defer { h.close() }
	mut q := &ReviewProbe{}
	p := q.editor(h, 'a')!
	first := review_form(p)!
	args := review_save(first, 'next')
	for action in ['disabled', 'hidden', 'other', 'prototype', 'constructor', '__proto__'] {
		mut invalid := review_save(first, 'next')
		invalid['action'] = action
		q.denied(p, invalid)!
	}
	for note in [' ', 'a\nb', 'Bearer credential', '語'.repeat(257)] {
		q.denied(p, review_save(first, note))!
	}
	for key, value in {
		'choice':    'unlisted'
		'checked':   'false'
		'extra':     'x'
		'__proto__': 'bad'
	} {
		mut invalid := review_save(first, 'next')
		mut fields := model.field(args, 'fields').as_map().clone()
		fields[key] = value
		invalid['fields'] = fields
		q.denied(p, invalid)!
	}
	for raw in ['[]', '{}', '{"checked":true,"choice":"Two","note":"hi"}'] {
		mut invalid := review_save(first, 'next')
		invalid['fields'] = model.parse_json(raw)!
		q.denied(p, invalid)!
	}
	mut forged := args.clone()
	forged['principal'] = 'other'
	q.denied(p, forged)!
	q.allow = false
	q.denied(p, args)!
	q.allow = true
	q.approve++
	q.denied(p, args)!
	assert q.changes == 0
	reissued := review_form(p)!
	assert reissued != first
	readonly := p.render_for(false)!.release()!
	assert 'form' !in readonly[0].as_map()
	q.denied(p, review_save(reissued, 'stale'))!
	now := review_save(review_form(p)!, 'old')
	h.apply(h.inspect(review_set('broken'))!, '', '')!
	assert 'form' !in p.refresh()![0].as_map()
	h.apply(h.inspect(review_set('first'))!, '', '')!
	q.denied(p, now)!
	assert review_save(review_form(p)!, 'old') != now
	assert q.changes == 0
	println('PASS malformed fields, permission loss, fallback and release replacement blocked before reducer calls.')
}

fn test_review_mid_save_revocation_and_transaction_rollback() ! {
	root := review_root()!
	defer { os.rmdir_all(root) or {} }
	h := review_service(root)!
	defer { h.close() }
	mut q := &ReviewProbe{}
	p := q.editor(h, 'a')!
	first := review_form(p)!
	q.denied(p, review_save(first, 'fail'))!
	q.denied(p, review_save(first, 'unsafe'))!
	q.hook = fn [mut q] () { q.approve++ }
	q.denied(p, review_save(first, 'late'))!
	q.hook = fn () {}
	q.refuse_at = q.checks + 4
	next := review_form(p)!
	q.denied(p, review_save(next, 'late'))!
	assert q.checks == q.refuse_at
	assert review_form(p)! == next
	sibling := q.editor(h, 'a')!
	args := review_save(review_form(sibling)!, 'winner')
	q.hook = fn [sibling, args] () {
		sibling.submit(args, fn () bool { return true }) or { panic(err) }
	}
	mut competitor := &ReviewProbe{}
	// Publish an intervening save from a separate reducer.
	third := competitor.editor(h, 'a')!
	competitor.hook = q.hook
	q.hook = fn () {}
	competitor.denied(third, review_save(review_form(third)!, 'lost'))!
	assert model.str_field(review_form(p)!, 'summary') == 'winner'
	q.hook = fn [p] () { p.close() }
	q.denied(p, review_save(review_form(p)!, 'closed'))!
	assert model.str_field(review_form(third)!, 'summary') == 'winner'
	println('PASS callback failure, late revocation, close, conflicting write and transaction rollback.')
}

fn test_review_upgrade_and_corruption_fail_closed() ! {
	root := review_root()!
	defer { os.rmdir_all(root) or {} }
	old := review_service(root)!
	old.start_worker('a')!.report(WorkReport{ whole: true, seq: 4, active: true })!
	old.close()
	mut db := storage.private_sqlite_writer(root, deployment_file)!
	db.exec('DROP TABLE web_forms; PRAGMA user_version=3;')!
	db.close()
	h := review_service(root)!
	defer { h.close() }
	assert h.session_work('a')!.seq == 4
	mut q := &ReviewProbe{}
	p := q.editor(h, 'a')!
	p.submit(review_save(review_form(p)!, 'saved'), q.allowed)!
	mut broken := storage.private_sqlite_writer(root, deployment_file)!
	broken.exec("UPDATE web_forms SET state='altered';")!
	broken.close()
	if _ := p.refresh() {
		assert false
	}
	assert h.session_work('a')!.seq == 4
	println('PASS v3 journal upgrades with checkpoint intact. Altered answers withheld.')
}

fn test_product_panes_bind_commands_to_the_live_product_frame() ! {
	root := review_root()!
	defer { os.rmdir_all(root) or {} }
	h := review_service(root)!
	defer { h.close() }
	mut q := &ReviewProbe{}
	page := q.editor(h, 'sam')!
	plan := PanePlan{
		groups:  [PaneGroup{ id: 'work', active: 'review', tabs: [PaneSlot{ plugin: 'review' }] }]
		focused: 'review'
	}
	readonly := page.panes(plan, false)!
	first := readonly.view()!
	assert first.bodies.len == 1
	assert first.bodies[0].buttons.len == 0
	fields := {
		'note':    'Approved'
		'choice':  'Two'
		'checked': 'true'
	}
	event := PaneEvent{ layout: first.layout, revision: first.revision, kind: 'command', pane: 'review', action: 'save' }
	if _ := readonly.act(event, fields, q.allowed) {
		assert false
	}
	panes := page.panes(plan, true)!
	view := panes.view()!
	assert view.layout == first.layout && view.revision > first.revision
	if _ := readonly.view() {
		assert false
	}
	if _ := panes.act(event, fields, q.allowed) {
		assert false
	}
	save := PaneEvent{ ...event, revision: view.revision }
	q.allow = false
	if _ := panes.act(save, fields, q.allowed) {
		assert false
	}
	assert q.changes == 0
	q.allow = true
	assert panes.act(save, fields, q.allowed)!.kind == 'command'
	if _ := panes.act(save, fields, q.allowed) {
		assert false
	}
	assert q.changes == 1
	h.close()
	restarted := review_service(root)!
	defer { restarted.close() }
	resumed := q.editor(restarted, 'sam')!
	reopened := resumed.panes(plan, true)!
	after := reopened.view()!
	assert after.layout != view.layout
	assert after.bodies[0].summary == 'Approved'
	if _ := reopened.act(save, fields, q.allowed) {
		assert false
	}
	q.approve++
	if _ := reopened.act(PaneEvent{ ...save, layout: after.layout, revision: after.revision }, fields, q.allowed) {
		assert false
	}
	assert q.changes == 1
}
