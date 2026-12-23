module chord

import json2
import hashish.internal.model { encode }
import os
import time

struct TranslationFixture {
	revision string
	cases    []TranslationScenario
	invalid  []TranslationSource
}

struct TranslationScenario {
	name      string
	sources   []TranslationSource
	patches   []TranslationPatch
	locales   []string
	conflicts []TranslationConflict
	owners    []TranslationProvider
	providers []TranslationProvider
	groups    []TranslationGroup
}

struct TranslationProvider {
	namespace string
	locale    string
	plugin    string
}

struct TranslationGroup {
	forced    string
	pick      string
	preferred []string
	locale    string
	chain     []string
	dir       string
	formats   string
	renders   []TranslationRender
}

struct TranslationRender {
	message  map[string]json2.Any
	expected string
	result   RenderedMessage
}

fn test_translations_replay_pinned_registry_and_language_results() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-translations.json').to_string()
	fixture := json2.decode[TranslationFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.cases.len == 10 && fixture.invalid.len == 5
	mut languages := 0
	mut lookups := 0
	mut reports := 0
	mut conflicts := 0
	for scenario in fixture.cases {
		index := compose_translations(scenario.sources, scenario.patches)!
		assert index.locales == scenario.locales, scenario.name
		assert index.conflicts == scenario.conflicts, scenario.name
		conflicts += index.conflicts.len
		assert index.own.len == scenario.owners.len, scenario.name
		for item in scenario.owners {
			assert index.owner(item.namespace) or { return error('Missing owner') } == item.plugin, scenario.name
		}
		mut count := 0
		for _, by_locale in index.catalogs { count += by_locale.len }
		assert count == scenario.providers.len, scenario.name
		for item in scenario.providers {
			assert index.provider(item.namespace, item.locale) or { return error('Missing provider') } == item.plugin, scenario.name
		}
		for group in scenario.groups {
			lang := if group.forced == '' {
				index.language(group.pick, group.preferred)!
			} else {
				create_language(group.forced, index, group.preferred)!
			}
			assert lang.locale == group.locale, scenario.name
			assert lang.chain == group.chain, scenario.name
			assert lang.dir == group.dir && lang.formats == group.formats, scenario.name
			languages++
			for render in group.renders {
				result := lang.render_data(render.expected, render.message)
				assert result == render.result, '${scenario.name} ${group.locale} ${render.message}'
				reports += result.reports.len
				lookups++
			}
		}
	}
	assert languages == 41 && lookups == 305
	assert reports == 183 && conflicts == 9
	for invalid in fixture.invalid {
		if _ := compose_translations([invalid], []) {
			assert false
		}
	}
}

fn test_translation_indexes_are_private_snapshots_and_never_evaluate_text() ! {
	mut source := {
		'head': 'Source'
		'body': 'Body'
	}
	mut patch := {
		'head': 'new {{title}}'
	}
	owner := TranslationSource{
		plugin:    'app'
		namespace: 'room'
		catalogs:  [TranslationCatalog{ locale: 'en', messages: source }]
	}
	overlay := TranslationPatch{
		plugin:    'app'
		namespace: 'room'
		locale:    'en'
		messages:  patch
		override:  true
	}
	first := compose_translations([owner], [overlay])!
	second := compose_translations([owner], [])!
	source['body'] = 'mutated'
	patch['head'] = 'mutated'
	one := first.language('', [])!
	two := second.language('', [])!
	assert one.render('room', 'head').text == 'new {{title}}'
	assert two.render('room', 'head').text == 'Source'
	assert one.render('room', 'body').text == 'Body'
	assert one.render('room', 'head').reports.len == 0
	if _ := first.owner('unclaimed') {
		assert false
	}
	if _ := first.provider('room', 'bad tag') {
		assert false
	}
	if _ := create_language('bad tag', first, []) {
		assert false
	}
}

fn test_translation_source_rejects_malformed_utf8_before_composition() ! {
	bad := TranslationCatalog{
		locale:   'en'
		messages: {
			'bad': [u8(0xff)].bytestr()
		}
	}
	source := TranslationSource{ plugin: 'kit', namespace: 'room', catalogs: [bad] }
	if _ := compose_translations([source], []) {
		assert false
	}
}

fn test_translation_rejects_malformed_message_data_without_exposing_empty_key() ! {
	index := compose_translations([TranslationSource{
		plugin:    'studio'
		namespace: 'room'
		catalogs:  [TranslationCatalog{
			locale:   'en'
			messages: {
				'': 'Declared'
			}
		}]
	}], [])!
	lang := index.language('', [])!
	valid := lang.render('room', '')
	assert valid.text == 'Declared' && valid.reports.len == 0
	for raw in ['{"namespace":"room","params":[]}', '{"namespace":"room","key":false,"params":[]}',
		'{"namespace":"room","key":""}', '{"namespace":"room","key":"","params":1}'] {
		bad := json2.decode[map[string]json2.Any](raw)!
		answer := lang.render_data('', bad)
		assert answer.text == '' && answer.reports.len == 1 && answer.reports[0].kind == 'unknown'
	}
}

// Time one replay of the full lookup corpus. Resolve languages once outside
// the interval. Compare all text and reports after stopping the clock.
fn test_translation_lookup_benchmark() ! {
	if os.getenv('HASHISH_TRANSLATIONS_BENCH') != '1' { return }
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-translations.json').to_string()
	fixture := json2.decode[TranslationFixture](raw, strict: true)!
	mut languages := []Language{}
	mut inputs := []TranslationRender{}
	for scenario in fixture.cases {
		index := compose_translations(scenario.sources, scenario.patches)!
		for group in scenario.groups {
			language := create_language(group.locale, index, group.preferred)!
			for render in group.renders {
				languages << language
				inputs << render
			}
		}
	}
	assert inputs.len == 305
	mut ns := []i64{cap: 100}
	for iteration in 0 .. 110 {
		mut answers := []RenderedMessage{len: inputs.len}
		timer := time.new_stopwatch()
		for i, input in inputs {
			answers[i] = languages[i].render_data(input.expected, input.message)
		}
		elapsed := timer.elapsed().nanoseconds()
		for i, answer in answers {
			assert answer == inputs[i].result
		}
		if iteration >= 10 { ns << elapsed }
	}
	mut ordered := ns.clone()
	ordered.sort()
	println(encode(json2.Any({
		'revision': json2.Any(fixture.revision)
		'lookups':  inputs.len
		'warmup':   10
		'samples':  ns.len
		'ns':       json2.Any(ns.map(json2.Any(it)))
		'p50Ns':    ordered[49]
		'p95Ns':    ordered[94]
		'p99Ns':    ordered[98]
	})))
}
