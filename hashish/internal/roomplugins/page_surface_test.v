module roomplugins

import hashish.internal.model { sha }
import os
import time

fn allow_page_script(_ PageScript) bool {
	return true
}

fn test_publication_checks_the_exact_fallback_and_rolls_back_bad_input() ! {
	mut book := plugin_failures()
	mut set := PageSet{}
	old := PageBuild{ plugin: 'reviews', digest: sha('first') }
	next := PageBuild{ plugin: 'reviews', digest: sha('second') }
	failed := PageBuild{ plugin: 'reviews', failed: ['broken'] }
	assert set.publish(mut book, [old], allow_page_script)!.added == ['reviews']
	assert set.publish(mut book, [next], allow_page_script)!.changed == ['reviews']
	current := set.scripts()
	before := book.snapshot()
	for invalid in [[next, next], [PageBuild{ plugin: 'extra', digest: 'untrusted' }],
		[PageBuild{ plugin: 'bad', failed: ['wrong\nline'] }],
		[PageBuild{ plugin: '../outside', digest: old.digest }]] {
		if _ := set.publish(mut book, invalid, allow_page_script) {
			assert false
		}
		assert set.scripts() == current && book.snapshot() == before
	}
	kept := set.publish(mut book, [failed], fn [next] (s PageScript) bool {
		return s.plugin == next.plugin && s.digest == next.digest
	})!
	assert kept == PublishedScripts{} && set.scripts() == current
	assert book.snapshot().failing == ['reviews']
	dropped := set.publish(mut book, [failed], fn [old] (s PageScript) bool {
		return s.digest == old.digest
	})!
	assert dropped.removed == ['reviews'] && set.scripts().len == 0
	set.publish(mut book, [], allow_page_script)!
	assert book.snapshot().failing.len == 0
}

@[heap]
struct PageCounts {
mut:
	epoch  i64 = 1
	loads  int
	closes int
}

fn (counts &PageCounts) grant(_ PageScript) i64 {
	return counts.epoch
}

fn (mut counts PageCounts) start(s PageScript) ComponentLoad {
	counts.loads++
	if s.plugin == 'retry' && counts.loads == 1 {
		return ComponentLoad{ failed: ['not ready'] }
	}
	return ComponentLoad{
		component: PageComponent{
			view:  fn [s] () !ComponentView {
				if s.plugin == 'throws' { return error('private stack') }
				if s.plugin == 'limit' { return ComponentView{ title: 'a'.repeat(1025) } }
				return ComponentView{ title: s.plugin, lines: ['<review> & approval'] }
			}
			close: fn [mut counts] () { counts.closes++ }
		}
		failed:    if s.plugin == 'ambiguous' { ['rejected'] } else { []string{} }
	}
}

fn test_retry_cleanup_and_grant_reissue_are_per_component() ! {
	mut book := plugin_failures()
	mut set := PageSet{}
	names := ['retry', 'throws', 'ambiguous', 'limit']
	builds := names.map(PageBuild{ plugin: it, digest: sha(it) })
	set.publish(mut book, builds, allow_page_script)!
	mut counts := &PageCounts{}
	mut root := page_root(counts.grant, counts.start)
	frame := root.refresh(set)!
	assert frame.attempts == ['retry', 'retry', 'throws', 'ambiguous', 'limit']
	assert counts.closes == 3
	assert frame.failed.map(it.plugin) == names && !frame.failed.str().contains('private stack')
	assert frame.markup == '<section data-plugin="retry"><h2>retry</h2><p>&lt;review&gt; &amp; approval</p></section>'
	set.publish(mut book, builds[..1], allow_page_script)!
	assert root.refresh(set)!.attempts.len == 0
	counts.epoch++
	assert !root.authorized()
	assert root.refresh(set)!.attempts == ['retry']
	assert counts.closes == 4 && counts.loads == 6
	root.close()
	root.close()
	assert counts.closes == 5 && !root.authorized()
	if _ := root.refresh(set) {
		assert false
	}
}

fn test_retaining_twenty_four_components_and_changing_one() ! {
	mut book := plugin_failures()
	mut set := PageSet{}
	mut counts := &PageCounts{}
	mut root := page_root(counts.grant, counts.start)
	mut builds := []PageBuild{}
	for i in 0 .. 24 {
		name := 'review-${i}'
		builds << PageBuild{ plugin: name, digest: sha(name) }
	}
	set.publish(mut book, builds, allow_page_script)!
	assert root.refresh(set)!.attempts.len == 24
	assert root.refresh(set)!.attempts.len == 0
	measure := os.getenv('HASHISH_PAGE_BENCH') == '1'
	samples := if measure { 100 } else { 2 }
	for i in 0 .. samples {
		mut clock := time.new_stopwatch()
		stable := root.refresh(set)!
		retained := clock.elapsed().nanoseconds()
		assert stable.attempts.len == 0 && stable.failed.len == 0
		builds[0] = PageBuild{ plugin: 'review-0', digest: sha('change-${i}') }
		clock.restart()
		delta := set.publish(mut book, builds, allow_page_script)!
		updated := root.refresh(set)!
		changed := clock.elapsed().nanoseconds()
		assert delta.changed == ['review-0'] && updated.attempts == delta.changed
		assert stable.markup == updated.markup && counts.closes == i + 1
		if measure { println('page_ns ${retained} ${changed}') }
	}
	root.close()
	assert counts.loads == samples + 24 && counts.closes == counts.loads
}
