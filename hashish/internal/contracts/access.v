module contracts

// An empty SQL filter means all principals. Only an auditor may pass the
// request's filter through unchanged. Other users must be scoped to themselves.
pub fn activity_scope(auditor bool, requested string, own bool) (allowed bool, use_filter bool)
	ensures
		!allowed || auditor || requested == '' || own
		auditor || !use_filter
		!auditor || (allowed && use_filter)
		requested != '' || allowed
		!own || allowed
{
	if auditor {
		return true, true
	}
	return requested == '' || own, false
}

// Select exactly one route for a well-shaped request, except that a
// workflow-only grant must never fall through to direct skill invocation.
// The selected route still checks the registered workflow or skill.
pub fn execution_routes(fields int, args_object bool, by_workflow bool, by_skill bool, workflow_only bool) (valid bool, workflow bool, direct bool)
	ensures
		valid == (fields == 2 && args_object && by_workflow != by_skill)
		!workflow || !direct
		!workflow || (valid && by_workflow)
		!direct || (valid && by_skill && !workflow_only)
		!valid || !by_workflow || workflow
		!valid || by_workflow || workflow_only || direct
{
	if fields != 2 || !args_object || by_workflow == by_skill {
		return false, false, false
	}
	if by_workflow {
		return true, true, false
	}
	return true, false, !workflow_only
}

// Cap the provider's grant at one day without extending a shorter grant.
// Zero means the deadline is invalid or cannot be represented in Unix seconds.
pub fn oauth_expiry(issued i64, lifetime i64) i64
	ensures
		result == 0 || (issued >= 0 && result > issued)
		result == 0 || result - issued <= 86400
		result == 0 || result - issued <= lifetime
		result == 0 || result - issued == lifetime || result - issued == 86400
		issued < 0 || lifetime <= 0 || 9223372036854775807 - issued < lifetime || result > 0
		issued < 0 || lifetime <= 0 || 9223372036854775807 - issued < 86400 || result > 0
{
	if issued < 0 || lifetime <= 0 {
		return 0
	}
	ttl := if lifetime > 86400 { i64(86400) } else { lifetime }
	if issued > max_i64 - ttl {
		return 0
	}
	return issued + ttl
}
