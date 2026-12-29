module contracts

fn provider_person_no_key(read bool, manage bool, use_key bool) bool
	ensures
		!result
{
	role := provider_member_role(true, true, false, read, manage, use_key)
	return provider_member_call(role, role, true, 1)
}

fn provider_agent_no_management(operation int, use_key bool) bool
	ensures
		!result || operation == 0 || operation == 1
		!use_key || result == (operation == 0 || operation == 1)
{
	role := provider_member_role(true, false, true, true, true, use_key)
	return provider_member_call(role, role, true, operation)
}

fn provider_recheck_replaced(held int, after int, operation int) bool
	ensures
		!result
{
	return provider_member_call(held, after, false, operation)
}

fn provider_deployment_moved(use_key bool, same bool, resolved bool) int
	ensures
		result == 0
{
	role := provider_member_role(true, false, true, false, false, true)
	now := provider_member_role(true, false, true, false, false, use_key)
	live := provider_member_call(role, now, false, 1)
	return provider_request_finish(5, provider_request_mode(true, true, true, true, same),
		live, resolved)
}

fn provider_auth_recheck(offered bool, same bool, still_granted bool, found bool) int
	ensures
		(result >= 4) == (offered && same && still_granted && found)
		(result == 3) == (!offered && still_granted && found)
		(result == 2) == (offered && !same && still_granted && found)
{
	before := provider_request_mode(true, true, true, true, true)
	after := provider_request_mode(true, true, true, offered, same)
	return provider_request_finish(before, after, still_granted, found)
}

fn provider_configured_during_lookup(configured bool, live bool) int
	ensures
		(result == 4) == (!configured && live)
		!configured || result < 4
{
	before := provider_request_mode(false, false, false, false, false)
	after := provider_request_mode(false, false, configured, false, false)
	return provider_request_finish(before, after, live, true)
}

fn provider_cache_preserve(first bool, second bool, change bool) bool
	ensures
		result == first
{
	return provider_patch_field(provider_patch_field(second, true, first), false, change)
}
