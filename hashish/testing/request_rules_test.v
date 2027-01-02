module testing

import hashish.internal.model { encode, sha }
import json2
import strings
import time

struct RequestExample {
	rule   string
	tally  string
	result string
}

struct RequestRulesRef {
	revision string
	cases    []string
	calls    []RequestExample
	probes   int
	grid     string
}

fn test_request_rules_at_pin() ! {
	ref := json2.decode[RequestRulesRef]($embed_file('testdata/request_rules.json').to_string(),
		strict: true
	)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.cases.len == 4 && ref.calls.len == 11
	for sample in ref.calls {
		assert resolve_request(sample.rule, sample.tally)! == sample.result
	}
	rules := ['{"kind":"first"}', '{"kind":"quorum","needs":2}', '{"kind":"everyone"}',
		'{"kind":"majority","field":"vote"}'].map(thing_args(it)!)
	votes := ['null', 'null', 'false', 'true', 'null', '0', '"0"', '{}'].map(thing_json(it)!)
	mut grid := strings.new_builder(2000000)
	mut probes := 0
	mut bound := 1
	mut clock := time.new_stopwatch()
	for n in 0 .. 5 {
		mut people := []json2.Any{}
		for i in 0 .. n { people << json2.Any(i.str()) }
		for code in 0 .. bound {
			mut responses := []json2.Any{}
			mut x := code
			for person in people {
				index := x % 8
				x /= 8
				if index == 0 { continue }
				mut entry := {
					'kind':   json2.Any(if index == 1 { 'decline' } else { 'answer' })
					'person': person
				}
				if index > 1 {
					entry['answer'] = json2.Any({
						'vote': votes[index]
					})
				}
				responses << json2.Any(entry)
			}
			for removed in 0 .. 3 {
				for rule in rules {
					grid.writeln(encode(request_resolution(rule, people, removed, responses)!))
					probes++
				}
			}
		}
		bound *= 8
	}
	assert probes == 56172 && probes == ref.probes
	assert sha(grid.str()) == ref.grid
	println('PASS request rules 4 callbacks 11 examples ${probes} decisions ${clock.elapsed().milliseconds()} ms')
}

fn test_request_rules_refuse_forged_or_duplicate_responses_and_invalid_thresholds() ! {
	for replies in ['[{"kind":"answer","person":"z","answer":true}]',
		'[{"kind":"decline","person":"b"},{"kind":"decline","person":"b"}]',
		'[{"kind":"decline","person":"a","answer":true}]'] {
		if _ := resolve_request('{"kind":"first"}', '{"addressees":["a","b"],"responses":${replies},"expired":false}') {
			assert false
		}
	}
	for rule in ['{"kind":"quorum","needs":0}', '{"kind":"quorum","needs":1.5}',
		'{"kind":"majority","field":""}', '{"kind":"custom"}', '{"kind":"everyone","needs":1}'] {
		if _ := resolve_request(rule, '{"addressees":[],"responses":[],"expired":true}') {
			assert false
		}
	}
}
