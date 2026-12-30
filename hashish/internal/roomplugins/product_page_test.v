module roomplugins

import hashish.internal.model
import json2
import os
import rand
import time

fn product_page_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-product-page-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn product_page_input(release string) string {
	return model.encode({
		'plugins':  json2.Any([json2.Any({
			'plugin':   json2.Any('review')
			'root':     'local'
			'base':     false
			'approved': true
			'single':   false
			'manifest': '{"name":"team.review","title":"Review","version":"1","description":"Releases"}'
			'facets':   json2.Any({
				'web': json2.Any(model.sha(release))
			})
		})])
		'problems': []json2.Any{}
	})
}

fn product_page_base(root string) !PluginDeployment {
	return plugin_deployment(root, 'checkout', model.sha('owner'), fn () i64 { return 1 }, fn (_ string) !string {
		return '{"failed":[]}'
	}, product_page_input('first'))!
}

@[heap]
struct ProductPageProbe {
mut:
	viewer   i64 = 1
	epoch    i64 = 2
	denied   string
	openings int
	closures int
	during   fn () = fn () {}
}

fn (q &ProductPageProbe) allow(script PageScript) i64 {
	if script.plugin != 'review' || script.digest == q.denied { return 0 }
	return q.epoch
}

fn (mut q ProductPageProbe) load(script PageScript) ComponentLoad {
	q.openings++
	if script.digest == model.sha('broken') { return ComponentLoad{ failed: ['setup failed'] } }
	title := if script.digest == model.sha('first') { 'Initial' } else { 'Updated' }
	return ComponentLoad{
		component: PageComponent{
			view:  fn [q, title] () !ComponentView {
				q.during()
				return ComponentView{title, ['<review> & approval']}
			}
			close: fn [mut q] () { q.closures++ }
		}
	}
}

fn (mut q ProductPageProbe) open(h PluginDeployment, product string, user string) !ProductPage {
	return h.mount_page(product, user, fn [q] () i64 { return q.viewer }, q.allow, q.load)!
}

fn test_only_authorized_live_product_pages_can_hold_a_component() ! {
	root := product_page_root()!
	defer { os.rmdir_all(root) or {} }
	h := product_page_base(root)!
	defer { h.close() }
	mut q := &ProductPageProbe{}
	user := model.sha('reader')
	if _ := q.open(h, 'checkout', user) {
		assert false
	}
	h.start_web()!
	if _ := q.open(h, 'other', user) {
		assert false
	}
	if _ := q.open(h, 'checkout', 'reader') {
		assert false
	}
	q.viewer = 0
	if _ := q.open(h, 'checkout', user) {
		assert false
	}
	q.viewer = 4
	p := q.open(h, 'checkout', user)!
	defer { p.close() }
	assert p.matches(root, 'checkout', user)
	assert !p.matches(os.dir(root), 'checkout', user)
	assert !p.matches(root, 'foreign', user)
	assert !p.matches(root, 'checkout', model.sha('other'))
	assert p.refresh()!.len == 1 && p.refresh()!.len == 1
	assert q.openings == 1
	q.epoch = 0
	assert p.refresh()!.len == 0
	assert q.closures == 1
	q.epoch = 5
	assert p.refresh()!.len == 1
	q.viewer++
	if _ := p.refresh() {
		assert false
	}
	assert q.closures == 2 && h.state.pages.len == 0
	p.close()
	h.close()
	assert q.closures == 2
}

fn test_failed_page_update_retains_reviewed_text_and_limits_owner_reports() ! {
	root := product_page_root()!
	defer { os.rmdir_all(root) or {} }
	h := product_page_base(root)!
	defer { h.close() }
	h.start_web()!
	mut q := &ProductPageProbe{}
	owner := q.open(h, 'checkout', model.sha('owner'))!
	reader := q.open(h, 'checkout', model.sha('reader'))!
	for p in [owner, reader] {
		assert p.refresh()!.len == 1
	}
	ticket := h.begin(h.inspect(product_page_input('broken'))!, '', '')!
	assert reader.refresh()!.len == 0
	for step in deployment_stages { h.step(ticket, step)! }
	initial := reader.refresh()!
	assert model.str_field(initial[0].as_map(), 'title') == 'Initial'
	assert !h.snapshot()!.contains('setup failed')
	assert owner.refresh()! == initial
	assert h.snapshot()!.contains('failed to load in a page: setup failed')
	assert !model.encode(initial).contains('failed')
	retained := reader.render_frame()!
	q.denied = model.sha('broken')
	if _ := retained.release() {
		assert false
	}
	assert q.closures == 1
	q.denied = ''
	h.apply(h.inspect(product_page_input('fixed'))!, '', '')!
	updated := owner.refresh()!
	assert model.str_field(updated[0].as_map(), 'title') == 'Updated'
	assert !h.snapshot()!.contains('setup failed')
	assert q.closures == 2
	h.close()
	assert q.closures == 3
}

fn test_superseded_frames_cannot_be_delivered_after_another_paint_or_rollout() ! {
	root := product_page_root()!
	defer { os.rmdir_all(root) or {} }
	h := product_page_base(root)!
	defer { h.close() }
	h.start_web()!
	mut q := &ProductPageProbe{}
	p := q.open(h, 'checkout', model.sha('reader'))!
	first := p.render_frame()!
	next := p.render_frame()!
	if _ := first.release() {
		assert false
	}
	assert next.release()!.len == 1
	h.apply(h.inspect(product_page_input('fixed'))!, '', '')!
	if _ := next.release() {
		assert false
	}
	assert q.closures == 1
	other := q.open(h, 'checkout', model.sha('owner'))!
	last := other.render_frame()!
	h.close()
	if _ := last.release() {
		assert false
	}
	assert q.closures == 2
}

fn test_close_or_revocation_inside_component_cannot_publish_or_double_dispose() ! {
	root := product_page_root()!
	defer { os.rmdir_all(root) or {} }
	h := product_page_base(root)!
	defer { h.close() }
	h.start_web()!
	for action in ['close', 'viewer', 'script', 'host'] {
		mut q := &ProductPageProbe{}
		p := q.open(h, 'checkout', model.sha('owner'))!
		q.during = fn [action, h, p, mut q] () {
			match action {
				'close' { p.close() }
				'viewer' { q.viewer++ }
				'script' { q.epoch++ }
				else { h.close() }
			}
		}
		if parts := p.refresh() {
			assert action == 'script' && parts.len == 0
		}
		p.close()
		assert q.openings == 1 && q.closures == 1
	}
}

fn test_time_product_page() ! {
	if os.getenv('HASHISH_PRODUCT_PAGE_BENCH') != '1' { return }
	root := product_page_root()!
	defer { os.rmdir_all(root) or {} }
	h := product_page_base(root)!
	defer { h.close() }
	h.start_web()!
	mut q := &ProductPageProbe{}
	p := q.open(h, 'checkout', model.sha('reader'))!
	mut samples := []i64{}
	for i in 0 .. 105 {
		clock := time.new_stopwatch()
		frame := p.render_frame()!
		parts := frame.release()!
		elapsed := clock.elapsed().microseconds()
		assert parts.len == 1
		if i >= 5 { samples << elapsed }
	}
	assert q.openings == 1
	println('page_us=' + samples.str())
}
