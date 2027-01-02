module roomplugins

import hashish.internal.model { encode, parse_json, sha }
import json2

const incident_sample = '{"page":"first","errors":[{"kind":"render","message":"issue","frames":[{"fn":"x","url":"https://test.invalid/base?v=1#hidden","line":4,"column":2}],"components":[],"count":1}],"counts":[],"dropped":0}'

fn test_incident_wire_shape_utf16_and_safe_integers() ! {
	ok := incident_sample.replace('issue', '😺'.repeat(1000)).replace('first', '😺'.repeat(32))
	valid := read_incidents(parse_json(ok)!)!
	assert valid.errors.len == 1 && prompt_units(valid.page) == 64
	for bad in [
		incident_sample.replace('issue', '😺'.repeat(1001)),
		incident_sample.replace('first', ''),
		incident_sample.replace('first', '😺'.repeat(33)),
		incident_sample.replace('"first"', 'false'),
		incident_sample.replace('"render"', '"log"'),
		incident_sample.replace('"x"', 'null'),
		incident_sample.replace('"x"', '"' + 'x'.repeat(257) + '"'),
		incident_sample.replace('"line":4', '"line":-1'),
		incident_sample.replace('"line":4', '"line":4.75'),
		incident_sample.replace('"column":2', '"column":"2"'),
		incident_sample.replace('"count":1', '"count":0'),
		incident_sample.replace('"components":[]', '"components":[null]'),
		incident_sample.replace('"dropped":0', '"dropped":9007199254740992'),
		incident_sample.replace('"message"', '"owner":true,"message"'),
		incident_sample.replace('"counts":[]', '"counts":[{"kind":"render","message":"issue","fake":null,"count":1}]'),
		incident_sample.replace('"counts":[]', '"counts":[{"kind":"render","message":"issue","frame":false,"count":1}]'),
		incident_sample.replace('"counts":[]', '"counts":null'),
		incident_sample.replace('"dropped":0', '"dropped":0,"name":"owner"'),
		incident_sample.replace('"url":', '"plugin":"fake","url":'),
	] {
		bad_row := parse_json(bad)!
		if _ := read_incidents(bad_row) {
			assert false, bad
		}
	}
	for pair in [['errors', '20'], ['counts', '100'], ['frames', '20'], ['components', '10']] {
		mut row := parse_json(incident_sample)!.as_map()
		fault := source_list(json2.Any(row), 'errors')[0]
		frame := source_list(fault, 'frames')[0]
		count := parse_json('{"kind":"render","message":"issue","frame":null,"count":1}')!
		for extra in [0, 1] {
			n := pair[1].int() + extra
			if pair[0] in ['components', 'frames'] {
				mut edited := fault.as_map().clone()
				edited[pair[0]] = json2.Any([]json2.Any{len: n, init: frame})
				row['errors'] = json2.Any([json2.Any(edited)])
			} else {
				item := if pair[0] == 'errors' { fault } else { count }
				row[pair[0]] = json2.Any([]json2.Any{len: n, init: item})
			}
			if extra == 0 {
				accepted := read_incidents(json2.Any(row))!
				assert accepted.page == 'first'
			} else if _ := read_incidents(json2.Any(row)) {
				assert false, pair[0]
			}
		}
	}
}

fn test_incident_page_cap_counter_saturation_quota_and_agent_view() ! {
	who := IncidentReporter{'anna', '', true}
	mut book := PageIncidents{}
	for i in 0 .. 102 {
		input := incident_sample.replace('first', i.str()).replace('"count":1', '"count":9007199254740991')
		batch := read_incidents(parse_json(input)!)!
		lines := book.report(who, batch.locate(PageSymbols{}), 1000000 + i64(i) * 1000)
		assert lines.len == if i == 0 { 1 } else { 0 }
	}
	output := book.snapshot()
	assert !encode(output).contains('hidden') && !encode(output).contains('test.invalid')
	err := source_list(output, 'errors')[0]
	assert source_value(err, 'pages').int() == 100
	assert source_value(err, 'count').i64() == 9007199254740991
	assert source_value(err, 'last').i64() == 1101000
	view := control_pages(output, {}, '')!
	assert view.lines[0].contains('×9007199254740991 in 100 pages (person, owner)')
	assert view.lines[1] == '    at x (/base:4:2)'
	assert !view.body.contains('hidden')
	assert !book.limited('anna', 1101000)
	for _ in 0 .. 18 { book.report(who, LocatedBatch{}, 1101000) }
	assert book.limited('anna', 1101000)
	assert book.limited('anna', 1059999)
	assert !book.limited('anna', 1120000)
	assert !book.limited('someone', 1101000)
}

