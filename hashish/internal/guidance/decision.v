module guidance

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { sorted_keys, strings_any }
import json2

struct Candidate {
	rule     Review
	priority int
	order    int
}

fn compare_guidance_candidates(a &Candidate, b &Candidate) int {
	if a.priority != b.priority { return b.priority - a.priority }
	if a.order != b.order { return b.order - a.order }
	return compare_strings(a.rule.id, b.rule.id)
}

// Only exact catalog identifiers in brackets select a control. Work is
// linear in the input bytes. Never retain unknown text or combine distinct
// excerpts. Process the objective first so later facts cannot displace it.
fn collect_citations(text string, index Index, source string, mut cited map[string]string) {
	if !text.contains('[') { return }
	mut start := -1
	for i, ch in text {
		if ch == `[` {
			start = i + 1
		} else if ch == `]` && start >= 0 {
			id := text[start..i].to_lower_ascii()
			if id in index.by_id && id !in cited { cited[id] = source }
			start = -1
		}
	}
}

fn candidate(rule Review, priority int, source string) Candidate {
	level, order := contracts.guidance_citation(priority, source == 'outcome', source == 'fact')
	return Candidate{rule, level, order}
}

// A recommendation can only ask for evidence. Broker decisions, node
// checks, human review and exit conditions remain independently required.
pub fn decide(stage string, kind string, outcome string, facts []string) !json2.Any {
	if !contracts.guidance_inputs(stage, kind, outcome.len, facts.len)
		|| !utf8.validate_str(outcome) || outcome.trim_space() == '' {
		return error('Invalid guidance stage, node kind, outcome or fact count')
	}
	phase := stage_topic[stage] or { return error('Missing stage guidance') }
	node := node_topic[kind] or { return error('Missing node guidance') }
	mut seeds := {
		phase: true
		node:  true
	}
	index := standards()!
	mut cited := map[string]string{}
	collect_citations(outcome, index, 'outcome', mut cited)
	recognize(outcome, mut seeds)
	for fact in facts {
		if fact.len > 4096 || !utf8.validate_str(fact) {
			return error('Expected UTF-8 guidance facts of up to 4096 bytes each')
		}
		collect_citations(fact, index, 'fact', mut cited)
		recognize(fact, mut seeds)
	}
	mut remaining := cited.clone()
	if cited.len > 0 {
		seeds['catalog-citation'] = true
		for rule in reviews {
			if rule.id in cited {
				seeds[rule.topic] = true
				remaining.delete(rule.id)
			}
		}
	}
	state := expand(seeds)!
	mut candidates := []Candidate{}
	for rule in reviews {
		topic := rule.topic
		priority := contracts.guidance_priority(topic == phase || topic == node, stage in rule.stages,
			topic in seeds, topic in state.known && topic !in seeds)
		if priority > 0 { candidates << candidate(rule, priority, cited[rule.id]) }
	}
	for id, source in remaining {
		control := index.controls[index.by_id[id]]
		candidates << candidate(family_review(control)!, 0, source)
	}
	candidates.sort_with_compare(compare_guidance_candidates)
	mut chosen := map[string]bool{}
	mut items := []json2.Any{}
	mut explicit_selected := 0
	for candidate in candidates {
		rule := candidate.rule
		if !contracts.guidance_take(candidate.priority, rule.id in chosen, items.len) { continue }
		position := index.by_id[rule.id] or { return error('Missing standards citation') }
		mut item := index.controls[position].citation()
		item['priority'] = candidate.priority
		item['reviewType'] = if rule.topic == 'catalog-citation' { 'family' } else { 'control' }
		item['explicit'] = rule.id in cited
		if source := cited[rule.id] {
			item['citationSource'] = source
			explicit_selected++
		}
		item['signals'] = strings_any([rule.topic])
		item['question'] = rule.question
		item['guardrail'] = rule.guardrail
		item['rationale'] = rule.rationale
		items << json2.Any(item)
		chosen[rule.id] = true
	}
	return {
		'advisory':         json2.Any(true)
		'catalogDigest':    catalog_digest()
		'stage':            stage
		'kind':             kind
		'seeds':            strings_any(sorted_keys(seeds.keys()))
		'signals':          strings_any(sorted_keys(state.known.keys()))
		'derivations':      state.derivations
		'iterations':       state.iterations
		'maxIterations':    max_iterations
		'matches':          candidates.len
		'explicitMatches':  cited.len
		'explicitSelected': explicit_selected
		'truncated':        candidates.len > items.len
		'considerations':   items
		'escalation':       'Attach current evidence for each applicable guardrail. If evidence is missing or conflicting, pause and refer the outcome to the security owner. Keep all policy gates in force.'
	}
}
