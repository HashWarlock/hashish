module testing

import hashish.internal.model { sha }

@[heap]
struct MountStats {
mut:
	access           i64 = 1
	drop_during_view bool
	teardown         ?MountedWeb
	views            int
	closes           int
	loads            int
	text             string = 'old'
}

fn (stats &MountStats) grant(who Actor, s WebScript) i64 {
	if who.kind != 'person' || s.plugin == 'excluded' { return 0 }
	return stats.access
}

fn (mut stats MountStats) component(_ Actor, s WebScript) WebSetup {
	stats.loads++
	if s.digest == sha('bad') { return WebSetup{ failed: ['bad code'] } }
	return WebSetup{
		component: WebComponent{
			view:  fn [mut stats, s] () !ComponentContent {
				stats.views++
				if stats.drop_during_view { stats.access = 0 }
				if active := stats.teardown { active.close() }
				return ComponentContent{ title: s.plugin, lines: [stats.text] }
			}
			close: fn [mut stats] () { stats.closes++ }
		}
	}
}

fn test_fresh_page_components_and_owner_admission() ! {
	host := test_server(Options{})!
	defer { host.close() or {} }
	pages := host.page_plugins(fn (who Actor) i64 {
		return if who.id == 'ann' { i64(1) } else { i64(0) }
	})!
	site := host.loopback(ListenerOptions{ objects: pages.objects() })!
	mut stats := &MountStats{}
	reader := site.client('person', 'reader')!
	defer { reader.close() }
	worker := site.client('worker', 'ann')!
	defer { worker.close() }
	if _ := pages.mount(worker, stats.grant, stats.component) {
		assert false
	}
	other := test_server(Options{})!
	defer { other.close() or {} }
	foreign := other.loopback(ListenerOptions{})!.client('person', 'ann')!
	defer { foreign.close() }
	if _ := pages.mount(foreign, stats.grant, stats.component) {
		assert false
	}
	allow := fn (_ WebScript) bool { return true }
	work := WebBuild{ plugin: 'review', digest: sha('old') }
	denied := WebBuild{ plugin: 'excluded', digest: sha('skip') }
	failed := WebBuild{ plugin: 'review', digest: sha('bad') }
	pages.apply_web([work, denied], allow)!
	page := pages.mount(reader, stats.grant, stats.component)!
	stats.text = '<tag onclick="x"> & ✅'
	first := page.refresh()!
	assert first.attempts == ['review'] && stats.loads == 1
	assert first.markup.contains('&lt;tag') && !first.markup.contains('<tag')
	stats.text = 'changed'
	updated := page.refresh()!
	assert updated.attempts.len == 0 && stats.loads == 1 && updated.markup.contains('changed')
	pages.apply_web([failed], allow)!
	broken := page.refresh()!
	assert broken.attempts == ['review'] && broken.markup == updated.markup
	assert broken.failed.len == 1 && !broken.reported && stats.closes == 0
	assert host.diagnostics().errors.len == 0 && pages.failures()!.failing.len == 0
	pages.apply_web([WebBuild{ plugin: 'review', digest: sha('fixed') }], allow)!
	assert page.refresh()!.attempts == ['review'] && stats.closes == 1
	stats.drop_during_view = true
	assert page.refresh()!.markup == '' && stats.closes == 2
	stats.access = 2
	stats.drop_during_view = false
	stats.text = reader.state.token
	if _ := page.refresh() {
		assert false
	}
	assert stats.closes == 3
	page.close()
	assert stats.closes == 3
	if _ := page.refresh() {
		assert false
	}
}

fn test_closing_during_a_mount_and_shutdown_cleanup() ! {
	host := test_server(Options{})!
	mut ended := false
	defer { if !ended { host.close() or {} } }
	pages := host.page_plugins(fn (_ Actor) i64 { return 1 })!
	site := host.loopback(ListenerOptions{ objects: pages.objects() })!
	anna := site.client('person', 'ann')!
	pages.apply_web([WebBuild{ plugin: 'review', digest: sha('code') }], fn (_ WebScript) bool {
		return true
	})!
	mut stats := &MountStats{}
	page := pages.mount(anna, stats.grant, stats.component)!
	stats.teardown = page
	if _ := page.refresh() {
		assert false
	}
	assert stats.views == 1 && stats.closes == 1
	stats.teardown = none
	sibling := pages.mount(anna, stats.grant, stats.component)!
	assert sibling.refresh()!.markup.contains('old')
	anna.close()
	if _ := sibling.refresh() {
		assert false
	}
	assert stats.closes == 2
	second := site.client('person', 'ann')!
	open := pages.mount(second, stats.grant, stats.component)!
	assert open.refresh()!.attempts.len == 1
	host.close()!
	ended = true
	assert stats.closes == 3
	if _ := open.refresh() {
		assert false
	}
}

// Even replacing the catalog with an identical revision invalidates
// a view in flight. It must close exactly once without showing or logging.
fn test_replacing_the_catalog_during_render() ! {
	host := test_server(Options{})!
	defer { host.close() or {} }
	pages := host.page_plugins(fn (_ Actor) i64 { return 1 })!
	site := host.loopback(ListenerOptions{ objects: pages.objects() })!
	anna := site.client('person', 'ann')!
	defer { anna.close() }
	mut stats := &MountStats{}
	next := WebBuild{ plugin: 'review', digest: sha('code') }
	allow := fn (_ WebScript) bool { return true }
	pages.apply_web([next], allow)!
	page := pages.mount(anna, stats.grant, fn [mut stats, pages, next, allow] (_ Actor, _ WebScript) WebSetup {
		return WebSetup{
			component: WebComponent{
				view:  fn [pages, next, allow] () !ComponentContent {
					pages.apply_web([next], allow)!
					return ComponentContent{ title: 'expired' }
				}
				close: fn [mut stats] () { stats.closes++ }
			}
		}
	})!
	if _ := page.refresh() {
		assert false
	}
	assert stats.closes == 1
	if _ := page.refresh() {
		assert false
	}
	assert stats.closes == 1 && host.diagnostics().errors.len == 0
}
