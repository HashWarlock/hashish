module engine

import hashish.internal.contracts
import hashish.internal.extensions
import hashish.internal.model { str_field }
import json2

// Keep the requested and effective levels distinct. A changed offer may
// invalidate a decision, but may never change the work being authorized.
struct TurnChoice {
	provider     string
	model_id     string
	thinking     string
	run_thinking string
}

fn turn_choice(args map[string]json2.Any) TurnChoice {
	return TurnChoice{
		provider:     str_field(args, 'provider')
		model_id:     str_field(args, 'modelId')
		thinking:     str_field(args, 'thinkingLevel')
		run_thinking: str_field(args, 'runThinkingLevel')
	}
}

fn thinking_mask(offers []string) int {
	mut mask := 0
	for level in offers {
		rank := model.thinking_levels.index(level)
		if rank < 0 { return 0 }
		mask |= int(1) << rank
	}
	return mask
}

// The session WebAssembly module compiles the same V ranking decision.
fn effective_thinking(asked string, mask int) string {
	rank := contracts.thinking_rank(model.thinking_levels.index(asked) + 1, mask)
	if rank == 0 { return '' }
	return model.thinking_levels[rank - 1]
}

fn offered_choice(worker extensions.Manifest, choice TurnChoice) bool {
	if !worker.allows_thinking(choice.model_id, choice.run_thinking) { return false }
	if worker.thinking_levels.len == 0 { return choice.thinking == '' }
	mask := thinking_mask(worker.thinking_levels[choice.model_id])
	return effective_thinking(choice.thinking, mask) == choice.run_thinking
}

fn (h Harness) approved_model(actor string, choice TurnChoice) bool {
	return h.model_allowed(actor, choice.provider)
		&& offered_choice(h.broker.skills[choice.provider].worker, choice)
}
