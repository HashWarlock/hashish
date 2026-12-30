module testing

import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2

// The four data-only Pi request rules. One latest response per member.
// A JSON null return means the request is pending, distinct from a
// majority with no possible winner and from a winning literal null vote.
pub fn resolve_request(rule string, tally string) !string {
	r := thing_args(rule)!
	t := thing_args(tally)!
	if field(t, 'expired') !is bool || field(t, 'addressees') !is []json2.Any
		|| field(t, 'responses') !is []json2.Any || t.len != 3 + int('removed' in t) {
		return error('invalid/tally')
	}
	removed := people_time(t['removed'] or { json2.Any(0) })!
	if removed > 4096 { return error('invalid/tally') }
	result := request_resolution(r, field(t, 'addressees').as_array(), int(removed), field(t, 'responses').as_array())!
	return encode(result)
}

fn request_resolution(rule map[string]json2.Any, people []json2.Any, removed int, responses []json2.Any) !json2.Any {
	mode := ['first', 'quorum', 'everyone', 'majority'].index(str_field(rule, 'kind')) + 1
	name := str_field(rule, 'field')
	mut needs := i64(0)
	if mode == 2 { needs = people_time(field(rule, 'needs'))! }
	if mode == 0 || rule.len != 1 + int(mode == 2 || mode == 4) || (mode == 2 && needs == 0)
		|| (mode == 4 && name == '') || people.len > 4096 || responses.len > people.len {
		return error('invalid/rule')
	}
	mut remaining := map[string]bool{}
	for id in people {
		if id !is string || id.str() == '' || id.str() in remaining {
			return error('invalid/tally')
		}
		remaining[id.str()] = true
	}
	mut answers := 0
	mut high := 0
	mut votes := map[string]int{}
	mut winner := json2.Any(json2.null)
	for response in responses {
		row := response.as_map()
		person := str_field(row, 'person')
		if person !in remaining { return error('invalid/tally') }
		remaining.delete(person)
		if str_field(row, 'kind') == 'decline' {
			if row.len != 2 + int('why' in row) || ('why' in row && field(row, 'why') !is string) {
				return error('invalid/tally')
			}
			continue
		}
		if str_field(row, 'kind') != 'answer' || row.len != 3 || 'answer' !in row {
			return error('invalid/tally')
		}
		answers++
		if mode != 4 || high * 2 > people.len + removed { continue }
		answer := field(row, 'answer')
		if answer !is map[string]json2.Any { continue }
		value := answer.as_map()[name] or { continue }
		if value is []json2.Any || value is map[string]json2.Any { continue }
		// JS Map groups equivalent numeric literals, including both zeroes.
		mut key := encode(value)
		if value !is string && value !is bool && key != 'null' {
			number := key.f64()
			key = if number == 0 { '0' } else { number.str() }
		}
		votes[key]++
		if votes[key] > high {
			high = votes[key]
			winner = value
		}
	}
	threshold := if needs > 4096 { 4097 } else { int(needs) }
	decision := contracts.request_decision(mode, people.len, removed, responses.len, answers, high, threshold)
	mut result := json2.Any(json2.null)
	match decision {
		0 { return result }
		1 {
			first := responses[0].as_map()
			if str_field(first, 'kind') == 'decline' {
				mut declined := {
					'kind': json2.Any('declined')
					'by':   field(first, 'person')
				}
				if 'why' in first { declined['why'] = field(first, 'why') }
				return json2.Any(declined)
			}
			result = field(first, 'answer')
		}
		2 { result = json2.Any({
			'answered': json2.Any(answers)
		}) }
		3 { result = json2.Any({
			'value': winner
			'count': json2.Any(high)
		}) }
		4 { result = json2.Any({
			'value': json2.Any(json2.null)
		}) }
		else { return error('invalid/tally') }
	}
	return json2.Any({
		'kind':   json2.Any('resolved')
		'result': result
	})
}