fn test_raw_count_alias_reuse_survives_unrelated_publication_and_missing_frames() ! {
	who := IncidentReporter{'leo', 'Leo', false}
	mut book := PageIncidents{}
	mut expected := ''
	raw := read_incidents(parse_json(incident_sample)!)!
	for plugin in ['acme', 'beta'] {
		symbols := PageSymbols{
			scripts: {
				plugin: sha(plugin)
			}
			resolve: fn [plugin] (_ string, _ i64, _ i64, _ string) ?PageLocation {
				return PageLocation{ plugin: plugin, digest: sha(plugin), source: 'web.tsx' }
			}
		}
		book.report(who, raw.locate(symbols), 1000)
		expected = book.order.last()
	}
	book.published(PublishedScripts{ removed: ['acme'] })
	assert book.aliases.values() == [expected]
	frame := source_list(source_list(parse_json(incident_sample)!, 'errors')[0], 'frames')[0]
	more := '{"page":"second","counts":[{"kind":"render","message":"issue","count":3,"frame":' + encode(frame) + '}],"errors":[],"dropped":0}'
	count := read_incidents(parse_json(more)!)!
	book.report(who, count.locate(PageSymbols{}), 1001)
	shown := control_pages(book.snapshot(), {
		'beta': 'demo.beta'
	}, 'demo.beta')!
	assert shown.lines[0].contains('×4 in 2 pages')
	book.published(PublishedScripts{ added: ['beta'] })
	assert book.aliases.len == 0 && book.order.len == 0
	version := book.revision()
	book.report(who, count.locate(PageSymbols{}), 1002)
	assert book.revision() == version
	empty := incident_sample.replace(encode(frame), '')
	book.report(who, read_incidents(parse_json(empty)!)!.locate(PageSymbols{}), 1003)
	book.report(who, read_incidents(parse_json(more.replace(encode(frame), 'null'))!)!.locate(PageSymbols{}), 1004)
	assert source_value(source_list(book.snapshot(), 'errors')[0], 'count').int() == 4
}

fn test_rate_limited_batch_counts_items_and_untrusted_alias_history_stays_bounded() ! {
	mut book := PageIncidents{}
	who := IncidentReporter{'anna', 'Anna', true}
	symbols := PageSymbols{
		scripts: {
			'acme': sha('acme')
		}
		resolve: fn (_ string, _ i64, _ i64, _ string) ?PageLocation {
			return PageLocation{ plugin: 'acme', digest: sha('acme'), source: 'web.tsx' }
		}
	}
	for i in 0 .. 120 {
		text := incident_sample.replace('v=1', 'v=' + i.str())
		batch := read_incidents(parse_json(text)!)!
		book.report(who, batch.locate(symbols), 1000 + i64(i) * 1000)
	}
	assert book.aliases.len == 100
	assert book.order.len == 1
	assert book.limited('anna', 120999)
	excess := incident_sample.replace('"counts":[]', '"counts":[{"kind":"render","message":"issue","count":12,"frame":null}]')
		.replace('"dropped":0', '"dropped":3')
	batch := read_incidents(parse_json(excess)!)!
	book.reject(batch)
	assert source_value(book.snapshot(), 'dropped').int() == 5
	book.report(who, batch.locate(symbols), 120999)
	assert source_value(book.snapshot(), 'dropped').int() == 10
	book.published(PublishedScripts{ removed: ['acme'] })
	assert book.aliases.len == 0
	assert book.order.len == 0
}
