module roomsearch

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.nativeicu

const no_score = f64(1e30)

struct ModelWord {
	text string
	chars []string
	stem string
}

struct ModelTerm {
	word ModelWord
	swapped ModelWord
}

struct ScoredMatch {
	entry &ListedModel
	group &PickerGroup
	rank  int
	score f64
	order int
}

fn model_word(text string, stem string) ModelWord {
	return ModelWord{text, text.runes().map(it.str()), stem}
}

// Permit an adjacent version on either side of an ASCII stem. A dotted
// version remains one folded term, so 5.5 cannot match one occurrence of 5.
fn model_term(text string) ModelTerm {
	digits := text[0].is_digit()
	mut at := 0
	for at < text.len && (if digits { text[at].is_digit() } else { text[at] in 97 .. 123 }) { at++ }
	if at > 0 && at < text.len {
		a, b := text[..at], text[at..]
		if digits && b.bytes().all(it in 97 .. 123) {
			return ModelTerm{model_word(text, ''), model_word(b + a, b)}
		}
		if !digits && b.bytes().all(it.is_digit()) {
			return ModelTerm{model_word(text, a), model_word(b + a, '')}
		}
	}
	return ModelTerm{word: model_word(text, '')}
}

fn model_terms(query string) ![]ModelTerm {
	if query.len > 8192 || !utf8.validate_str(query) { return error(picker_error) }
	mut terms := []ModelTerm{}
	mut start := 0
	runes := query.runes()
	for i in 0 .. runes.len + 1 {
		if i != runes.len && runes[i] != `/` && !query_space(runes[i]) { continue }
		if i > start {
			value := nativeicu.picker_text(runes[start..i].string())!
			if value != '' {
				if terms.len == 128 { return error(picker_error) }
				terms << model_term(value)
			}
		}
		start = i + 1
	}
	return terms
}

// index_after returns byte positions. Count the intervening UTF-16 units
// once, advancing the byte offset and reference position together.
fn model_score_from(word ModelWord, text string, start int, initial f64) f64 {
	mut from := start
	mut previous := -1
	mut offset := 0
	mut position := 0
	mut run := 0
	mut score := initial
	for ch in word.chars {
		at := text.index_after(ch, from) or { return no_score }
		for offset < at {
			mark := text[offset]
			if mark < 128 || mark >= 192 { position++ }
			if mark >= 240 { position++ }
			offset++
		}
		if position == previous + 1 {
			run++
			score -= run * 5
		} else {
			run = 0
			if previous >= 0 { score += (position - previous - 1) * 2 }
		}
		if position == 0 || text[at - 1] == 32 { score -= 10 }
		score += f64(position) * 0.1
		from = at + ch.len
		previous = position + if ch.len == 4 { 1 } else { 0 }
	}
	return score
}

fn best_score(left f64, right f64) f64 {
	return if left < right { left } else { right }
}

fn model_score(word ModelWord, field string) f64 {
	if word.text.len > field.len { return no_score }
	if at := field.index(word.text) {
		mut start := at
		if at > 0 && field[at - 1] != 32 {
			if next := field.index_after(' ' + word.text, at) { start = next + 1 }
		}
		return model_score_from(word, field, start, if field == word.text { -100.0 } else { -20.0 })
	}
	score := model_score_from(word, field, 0, 0.0)
	if word.stem != '' && score < no_score {
		if stem := field.index(word.stem) {
			if stem > 0 { return best_score(score, model_score_from(word, field, stem, 0.0)) }
		}
	}
	return score
}

fn match_order(a &ScoredMatch, b &ScoredMatch) int {
	if a.rank != b.rank { return a.rank - b.rank }
	if a.score < b.score { return -1 }
	if a.score > b.score { return 1 }
	return a.order - b.order
}

fn (g &PickerGroup) matches_for(terms []ModelTerm, phrase string, mut found []ScoredMatch) {
	mut account := []f64{cap: terms.len}
	mut named := false
	for term in terms {
		mut cost := model_score(term.word, g.account)
		if g.account != g.source { cost = best_score(cost, model_score(term.word, g.source)) }
		account << cost
		if term.word.text == g.account || term.word.text == g.source { named = true }
	}
	for item in g.listed {
		mut score := 0.0
		mut complete := true
		for i, term in terms {
			name := model_score(term.word, item.name)
			id := model_score(term.word, item.id)
			mut cost := best_score(account[i], best_score(name, id))
			mut flipped := no_score
			if cost >= no_score && term.swapped.text != '' {
				flipped = best_score(model_score(term.swapped, item.name), model_score(term.swapped, item.id))
			}
			mode := contracts.picker_term(account[i] < no_score, name < no_score, id < no_score,
				flipped < no_score)
			if mode == 0 { complete = false; break }
			if mode == 2 { cost = 5.0 + flipped }
			score += cost
		}
		rank := contracts.picker_rank(complete, item.name.starts_with(phrase), named)
		if rank < 2 { found << ScoredMatch{item, g, rank, score, found.len} }
	}
}

// Only the query is folded during a search. A blank query returns all
// nonempty groups in their current order. Equal scores keep that order.
pub fn (p ModelPicker) rank(query string) !PickerResults {
	terms := model_terms(query)!
	phrase := terms.map(it.word.text).join(' ')
	mut found := []ScoredMatch{}
	for group in p.groups {
		if !p.visible(group) { continue }
		group.matches_for(terms, phrase, mut found)
	}
	if terms.len > 0 { found.sort_with_compare(match_order) }
	mut result := []PickerMatch{cap: found.len}
	mut allowed := map[string]bool{}
	for hit in found {
		id := hit.group.provider
		if id !in allowed { allowed[id] = p.visible(hit.group) }
		if allowed[id] { result << hit.entry.item }
	}
	return PickerResults{terms.len == 0, result}
}
