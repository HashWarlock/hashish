module durable

// Pi packages/durable/src/harness/{agent,compaction,generation}.ts (MIT,
// docs/vroom/PI-LICENSE). These functions plan work without invoking a
// provider, writing a checkpoint, or mutating the caller's transcript.
import hashish.internal.model
import json2

const compaction_safe = i64(9007199254740991)

pub struct CompactionPolicy {
pub:
	enabled            bool = true
	reserve_tokens     i64  = 16384
	keep_recent_tokens i64  = 20000
	background_tokens  i64  = 32768
}

pub struct CompactionOverride {
pub:
	enabled            ?bool
	reserve_tokens     ?i64
	keep_recent_tokens ?i64
	background_tokens  ?i64
}

pub struct CompactionSettings {
pub:
	defaults        CompactionOverride
	model_overrides map[string]CompactionOverride
}

fn compaction_check(policy CompactionPolicy) ! {
	for n in [policy.reserve_tokens, policy.keep_recent_tokens, policy.background_tokens] {
		if n < 0 || n > compaction_safe { return error('Invalid compaction token count') }
	}
}

fn (layer CompactionOverride) budget_layer() model.BudgetLayer {
	return model.BudgetLayer{
		enabled: layer.enabled
		reserve: layer.reserve_tokens
		keep: layer.keep_recent_tokens
		background: layer.background_tokens
	}
}

// A worker is already provider-scoped. Pi transcript keys include both
// names. Both paths use the same precedence and enablement decisions.
pub fn compaction_policy(harness CompactionSettings, conversation CompactionSettings, provider string, model_id string) !CompactionPolicy {
	key := provider + '/' + model_id
	resolved := model.resolve_budget(harness.defaults.budget_layer(), conversation.defaults.budget_layer(),
		harness.model_overrides[key].budget_layer(), conversation.model_overrides[key].budget_layer())!
	return CompactionPolicy{resolved.enabled, resolved.reserve, resolved.keep, resolved.background}
}

// CompactionPlan identifies a prefix at a fixed revision. The caller must
// resolve that same tail when using the cut. A cut of -1 means no work.
pub struct CompactionPlan {
pub:
	cut        int = -1
	first_kept i64
	tail       i64
	max_tokens i64
}

pub fn compaction_plan(view CompactionView, policy CompactionPolicy, model_limit i64) !CompactionPlan {
	compaction_check(policy)!
	if model_limit > compaction_safe { return error('Invalid compaction model limit') }
	cut := compaction_select_cut(view, policy.keep_recent_tokens) or { return CompactionPlan{} }
	mut tail := i64(0)
	for entry in view.rows {
		if entry.id > tail { tail = entry.id }
	}
	limit := i64(0.8 * f64(policy.reserve_tokens))
	return CompactionPlan{
		cut:        cut
		first_kept: view.rows[cut].id
		tail:       tail
		max_tokens: if model_limit > 0 && model_limit < limit { model_limit } else { limit }
	}
}

// An automatic threshold is strict. The planned request contributes to
// context size, but is not yet a candidate for summarization.
pub fn compaction_threshold(view CompactionView, planned []json2.Any, context_window i64, policy CompactionPolicy) !string {
	compaction_check(policy)!
	if context_window > compaction_safe { return error('Invalid compaction context window') }
	if !policy.enabled || context_window <= 0 { return '' }
	tokens := compaction_estimate_context(view, planned)!
	blocking := context_window - policy.reserve_tokens
	early := blocking - policy.background_tokens
	if tokens <= early { return '' }
	_ := compaction_select_cut(view, policy.keep_recent_tokens) or { return '' }
	return pressure_status(tokens, blocking, early, true)
}
