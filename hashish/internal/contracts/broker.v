module contracts

pub const skill_not_granted = -1
pub const skill_not_registered = -2
pub const skill_invalid_steps = -3

// The broker still checks skill registration and tool denials after this grant.
fn agent_has_grant(registered bool, master bool, granted bool) bool
	ensures
		!result || registered
		!result || master || granted
		!registered || !master || result
		!registered || !granted || result
{
	return registered && (master || granted)
}

// Zero authorizes. A positive result identifies the first denied tool (one-based).
// There is no path around a directive, including for the registered master.
pub fn skill_decision(registered bool, master bool, granted bool, known bool, denied []bool) int
	ensures
		(result == -1) == (!registered || (!master && !granted))
		(result == -2) == (registered && (master || granted) && !known)
		(result == -3) == (registered && (master || granted) && known
			&& (denied.len == 0 || denied.len > 2))
		(result == 0) == (registered && (master || granted) && known
			&& (denied.len == 1 || denied.len == 2) && !denied[0] && (denied.len == 1 || !denied[1]))
		result >= -3 && result <= 2
		result <= 0 || result <= denied.len
		result <= 0 || denied[result - 1]
		result <= 1 || !denied[0]
{
	mut verdict := 0
	if !agent_has_grant(registered, master, granted) {
		verdict = skill_not_granted
	} else if !known {
		verdict = skill_not_registered
	} else if denied.len < 1 || denied.len > 2 {
		verdict = skill_invalid_steps
	} else if denied[0] {
		verdict = 1
	} else if denied.len == 2 && denied[1] {
		verdict = 2
	}
	return verdict
}

// The caller separately checks membership in the registry's tool and write lists.
pub fn skill_composition(count int, first string, second string) bool
	ensures
		result == ((count == 1 && first != 'catalog.publish')
			|| (count == 2 && first == 'catalog.review' && second == 'catalog.publish')
			|| (count == 2 && (first == 'catalog.review' || first == 'catalog.compare')
				&& (second == 'context.build' || second == 'context.query' || second == 'context.get')))
{
	if count == 1 {
		return first != 'catalog.publish'
	}
	if count != 2 {
		return false
	}
	if second == 'catalog.publish' {
		return first == 'catalog.review'
	}
	return (first == 'catalog.review' || first == 'catalog.compare')
		&& (second == 'context.build' || second == 'context.query' || second == 'context.get')
}

// A connector is only available on a review skill with a matching toolchain.
pub fn skill_backend_allowed(first string, backend string, drivers bool) bool
	ensures
		result == ((first != 'catalog.review' && backend == '')
			|| (first == 'catalog.review' && drivers && (backend == 'mongodb' || backend == 'neo4j')))
{
	if first == 'catalog.review' {
		return drivers && (backend == 'mongodb' || backend == 'neo4j')
	}
	return backend == ''
}

pub fn dedicated_security_agent(registered bool, master bool, grant_count int) bool
	ensures
		!result || (registered && !master && grant_count == 0)
		!registered || master || grant_count != 0 || result
{
	return registered && !master && grant_count == 0
}

pub fn principal_assignment_allowed(workflow_only bool, sole_master bool, has_workflows bool, security_bound bool) bool
	ensures
		!result || !security_bound
		!result || !workflow_only || (sole_master && has_workflows)
		security_bound || workflow_only || result
		security_bound || !sole_master || !has_workflows || result
{
	if workflow_only && (!sole_master || !has_workflows) {
		return false
	}
	return !security_bound
}

pub fn broker_admission(approved bool, registered bool, mcp bool, mcp_allowed bool) bool
	ensures
		!result || (approved && registered)
		!result || !mcp || mcp_allowed
		!approved || !registered || (mcp && !mcp_allowed) || result
{
	return approved && registered && (!mcp || mcp_allowed)
}
