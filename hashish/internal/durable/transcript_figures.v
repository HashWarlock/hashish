module durable

// Pi plugins/transcript/conversation-figures.ts (MIT, docs/vroom/PI-LICENSE).
// Project an already authorized feed in reverse. Do not rehydrate emptied
// mentions or retain entries. Context and latest prompt have distinct cutoffs.
import hashish.internal.contracts
import hashish.internal.model { FigureCost, FigureUsage, TranscriptFigures, field, str_field }
import hashish.internal.schema { schema_integer }
import json2

fn figure_add(total i64, amount i64) !i64 {
	sum := contracts.figure_sum(total, amount)
	if sum < 0 { return error('Transcript count out of range') }
	return sum
}

fn feed_chars(block map[string]json2.Any, actual int) i64 {
	held := field(block, 'emptied')
	if held !is map[string]json2.Any { return actual }
	if 'type' !in held { return actual }
	chars, status := schema_integer(field(held, 'chars'))
	return contracts.figure_chars(true, str_field(held, 'type') == 'image', if status == 0 {
		chars
	} else {
		i64(-1)
	}, actual)
}

fn figure_usage(u Usage) !FigureUsage {
	amount := FigureUsage{
		input:        u.input
		output:       u.output
		cache_read:   u.cache_read
		cache_write:  u.cache_write
		total_tokens: u.total_tokens
		cost:         FigureCost{u.cost.input, u.cost.output, u.cost.cache_read, u.cost.cache_write, u.cost.total}
	}
	amount.prompt()!
	figure_add(0, u.output)!
	figure_add(0, u.total_tokens)!
	return amount
}

// Ledger keys are deliberately absent from the result. A missing ledger
// is distinct from a present but empty ledger. Sum provider totals as given.
fn figure_spend(ledger json2.Any, mut budget CompactionBudget) !FigureUsage {
	if ledger !is map[string]json2.Any { return error('Invalid usage ledger') }
	budget.compaction_accept(ledger, 0)!
	mut total := Usage{}
	for bucket in ['models', 'tools'] {
		rows := query_object(ledger, bucket)!
		if rows.len > compaction_limit { return error('Too many usage buckets') }
		for key, _ in rows {
			total = add_usage(total, pi_usage(query_object(rows, key)!)!)!
		}
	}
	return figure_usage(total)!
}

pub fn transcript_figures(items []json2.Any, ledger json2.Any) !TranscriptFigures {
	if items.len > compaction_limit { return error('Transcript item limit exceeded') }
	mut budget := CompactionBudget{}
	mut spent := ?FigureUsage(none)
	if ledger !is json2.Null { spent = figure_spend(ledger, mut budget)! }
	mut last := ?FigureUsage(none)
	mut tokens := i64(0)
	mut keep := i64(0)
	// The feed defines traversal order. IDs only bound retained entries.
	mut seen := map[i64]bool{}
	mut measured := false
	mut done := false
	mut gap := false
	for i := items.len - 1; i >= 0; i-- {
		if done && last != none { break }
		item := items[i]
		if item !is map[string]json2.Any { return error('Invalid transcript item') }
		kind := str_field(item, 'kind')
		if kind in ['earlier', 'gap'] {
			gap = true
			break
		}
		if kind != 'entry' { return error('Invalid transcript item kind') }
		entry := query_object(item, 'entry')!
		id := query_id(entry, 'id')!
		head := query_optional_id(entry, 'head', 0)!
		if id <= 0 || id in seen || head < 0 || ('head' in entry && head == 0) || head > id {
			return error('Invalid transcript ID or head')
		}
		seen[id] = true
		step := contracts.figure_entry(done, keep > 0, id >= keep, head > 0)
		if step == 0 { done = true }
		if step == 2 { keep = head }
		if 'model' !in entry { continue }
		messages := field(entry, 'model')
		if messages !is []json2.Any { return error('Invalid transcript model') }
		budget.compaction_accept(messages, 0)!
		for n := messages.len - 1; n >= 0; n-- {
			if done && last != none { break }
			message := messages[n]
			if message !is map[string]json2.Any { return error('Invalid transcript message') }
			assistant := str_field(message, 'role') == 'assistant'
			if assistant && last == none {
				reported := figure_usage(pi_usage(query_object(message, 'usage')!)!)!
				if contracts.figure_latest(last != none, assistant, reported.prompt()!) {
					last = reported
				}
			}
			if done || step == 4 { continue }
			excluded := str_field(message, 'stopReason') in ['aborted', 'error', 'deferred']
			amount := if assistant && !excluded { compaction_usage(message)! } else { i64(0) }
			action := contracts.figure_message(assistant, excluded, keep > 0, amount)
			if action == 0 { continue }
			if action == 2 {
				tokens = figure_add(tokens, amount)!
				done = true
				measured = true
				continue
			}
			tokens = figure_add(tokens, measured_message(message, id, true)!.tokens)!
		}
	}
	known := contracts.figure_known(gap, measured, keep > 0)
	return TranscriptFigures{ context: if known { ?i64(tokens) } else { none }, last: last, spent: spent }
}
