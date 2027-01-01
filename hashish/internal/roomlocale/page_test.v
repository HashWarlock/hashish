module roomlocale

import hashish.internal.chord
import hashish.internal.model { encode, field, parse_json, str_field }
import json2
import time

fn page_settings(pick json2.Any, theme string) map[string]json2.Any {
	return {
		'pi.chrome.language': json2.Any({ 'version': json2.Any(1), 'value': pick, 'revision': 2 })
		'pi.chrome.theme':    json2.Any({ 'version': json2.Any(1), 'value': theme, 'revision': 1 })
	}
}

fn test_git_review_catalog_uses_both_pinned_keys_and_switches_languages() ! {
	source := parse_json($embed_file('@VMODROOT/hashish/internal/roomgit/testdata/pi-git-suites.json').to_string())!.as_map()
	assert str_field(source, 'revision') == catalogs()!.revision
	labels := field(source,'labels').as_map()
	assert labels.len == 2
	base := catalogs()!.words['en'].catalogs
	mut alternate := map[string]string{}
	for key, raw in labels {
		assert base['pi.git'][key] == raw.str()
		alternate[key] = 'xx ' + key
	}
	index := assemble('de', base, {'pi.git': alternate})!
	other := chord.create_language('de', index, ['de'])!
	for key, text in alternate { assert other.render('pi.git', key).text == text }
	for tag in offered {
		page := localized(tag, [])!
		assert str_field(page.labels, 'pi.git.failed').count('{words}') == 1
		assert str_field(page.labels, 'pi.git.badRevision') != ''
	}
}

fn test_tab_labels_have_safe_slots_and_can_be_replaced() ! {
	base := catalogs()!.words['en'].catalogs
	assert base['pi.layout'].len == 27
	mut alternate := map[string]string{}
	for key, _ in base['pi.layout'] { alternate[key] = 'xx ' + key }
	index := assemble('de', base, {'pi.layout': alternate})!
	replaced := chord.create_language('de', index, ['de'])!
	for key, text in alternate { assert replaced.render('pi.layout', key).text == text }
	for tag in offered {
		page := localized(tag, [])!
		for key in ['close', 'closeLatin'] {
			assert str_field(page.labels, 'pi.layout.' + key).count('{pane}') == 1
		}
		assert str_field(page.labels, 'pi.layout.openTabs').count('{count}') == 1
	}
}

fn test_page_matches_pinned_offers_and_every_rendered_label() ! {
	all := catalogs()!
	assert all.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	custom := native_words()!
	mut count := 0
	for tag in offered {
		expected := all.dictionaries(tag, custom)!
		assert expected.len == 10
		page := localized(tag, [])!
		assert page.locale == tag && page.dir == 'ltr'
		assert page.options.len == offered.len
		for i, option in page.options {
			assert str_field(option.as_map(), 'value') == offered[i]
			assert str_field(option.as_map(), 'label') == all.words[offered[i]].name
		}
		for namespace, messages in expected {
			for key, text in messages {
				assert text != '' && str_field(page.labels, namespace + '.' + key) == text, tag + '/' + key
				count++
			}
		}
		assert page.labels.len == 110
	}
	assert count == 880
}

fn test_pinned_picker_device_fallback_and_withdrawal() ! {
	input := $embed_file('@VMODROOT/hashish/internal/roomlocale/testdata/pi-application-translations.json').to_string()
	fixtures := parse_json(input)!.as_map()
	rows := field(fixtures, 'cases').as_array()
	assert rows.len == 21
	for row in rows {
		f := row.as_map()
		hints := device({ 'uiLanguages': field(f, 'preferred') })!
		settings := page_settings(field(f, 'pick'), 'dark')
		reply := page(hints, true, settings)!.as_map()
		assert str_field(reply, 'locale') == str_field(f, 'locale'), encode(row)
		assert str_field(reply, 'formats') == str_field(f, 'formats'), encode(row)
		assert str_field(reply, 'scheme') == 'dark'
		picker := field(reply, 'settings').as_map()
		assert str_field(picker, 'selected') == str_field(f, 'selected'), encode(row)
		assert field(picker, 'unavailable').bool() == field(f, 'unavailable').bool(), encode(row)
	}
	all := catalogs()!
	extra := native_words()!
	base := all.dictionaries('en', extra)!
	withdrawals := field(fixtures, 'labels').as_array()
	assert withdrawals.len == 70
	for row in withdrawals {
		f := row.as_map()
		tag := str_field(f, 'locale')
		namespace := str_field(f, 'namespace')
		mut changed := all.dictionaries(tag, extra)!
		changed.delete(namespace)
		lang := chord.create_language(tag, assemble(tag, base, changed)!, [])!
		render := lang.render(namespace, str_field(f, 'key'))
		assert render.text == str_field(f, 'text')
		assert render.reports.len == 1 && render.reports[0].kind == 'fallback'
		for other, words in changed {
			if other == namespace { continue }
			key := words.keys()[0]
			assert lang.render(other, key).text == words[key]
		}
	}
}

fn test_only_bounded_hints_and_authorized_compatible_snapshots_affect_display() ! {
	assert !device(map[string]json2.Any{})!.requested
	for raw in ['null', '1', '"de"', '[1]', '["../de"]', '["fr",""]',
		'["' + 'a'.repeat(256) + '"]', '[' + '"de",'.repeat(16) + '"en"]'] {
		if _ := device({ 'uiLanguages': parse_json(raw)! }) { assert false, raw }
	}
	input := device({ 'uiLanguages': parse_json('["bogus-","de-de","de-DE","zh-Hant"]')! })!
	assert input.preferred == ['de-DE','zh-Hant']
	for old in [false, true] {
		mut private := page_settings('ko', 'dark')
		if old { private['pi.chrome.theme'] = json2.Any({ 'version': json2.Any(2) }) }
		result := page(input, old, private)!.as_map()
		assert 'settings' !in result
		assert str_field(result, 'locale') == 'de'
		assert str_field(result, 'scheme') == 'system'
	}
	assert 'settings' !in page(input, true, map[string]json2.Any{})!.as_map()
	for theme in ['system','dark','light','other'] {
		result := page(input, true, page_settings(json2.null, theme))!.as_map()
		assert str_field(result, 'scheme') == if theme == 'other' { 'system' } else { theme }
		assert str_field(field(result, 'labels').as_map(), 'pi.chrome.browserLanguage') == 'Browsersprache'
	}
}

fn test_measure_localized_page_with_all_labels() ! {
	mut times := []i64{}
	mut sizes := []int{}
	for i in 0 .. 110 {
		tag := offered[i % offered.len]
		settings := page_settings(tag, 'system')
		timer := time.new_stopwatch()
		reply := page(Device{true, ['de-DE']}, true, settings)!
		wire := encode(reply)
		elapsed := timer.elapsed().microseconds()
		assert str_field(reply.as_map(), 'locale') == tag
		if i < 10 { continue }
		times << elapsed
		sizes << wire.len
	}
	times.sort()
	sizes.sort()
	println('100 localized pages including JSON in us p50=${times[49]} p95=${times[94]} p99=${times[98]} bytes=${sizes[0]}..${sizes[99]}')
}
