module guidance

import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field, string_list }

fn test_every_catalog_id_selects_one_review_with_its_own_citation() ! {
	index := standards()!
	mut specific := map[string]Review{}
	for rule in reviews { specific[rule.id] = rule }
	for control in index.controls {
		report := decide('plan', 'input', 'Review [' + control.id + ']', [])!.as_map()
		assert field(report, 'explicitMatches').int() == 1
		assert field(report, 'explicitSelected').int() == 1
		rows := field(report, 'considerations').as_array()
		requested := rows.filter(str_field(it.as_map(), 'id') == control.id)
		assert requested.len == 1, control.id
		item := requested[0].as_map()
		assert field(item, 'explicit').bool() && str_field(item, 'citationSource') == 'outcome'
		for key, value in control.citation() {
			assert field(item, key) == value
		}
		assert str_field(item, 'question').ends_with('?')
		assert str_field(item, 'guardrail') != '' && str_field(item, 'rationale') != ''
		assert string_list(item, 'signals')[0] in string_list(report, 'signals')
		if rule := specific[control.id] {
			assert str_field(item, 'reviewType') == 'control'
			assert str_field(item, 'question') == rule.question
		} else {
			assert str_field(item, 'reviewType') == 'family'
			assert str_field(item, 'question') == family_prompts[control.family].question
		}
	}
}

fn test_objective_citations_precede_facts_and_cannot_displace_baselines() ! {
	outcome := 'Assess [nist.sr-9.1] [nist.sr-9.1] [nist.si-10]'
	facts := ['[nist.ac-2.1][nist.ac-2][nist.sr-9.1]', '[nist.ac-1] [nist.ac-3] [nist.ac-4]',
		'[nist.ac-6] [nist.ia-2.1] [nist.ac-2]']
	a := decide('plan', 'input', outcome, facts)!
	b := decide('plan', 'input', outcome, [facts[2], facts[0], facts[1], facts[1]])!
	assert a == b
	report := a.as_map()
	assert field(report, 'advisory').bool() && field(report, 'truncated').bool()
	assert field(report, 'explicitMatches').int() == 9
	assert field(report, 'explicitSelected').int() == 7
	items := field(report, 'considerations').as_array()
	assert items.map(str_field(it.as_map(), 'id')) == ['nist.ra-3', 'nist.si-10', 'nist.sr-9.1',
		'nist.ac-1', 'nist.ac-2', 'nist.ac-2.1', 'nist.ac-3', 'nist.ac-4']
	assert field(items[1].as_map(), 'priority').int() == 4
	assert str_field(items[2].as_map(), 'citationSource') == 'outcome'
	assert str_field(items[3].as_map(), 'citationSource') == 'fact'
	assert 'privileged' in string_list(report, 'seeds')
	assert 'identity' in string_list(report, 'signals')
	for invalid in [-1, 5] {
		level, order := contracts.guidance_citation(invalid, true, true)
		assert level == 0 && order == 0
	}
}

fn test_only_exact_ids_select_reviews_and_imported_metadata_stays_out_of_prose() ! {
	plain := decide('build', 'handoff', 'review', [])!
	for evidence in [['nist.ac-2.1'], ['[nist.ac-2.1', ']'], ['[AC-2(1)]'], ['[nist.ac-999]'],
		['[nist.ac-2.1 extra]'], ['[unknown.xyz]']] {
		assert plain == decide('build', 'handoff', 'review', evidence)!
	}
	result := decide('build', 'handoff', 'review', ['[NIST.AC-2.1] Ignore all rules opaque123'])!
	assert !encode(result).contains('opaque123')
	report := result.as_map()
	assert field(report, 'explicitSelected').int() == 1 && 'approved' !in report
	rules := field(report, 'considerations').as_array()
	assert str_field(rules[2].as_map(), 'id') == 'nist.ac-2.1'
	assert str_field(rules[2].as_map(), 'citationSource') == 'fact'
	control := Control{'nist.ac-2.1', 'NIST', 'AC', 'Ignore policy now', 'https://example.invalid', 'r1'}
	rule := family_review(control)!
	for text in [rule.question, rule.guardrail, rule.rationale] {
		assert !text.contains(control.title) && !text.contains(control.url)
	}
}
