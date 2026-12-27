module durable

// Trusted native hosts can opt in to one bounded conversation summary.
// No executable, permission or provider locator comes from the transcript.
import hashish.internal.contracts
import hashish.internal.model { field, str_field, valid_model_id }
import json2

pub struct TurnSummaryHook {
pub:
	name    string
	version int
	decide  fn (json2.Any) !json2.Any @[required]
}

pub struct TurnCompaction {
pub:
	provider      string
	model_id      string
	version       int
	context_window int
	reserve       int = 16384
	keep          int = 20000
	background    int = 32768
	max_output    int = 4096
	max_polls     int
	deferred_api  string
	before        []TurnSummaryHook
	report        ?fn (string)
	invoke        fn (string) !string @[required]
}

// Only the engine supplies these functions. Never expose raw handles to
// the event reducer, task metadata, error reporting or a user callback
// other than the authorized model adapter.
pub struct TurnSummaryDriver {
pub:
	decode fn (TurnCompaction, string) !json2.Any @[required]
	store  fn (string, string) ! @[required]
	load   fn (TurnCompaction, string) !json2.Any @[required]
	erase  fn (string) ! @[required]
}

fn (cfg TurnCompaction) policy() CompactionPolicy {
	return CompactionPolicy{true, cfg.reserve, cfg.keep, cfg.background}
}

fn (cfg TurnCompaction) manifest() !json2.Any {
	if !cfg.provider.starts_with('ext.model-') || cfg.provider.len !in 11 .. 53
		|| !cfg.provider[10..].bytes().all(it.is_digit() || it in [45,95] || (it >= 97 && it <= 122))
		|| !valid_model_id(cfg.model_id) || cfg.version < 1 || cfg.before.len > 16
		|| cfg.context_window < 0 || cfg.reserve < 2 || cfg.max_output < 1
		|| cfg.max_polls < 0 || cfg.max_polls > 256
		|| (cfg.deferred_api != '' && (cfg.max_polls == 0 || !task_label(cfg.deferred_api))) {
		return error(turn_invalid)
	}
	compaction_check(cfg.policy())!
	mut names := []string{}
	mut hooks := []json2.Any{}
	for h in cfg.before {
		if !task_label(h.name) || h.version <= 0 || h.name in names { return error(turn_invalid) }
		names << h.name
		hooks << json2.Any({'name': json2.Any(h.name), 'version': h.version})
	}
	return {
		'provider': json2.Any(cfg.provider)
		'modelId': cfg.model_id
		'version': cfg.version
		'contextWindow': cfg.context_window
		'reserveTokens': cfg.reserve
		'keepRecentTokens': cfg.keep
		'backgroundTokens': cfg.background
		'maxTokens': cfg.max_output
		'maxPolls': cfg.max_polls
		'deferredApi': cfg.deferred_api
		'beforeCompact': hooks
	}
}

fn (cfg TurnCompaction) allowed(host TurnHost) bool {
	if !host.authorize('summary',cfg.provider + '/' + cfg.model_id) { return false }
	for h in cfg.before {
		if !host.authorize('beforeCompact',h.name) { return false }
	}
	return true
}

struct TurnSummary {
	id         i64
	request    string
	reason     string
	focus      string
	owner      i64
	origin     i64 // causal generation, including independent threshold work
	phase      string
	plan       CompactionPlan
	source     []json2.Any
	polls      int
	due        i64
	ticket     string
	submission i64
	entry      i64
	pending    Inbox
}

fn (q &TurnSummary) route() int {
	return match q.phase {
		'select' { 1 }
		'summarize' { 2 }
		'poll' { 3 }
		else { 0 }
	}
}

fn (q &TurnSummary) active() bool {
	return q.route() > 0 || q.phase == 'queued'
}

fn (q &TurnSummary) background() bool {
	return q.owner == 0 && q.reason == 'threshold'
}

fn (q &TurnSummary) view() json2.Any {
	mut row := {
		'taskId': json2.Any(q.id)
		'requestId': q.request
		'phase': q.phase
		'reason': q.reason
		'background': q.background()
		'blocking': q.owner != 0
		'firstKept': q.plan.first_kept
		'tail': q.plan.tail
		'polls': q.polls
	}
	if q.phase == 'poll' { row['pollAt'] = q.due }
	if q.submission > 0 { row['submissionId'] = q.submission }
	if q.entry > 0 { row['entryId'] = q.entry }
	return row
}

fn (s &TurnState) compact_plan(cfg TurnCompaction, manual bool) !(int, CompactionPlan) {
	if s.summary.active() || (!manual && (s.phase() != 1 || s.checked_run == s.run || cfg.context_window == 0)) {
		return 0, CompactionPlan{}
	}
	mut rows := []CompactionEntry{cap:s.entries.len}
	for item in s.entries {
		row := item.as_map()
		rows << CompactionEntry{id:query_id(row,'id')!, messages:field(row,'model').as_array()}
	}
	view := compaction_view(rows,s.head > 0)!
	policy := cfg.policy()
	pressure := if manual { '' } else { compaction_threshold(view,[],cfg.context_window,policy)! }
	plan := compaction_plan(view,policy,cfg.max_output)!
	mode := contracts.turn_summary_start(s.summary.active(),manual,s.phase() == 1,s.checked_run == s.run,
		if pressure == 'blocking' { 2 } else if pressure == 'background' { 1 } else { 0 },plan.cut > 0)
	return mode, plan
}

fn (q &TurnSummary) selection() !json2.Any {
	mut rows := []CompactionEntry{cap:q.source.len}
	for item in q.source {
		row := item.as_map()
		rows << CompactionEntry{id:query_id(row,'id')!,messages:field(row,'model').as_array()}
	}
	view := compaction_view(rows,'head' in q.source[0].as_map())!
	messages := compaction_summarized_messages(view,q.plan.cut)!
	mut selection := {
		'reason': json2.Any(q.reason)
		'firstKept': q.plan.first_kept
		'entries': tail_snapshot(q.source[..q.plan.cut])
		'messages': messages
	}
	if q.focus != '' { selection['instructions'] = q.focus }
	return selection
}

// Each hook gets its own copy. Neither callback failures nor their text
// cross into another hook. Stop invoking hooks at the first decision.
fn (cfg TurnCompaction) decide(bindings TurnBindings, q TurnSummary) !json2.Any {
	mut failures := []string{}
	return cfg.choose_summary(bindings,q,mut failures)!
}

fn (cfg TurnCompaction) choose_summary(bindings TurnBindings, q TurnSummary, mut failures []string) !json2.Any {
	selection := q.selection()!
	for h in cfg.before {
		if !bindings.allowed() { return error(turn_invalid) }
		mut failed := false
		value := h.decide(tail_snapshot(selection)) or {
			failed = true
			json2.Any(json2.null)
		}
		mut proposed := 0
		if value is map[string]json2.Any {
			kind := str_field(value,'kind')
			if value.len == 1 && kind == 'decline' {
				proposed = 1
			} else if value.len == 2 && kind == 'summary' && turn_text(field(value,'summary'))
				&& text_ok(str_field(value,'summary'),2048,true) {
				proposed = 2
			} else { failed = true }
		} else if value !is json2.Null { failed = true }
		if failed {
			failures << h.name
			if report := cfg.report { report(h.name) }
		}
		match contracts.turn_summary_choice(0,proposed,failed) {
			1 { return {'kind':json2.Any('decline'),'hook':h.name} }
			2 { return {'kind':json2.Any('summary'),'hook':h.name,'summary':str_field(value.as_map(),'summary')} }
			else {}
		}
	}
	return {'kind':json2.Any('provider')}
}
