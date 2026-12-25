module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field }
import json2

pub struct ContextPressure {
pub:
	status           string
	history_tokens   i64
	prompt_tokens    i64
	estimated_tokens i64
	through          int
	previous_through int
	total            int
}

fn pressure_status(tokens i64, blocking i64, early i64, advances bool) string {
	return match contracts.summary_pressure(tokens, blocking, early, advances) {
		0 { 'ready' }
		1 { 'background' }
		else { 'blocking' }
	}
}

// This estimate describes the conversation, not a provider bill. The
// reviewed reserve must cover other packet content and output. Evaluate
// before truncating to the room packet byte budget, never on a live tail
// substituted for the turn's input revision.
pub fn context_pressure(root string, product string, id string, revision int, prompt string,
	context_window i64, policy CompactionPolicy) !ContextPressure {
	validate_scope(product)!
	validate_id(id)!
	if revision < 1 || !policy.enabled || !contracts.summary_budget(context_window,
		policy.reserve_tokens, policy.keep_recent_tokens, policy.background_tokens) {
		return error('Invalid context pressure policy or revision')
	}
	if !text_ok(prompt, 4096, true) {
		return error('Expected a nonblank prompt up to 4096 UTF-8 bytes without credentials')
	}
	snapshot := chord.select_at(root, product, id, revision, ['summary', 'context-summary'])!
	summary := checked_summary(snapshot, product)!
	if field(summary, 'archived') != json2.Any(false) || number(field(summary, 'resetRevision'))! > revision {
		return error('Expected an open Vroom')
	}
	selection := summary_selection(root, product, snapshot, summary, int(policy.keep_recent_tokens), true)!
	// A planned prompt contributes to pressure but cannot advance the cut.
	planned := compaction_estimate(compaction_units(prompt))
	total := summary_token_sum(selection.estimated, planned)!
	blocking := context_window - policy.reserve_tokens
	return ContextPressure{
		status:           pressure_status(total, blocking, blocking - policy.background_tokens,
			selection.entries.len > 0)
		history_tokens:   selection.estimated
		prompt_tokens:    planned
		estimated_tokens: total
		through:          selection.previous + selection.entries.len
		previous_through: selection.previous
		total:            selection.total
	}
}
