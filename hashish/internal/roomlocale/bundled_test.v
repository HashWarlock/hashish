module roomlocale

import hashish.internal.chord
import json2
import math
import time

struct ReferenceCatalogs {
	revision string
	suites   []CatalogSuite
	figures  []FigureCase
}

struct CatalogSuite {
	namespace string
	tests     []string
	samples   map[string][]json2.Any
	examples  []PhraseCase
	count     int
}

struct PhraseCase {
	locale string
	key    string
	args   []json2.Any
	value  string
}

struct FigureCase {
	helper string
	locale string
	amount f64
	value  string
}

fn test_pinned_catalog_examples_and_original_figure_boundaries() ! {
	source := $embed_file('@VMODROOT/hashish/internal/roomlocale/testdata/phrases.json').to_string()
	fixture := json2.decode[ReferenceCatalogs](source, strict: true)!
	bundle := plugin_bundle()!
	assert bundle.revision == fixture.revision
	assert fixture.revision == catalogs()!.revision
	assert bundle.namespaces().len == 18
	assert fixture.suites.len == 18
	mut cases, keys, functions, examples := 0, 0, 0, 0
	for suite in fixture.suites {
		catalog := bundle.catalog(suite.namespace)!
		assert catalog.native.messages.len + catalog.native.functions.len == suite.count
		cases += suite.tests.len
		keys += suite.count
		functions += catalog.native.functions.len
		en := catalog.language('en-US')!
		de := catalog.language('de')!
		mut tested := map[string]bool{}
		for key, label in catalog.native.messages {
			assert label.len > 0 && label != key
			assert en.text(key, [])! == label
		}
		for row in suite.examples {
			assert row.locale in ['en-US', 'de']
			assert row.key in catalog.native.functions
			tested[row.key] = true
			value := if row.locale == 'de' {
				de.text(row.key, row.args)!
			} else {
				en.text(row.key, row.args)!
			}
			assert value == row.value, '${suite.namespace}.${row.key} ${row.args} expected [${row.value}], got [${value}]'
			examples++
		}
		assert tested.len == catalog.native.functions.len
	}
	assert cases == 23
	assert keys == 1611
	assert functions == 330
	assert examples == 1358
	assert fixture.figures.len == 22
	for row in fixture.figures {
		assert row.helper in ['costFigure', 'treeLineCount']
		ns := if row.helper == 'costFigure' { 'pi.transcript' } else { 'pi.vcs' }
		lang := bundle.catalog(ns)!.language(row.locale)!
		value := if row.helper == 'costFigure' {
			lang.cost_figure(row.amount)!
		} else {
			lang.tree_line_count(i64(row.amount))!
		}
		assert value == row.value, '${row.helper} ${row.locale} ${row.amount} got ${value}'
	}
	println('18 plugin catalogs, ${cases} upstream tests, ${keys} keys, ${functions} functions, ${examples} examples, ${fixture.figures.len} figure boundaries')
}

fn test_typed_lists_are_bounded_and_local_only() ! {
	bundle := plugin_bundle()!
	assert bundle.catalog('missing') == none
	lang := bundle.catalog('pi.chrome')!.language('en-US')!
	args := [json2.Any([json2.Any('Review'), json2.Any('Build')])]
	assert lang.text('groupNames', args)! == 'Review and Build'
	data := {'namespace': json2.Any('pi.chrome'), 'key': json2.Any('groupNames'), 'params': json2.Any(args)}
	assert !chord.valid_message_data(data)
	assert lang.language.render_data('pi.chrome', data).reports[0].kind == 'unknown'
	assert lang.text('groupNames', []) == none
	assert lang.text('groupNames', [json2.Any(1)]) == none
	assert lang.text('groupNames', [json2.Any(args)]) == none
	assert lang.text('groupNames', [json2.Any([json2.Any(1)])]) == none
	assert lang.text('groupNames', [json2.Any([]json2.Any{len: 129, init: json2.Any('a')})]) == none
	assert lang.text('groupNames', [json2.Any([json2.Any('a'.repeat(4096)), json2.Any('b')])]) == none
	assert lang.text('missing', []) == none
	assert lang.text('groupNames', []json2.Any{len: 33, init: json2.Any('a')}) == none
	assert lang.cost_figure(0.1) == none
	assert lang.tree_line_count(1) == none
	tr := bundle.catalog('pi.transcript')!.language('en-US')!
	assert tr.cost_figure(-0.1) == none
	assert tr.cost_figure(math.nan()) == none
	assert tr.text('money', [json2.Any(math.inf(1))]) == none
	assert tr.text('money', [json2.Any('12.4')]) == none
	assert tr.text('sentToday', [json2.Any(i64(253402300800000))]) == none
	assert tr.text('sentToday', [json2.Any('not a date')]) == none
	assert tr.text('sentToday', [json2.Any('2026-11-08T16:05:59+02:00')])! == '14:05'
	assert bundle.catalog('pi.vcs')!.language('en-US')!.tree_line_count(-1) == none
}

fn test_measure_catalog_rendering() ! {
	bundle := plugin_bundle()!
	lang := bundle.catalog('pi.transcript')!.language('en-US')!
	mut ns := []i64{}
	for i in 0 .. 1100 {
		watch := time.new_stopwatch()
		value := lang.text('contextFigureName', [json2.Any(9349), json2.Any(128000)])!
		elapsed := watch.elapsed().nanoseconds()
		assert value == 'Context: 9,349 of 128,000 tokens used'
		if i >= 100 { ns << elapsed }
	}
	ns.sort()
	println('1000 warm context labels in ns p50=${ns[499]} p95=${ns[949]} p99=${ns[989]}')
}
