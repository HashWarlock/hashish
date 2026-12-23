module chord

import hashish.internal.model { encode }
import json2
import os
import time

struct CatalogFixture {
	revision  string
	languages []CatalogLanguage
	sources   []SourceShape
	plugins   []string
	reports   []CatalogReportReference
	history   []HistoryExample
	functions []ShownExample
}

struct SourceShape {
	file      string
	catalog   string
	namespace string
	keys      []string
	kinds     string
}

struct HistoryExample {
	committed     bool
	later         bool
	english_dirty bool
	catalog_dirty bool
	stale         bool
	pending       bool
}

struct ShownExample {
	text     string
	expected string
}

struct CatalogReportReference {
	locale  string
	missing []string
}

fn catalog_fixture() !CatalogFixture {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-catalog-freshness.json').to_string()
	data := json2.decode[CatalogFixture](raw, strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return data
}

fn test_pinned_roam_catalog_shape_and_untranslated_order() ! {
	pi := catalog_fixture()!
	assert pi.languages == roam_catalog_languages()
	assert pi.languages.len == 7 && pi.sources.len == 41 && pi.plugins.len == 44
	assert pi.reports.len == pi.languages.len
	mut sources := []CatalogSource{}
	mut entries := 0
	mut functions := 0
	for row in pi.sources {
		mut messages := map[string]CatalogWord{}
		assert row.keys.len == row.kinds.len && row.keys.len > 0
		for i, name in row.keys {
			assert row.kinds[i] in [`s`, `f`]
			if row.kinds[i] == `f` { functions++ }
			entries++
			messages[name] = CatalogWord{ text: 'source', is_function: row.kinds[i] == `f` }
		}
		sources << CatalogSource{
			file:      row.file
			catalog:   row.catalog
			namespace: row.namespace
			messages:  messages
		}
	}
	assert entries == 3420 && functions == 724
	mut counts := [0, 0, 0]
	for index, expected in pi.reports {
		locale := expected.locale
		assert pi.languages[index].locale == locale
		mut catalogs := []LocalizedCatalog{}
		mut damaged := []LocalizedCatalog{}
		for i, source in sources {
			mut words := map[string]CatalogWord{}
			for name, word in source.messages {
				words[name] = CatalogWord{ text: 'localized', is_function: word.is_function }
			}
			catalogs << LocalizedCatalog{ namespace: source.namespace, locale: locale, messages: words.clone() }
			name := pi.sources[i].keys[(i + index) % words.len]
			match (i + index) % 3 {
				0 { words.delete(name) }
				1 { words[name] = CatalogWord{} }
				else {
					words[name] = CatalogWord{ text: 'changed', is_function: !words[name].is_function }
				}
			}
			words['unused'] = CatalogWord{ text: 'extra key' }
			damaged << LocalizedCatalog{ namespace: source.namespace, locale: locale, messages: words }
		}
		assert review_catalogs(locale, sources, catalogs) == CatalogReview{}
		if index == 0 && os.getenv('HASHISH_CATALOG_FRESHNESS_BENCH') == '1' {
			measure_catalog_review(locale, sources, damaged, entries)
		}
		result := review_catalogs(locale, sources, damaged)
		assert result.missing.map(it.catalog + '.' + it.key) == expected.missing
		assert result.obsolete.len == sources.len
		for i, entry in result.missing {
			assert entry.file == sources[i].file && entry.namespace == sources[i].namespace
			assert entry.english == sources[i].messages[entry.key]
			assert result.obsolete[i] == ObsoleteWord{entry.namespace, 'unused'}
			counts[int(entry.problem)]++
		}
	}
	assert counts[0] + counts[1] + counts[2] == 287 && counts.all(it > 0)
	empty := review_catalogs('unknown', sources, [])
	assert empty.missing.len == 3420 && empty.missing.all(it.problem == .absent)
}

fn test_catalog_change_evidence_and_english_source_output() ! {
	pi := catalog_fixture()!
	assert pi.history.len == 16 && pi.functions.len == 6
	for row in pi.history {
		status := catalog_freshness(CatalogHistory{
			committed:     row.committed
			later:         row.later
			english_dirty: row.english_dirty
			catalog_dirty: row.catalog_dirty
		})
		assert status.stale == row.stale
		assert status.pending == row.pending
	}
	for item in pi.functions {
		assert CatalogWord{ text: item.text, is_function: true }.shown() == item.expected
		assert CatalogWord{ text: item.text }.shown() == item.text
	}
}

fn test_catalog_diagnostics_keep_extra_keys_separate_from_missing() {
	sources := [TranslationSource{
		plugin:    'owner'
		namespace: 'sample'
		catalogs:  [
			TranslationCatalog{
				locale:   'en'
				messages: {
					'title': 'Title'
					'tip':   'Tip'
					'go':    'Go'
				}
			},
			TranslationCatalog{
				locale:   'fr'
				messages: {
					'go': 'Aller'
				}
			},
		]
	}]
	patches := [
		TranslationPatch{
			locale:    'fr'
			namespace: 'sample'
			messages:  {
				'title': 'Titre'
			}
		},
		TranslationPatch{ locale: 'de', namespace: 'foreign' },
		TranslationPatch{
			locale:    'fr'
			namespace: 'sample'
			messages:  {
				'tip': ''
				'go':  ' '
				'old': 'Obsolete'
			}
		},
	]
	report := review_translation_patches('fr', sources, patches)
	assert report.duplicates == ['sample']
	assert report.unknown == ['foreign']
	assert report.wrong_locale == ['foreign']
	assert report.missing.map(it.key) == ['title', 'tip']
	assert report.missing.map(it.problem) == [CatalogProblem.absent, .empty]
	assert report.obsolete == [ObsoleteWord{'sample', 'old'}]
}

fn test_catalog_plugin_texts_match_locale_and_require_both_fields() ! {
	pi := catalog_fixture()!
	mut words := map[string]CatalogPluginText{}
	for name in pi.plugins {
		words[name] = CatalogPluginText{ title: 'Title', description: 'Description' }
	}
	for language in pi.languages {
		assert review_plugin_texts(language.locale, pi.plugins, language.locale, words) == PluginTextReview{}
	}
	words[pi.plugins[0]] = CatalogPluginText{ title: 'Title' }
	words[pi.plugins[1]] = CatalogPluginText{ description: 'Description' }
	words.delete(pi.plugins[2])
	words['other'] = CatalogPluginText{}
	result := review_plugin_texts('fr', pi.plugins, 'de', words)
	assert result.wrong_locale
	assert result.missing == pi.plugins[..3]
	assert result.obsolete == ['other']
}

// Time the in-memory review with the pinned English keys and the first
// locale's damaged shape. Parsing and creation of the fixture are excluded.
fn measure_catalog_review(locale string, sources []CatalogSource, catalogs []LocalizedCatalog, entries int) {
	mut ns := []i64{cap: 100}
	for i in 0 .. 110 {
		clock := time.new_stopwatch()
		result := review_catalogs(locale, sources, catalogs)
		elapsed := clock.elapsed().nanoseconds()
		assert result.missing.len == sources.len && result.obsolete.len == sources.len
		if i >= 10 { ns << elapsed }
	}
	mut ordered := ns.clone()
	ordered.sort()
	println(encode(json2.Any({
		'catalogs': json2.Any(sources.len)
		'keys':     entries
		'missing':  sources.len
		'obsolete': sources.len
		'warmup':   10
		'samples':  ns.len
		'p50Ns':    ordered[49]
		'p95Ns':    ordered[94]
		'p99Ns':    ordered[98]
		'ns':       json2.Any(ns.map(json2.Any(it)))
	})))
}
