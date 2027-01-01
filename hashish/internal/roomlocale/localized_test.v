module roomlocale

import crypto.sha256
import json2
import math
import time

struct LocaleReference {
	revision string
	checks   map[string]ProfileCheck
	examples []LocalizedCase
}

struct ProfileCheck {
	digests map[string]string
	plugins string
}

struct LocalizedCase {
	locale    string
	namespace string
	key       string
	args      []json2.Any
	value     string
}

fn catalog_inputs(ns string, key string, shape string, j int) []json2.Any {
	texts := ['', 'Run', '計画', 'Ready?']
	numbers := [0, 1, 3, 12345]
	names := [json2.Any('A'), json2.Any('B'), json2.Any('C')]
	mut args := []json2.Any{}
	for kind in shape {
		match kind {
			`*` {
				for item in names[..j] { args << item }
			}
			`n` { args << json2.Any(numbers[j]) }
			`?` { args << if j == 0 { json2.Any(json2.null) } else { json2.Any(numbers[j]) } }
			`l` {
				if ns == 'pi.home' && key == 'tagline' {
					args << json2.Any([json2.Any('A'), json2.Any('Brève'), json2.Any('文')])
				} else {
					args << json2.Any(names[..j].clone())
				}
			}
			`r` { args << json2.Any(if j % 2 == 0 { 'first' } else { 'later' }) }
			`b` { args << json2.Any(j % 2 == 0) }
			`d` { args << json2.Any(['date', 'time', 'year', 'time'][j]) }
			`s` {
				args << json2.Any(if ns == 'pi.radius' && key in ['lastSeen', 'expires'] {
					'2026-11-03T14:05:06Z'
				} else {
					texts[j]
				})
			}
			else { panic('Unsupported message signature') }
		}
	}
	return args
}

fn catalog_digest(parts []string) string {
	return sha256.sum256(parts.join('\x00').bytes()).hex()
}

fn test_every_localized_message_and_description_matches_pi() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/roomlocale/testdata/localized.json').to_string()
	expected := json2.decode[LocaleReference](raw, strict: true)!
	assert expected.examples.len == 523
	assert expected.checks.keys().sorted() == offered
	mut probes, functions, keys, labels, assertions, errors := 0, 0, 0, 0, 0, 0
	for locale in offered {
		timer := time.new_stopwatch()
		reader := plugin_reader(locale, [])!
		load_us := timer.elapsed().microseconds()
		assert reader.locale == locale
		assert reader.original.revision == expected.revision
		assert reader.namespaces().len == 41
		assert reader.selected.plugins.len == 44
		check := expected.checks[locale]
		mut details := []string{}
		for id in reader.selected.plugins.keys().sorted() {
			info := reader.description(id)!
			assert info.title != '' && info.description != ''
			details << [id, info.title, info.description]
			labels++
		}
		assert catalog_digest(details) == check.plugins
		for ns in reader.namespaces() {
			language := reader.language(ns)!
			words := reader.selected.catalogs[ns]
			original := reader.original.catalogs[ns]
			assert words.calls.keys().sorted() == original.calls.keys().sorted()
			assert words.literals.keys().sorted() == original.literals.keys().sorted()
			mut all := words.calls.keys()
			all << words.literals.keys()
			all.sort()
			mut parts := []string{}
			for key in all {
				keys++
				if call := words.calls[key] {
					functions++
					assert call.shape == original.calls[key].shape
					for j in 0 .. 4 {
						args := catalog_inputs(ns, key, call.shape, j)
						value := language.text(key, args) or {
							eprintln('ERROR ${locale} ${ns} ${key} ${j} ${args} ${err}')
							errors++
							''
						}
						parts << value
						probes++
					}
				} else {
					parts << language.text(key, [])!
				}
			}
			if catalog_digest(parts) != check.digests[ns] {
				eprintln('DIFF ${locale} ${ns}')
				errors++
			}
			for row in expected.examples {
				if locale != row.locale || ns != row.namespace { continue }
				got := language.text(row.key, row.args)!
				if got != row.value {
					eprintln('EXAMPLE ${locale} ${ns}.${row.key} ${row.args} [${row.value}] got [${got}]')
					errors++
				}
				assertions++
			}
		}
		println('${locale} loaded in ${load_us} us, replay ${timer.elapsed().milliseconds()} ms')
	}
	println('${keys} keys, ${functions} functions, ${probes} calls, ${labels} descriptions, ${assertions} additional cases')
	assert errors == 0
	assert keys == 27360 && functions == 5792
	assert probes == 23168 && labels == 352
	assert assertions == expected.examples.len
}

fn isolated_language(tag string) !PluginLanguage {
	reader := plugin_reader(tag, [])!
	return reader.language('pi.transcript')!
}

fn test_language_views_are_independent_and_invalid_input_is_private() ! {
	de := isolated_language('de-DE')!
	ja := isolated_language('ja')!
	assert de.cost_figure(12.4)! == '12,40 \$'
	assert ja.cost_figure(12.4)! == '\$12.40'
	assert de.cost_figure(12.4)! == '12,40 \$'
	reader := plugin_reader('absent!', ['fr-CA', 'ja'])!
	assert reader.locale == 'fr'
	assert reader.language('pi.unknown') == none
	assert reader.description('pi.unknown') == none
	assert reader.language('pi.things.page')!.text('days', [json2.Any(0)])! == '0 jour'
	assert plugin_reader('', ['nl-NL'])!.locale == 'en'
	assert plugin_reader('', ['zh-TW'])!.locale == 'zh-Hant'
	assert de.text('costCents', [json2.Any('12.4')]) == none
	assert de.text('tokenCount', [json2.Any(math.inf(1))]) == none
	assert de.text('sentToday', [json2.Any(i64(253402300800000))]) == none
	assert de.text('costCents', []) == none
	assert de.text('costCents', [json2.Any(1), json2.Any(1)]) == none
	assert de.text('unknown_private_key', []) == none
	assert de.text('stepTime', [json2.Any(-1)]) == none
	assert de.text('uploadUnheld', [json2.Any([json2.Any('p'.repeat(4097))])]) == none
	assert de.text('joined', [json2.Any([json2.Any(1)])]) == none
	providers := reader.language('pi.providers')!
	assert providers.text('headerMissing', []) == none
	assert providers.text('headerMissing', [json2.Any('header'), json2.Any(false)]) == none
	assert providers.text('keyMissing', []json2.Any{len: 33, init: json2.Any('A')}) == none
	assert providers.text('keyMissing', [json2.Any('ONE'), json2.Any('TWO')])!.contains('ONE et TWO')
	assert reader.language('pi.commands')!.text('resultTime', [json2.Any(0), json2.Any('unknown')]) == none
}

fn test_measure_localized_plugin_view() ! {
	lang := isolated_language('de')!
	mut ns := []i64{}
	for i in 0 .. 1100 {
		timer := time.new_stopwatch()
		value := lang.cost_figure(1234)!
		elapsed := timer.elapsed().nanoseconds()
		assert value == '1,2 Tsd. \$'
		if i >= 100 { ns << elapsed }
	}
	ns.sort()
	println('1000 warm localized prices in ns p50=${ns[499]} p95=${ns[949]} p99=${ns[989]}')
}
