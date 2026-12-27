module model

import hashish.internal.contracts

// Common adapter for Pi transcript policies and reviewed model workers.
// A layer has no defaults. Missing fields inherit independently.
pub struct BudgetLayer {
pub:
	enabled    ?bool
	reserve    ?i64
	keep       ?i64
	background ?i64
}

pub struct ContextBudget {
pub:
	enabled    bool
	reserve    i64
	keep       i64
	background i64
}

fn switch_value(layer BudgetLayer) int {
	if enabled := layer.enabled { return int(enabled) }
	return -1
}

pub fn resolve_budget(base BudgetLayer, room BudgetLayer, worker_model BudgetLayer,
	room_model BudgetLayer) !ContextBudget {
	for layer in [base, room, worker_model, room_model] {
		for n in [layer.reserve or { i64(0) }, layer.keep or { i64(0) }, layer.background or { i64(0) }] {
			if n < 0 || n > 9007199254740991 { return error('Invalid compaction token count') }
		}
	}
	return ContextBudget{
		enabled: contracts.budget_enabled(base.enabled or { true }, switch_value(room),
			switch_value(worker_model), switch_value(room_model))
		reserve: contracts.budget_tokens(base.reserve or { 16384 }, room.reserve or { -1 },
			worker_model.reserve or { -1 }, room_model.reserve or { -1 })
		keep: contracts.budget_tokens(base.keep or { 20000 }, room.keep or { -1 },
			worker_model.keep or { -1 }, room_model.keep or { -1 })
		background: contracts.budget_tokens(base.background or { 32768 }, room.background or { -1 },
			worker_model.background or { -1 }, room_model.background or { -1 })
	}
}
