module testing

import hashish.internal.model { encode, field, parse_json, str_field }
import json2

fn language_trace() ![]json2.Any {
	body := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-preference-contracts.json').to_string()
	doc := parse_json(body)!.as_map()
	assert str_field(doc, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	rows := field(doc, 'languageSteps').as_array()
	assert rows.len == 12
	return rows
}

fn test_page_language_follows_one_feed_and_rebinds_after_restart() ! {
	trace := language_trace()!
	for enabled in [false, true] {
		// The shipped plugin's manifest wins over its folder spelling.
		copy := if enabled {
			Plugin{ name: 'pi.chrome', repository: 'renamed' }
		} else {
			Plugin{ name: 'pi.preferences', repository: 'chrome' }
		}
		server := test_server(Options{
			built_in:  [Plugin{ name: 'pi.chrome' }]
			leave_out: ['pi.chrome']
			plugins:   [copy]
		})!
		defer { server.close() or {} }
		site := server.loopback(ListenerOptions{ preferences: true })!
		first := site.client('person', 'leo')!
		second := site.client('person', 'pat')!
		other := site.client('person', 'leo')!
		service := site.client('worker', 'leo')!
		leo := first.page_language()!
		pat := second.page_language()!
		worker := service.page_language()!
		settings := other.preference(language_key)!
		for step in trace {
			row := step.as_map()
			if field(row, 'enabled').bool() != enabled { continue }
			target := if str_field(row, 'kind') == 'worker' {
				worker
			} else if str_field(row, 'person') == 'pat' {
				pat
			} else {
				leo
			}
			value := field(row, 'value')
			mut accepted := true
			match str_field(row, 'op') {
				'choose' { target.choose(value) or { accepted = false } }
				'preference' { settings.set(1, value) or { accepted = false } }
				'read' {}
				else {
					assert false
				}
			}
			assert accepted == field(row, 'accepted').bool(), encode(step)
			assert encode(target.pick()!) == encode(field(row, 'pick')), encode(step)
			assert encode(leo.pick()!) == encode(field(row, 'leo')), encode(step)
			assert encode(pat.pick()!) == encode(field(row, 'pat')), encode(step)
			assert encode(field(settings.current()!.as_map(), 'value')) == encode(field(row, 'leo')), encode(step)
		}
		if _ := first.hold_following(locale_name, 1, locale_fingerprint(), {
			'person': json2.Any('pat')
		}, [0]) {
			assert false
		}
		assert worker.pick()! is json2.Null
		settings.close()!
		worker.close()!
		pat.close()!
		next := server.restart()!
		defer { next.close() or {} }
		if _ := leo.pick() {
			assert false
		}
		mut denied := false
		leo.choose('en') or { denied = true }
		assert denied
		fresh := next.loopback(ListenerOptions{ preferences: true })!
		current := fresh.client('person', 'leo')!.page_language()!
		if enabled {
			assert current.pick()!.str() == 'zh-Hant-419'
			assert fresh.client('person', 'pat')!.page_language()!.pick()!.str() == 'ja'
		} else {
			assert current.pick()! is json2.Null
		}
		current.close()!
	}
	println('Matched 12 Pi language observations with three refusals, restored both people and invalidated stale clients.')
}

fn test_language_without_preference_storage_is_read_only() ! {
	server := test_server(Options{ plugins: [Plugin{ name: 'pi.chrome' }] })!
	defer { server.close() or {} }
	mut fake := &PreferenceHub{ server: server }
	if _ := server.loopback(ListenerOptions{ objects: [locale_object(mut fake, true)] }) {
		assert false
	}
	site := server.loopback(ListenerOptions{})!
	lang := site.client('person', 'leo')!.page_language()!
	assert lang.pick()! is json2.Null
	mut denied := false
	lang.choose('es') or { denied = true }
	assert denied
	assert lang.pick()! is json2.Null
	lang.close()!
}
