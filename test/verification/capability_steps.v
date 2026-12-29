module contracts

// Admission for an identity with a bounded OAuth lifetime, an explicit role
// ceiling and an authenticated MCP channel. A signed-out or changed identity
// is rejected before the broker reads the arguments.
fn capability_session_step(issued i64, lifetime i64, now i64, same_user bool,
	approved bool, registered bool, channel bool, selected bool) bool
	ensures
		!result || (same_user && approved && registered && channel && selected)
		!result || (issued >= 0 && now >= issued && now - issued < lifetime && now - issued < 86400)
		!result || lifetime > 0
{
	end := oauth_expiry(issued, lifetime)
	live := same_user && now >= issued && now < end && end > 0
	return live && broker_admission(approved, registered, true, channel)
		&& rbac_intersection(registered, true, selected)
}

// Both a master and an ordinary grantee must respect the role ceiling.
// A directive can deny either step of a catalog publication.
fn capability_skill_step(registered bool, master bool, assigned bool, selected bool,
	known bool, denied []bool) bool
	ensures
		!result || (registered && (master || assigned) && selected && known)
		!result || (denied.len == 1 || denied.len == 2)
		!result || !denied[0]
		!result || denied.len == 1 || !denied[1]
		!registered || !master || !selected || !known || denied.len != 1 || denied[0] || result
{
	actor := rbac_intersection(registered, true, selected)
	return skill_decision(actor, master, assigned, known, denied) == 0
}

// A selected reference does not create a destination grant. Cross-product
// and explicitly controlled references both require the exact address pair.
fn capability_reference_step(same_product bool, explicit bool, exact bool,
	same_user bool, source bool, target bool, record bool, get bool, current bool) bool
	ensures
		!result || (same_user && source && target && current)
		!result || (same_product && !explicit) || exact
		!result || !record || get
{
	visible := reference_allowed(same_product, explicit, exact, same_user, source, target, record, get)
	return handoff_ready(1, if visible { 1 } else { 0 }, 1, current, true)
}

fn capability_model_step(step string, authorized bool, exact bool, single bool, native bool) bool
	ensures
		!result || (authorized && exact && single && native)
		!result || (step == 'context.get' || step == 'context.query' || step == 'context.build')
		step != 'context.get' || !authorized || !exact || !single || !native || result
{
	return offered_tool(exact, model_read_allowed(step, authorized, single, native))
}

fn capability_changed_step(pin bool, directives bool, old_limited bool, limited bool, same bool) bool
	ensures
		result == (pin && directives && old_limited == limited && same)
{
	return rbac_recheck(pin, directives, rbac_same_scope(old_limited, limited, same))
}
