module contracts

// 0 unknown, 1 concrete kind, 2 interface. The server freezes the
// category at acceptance, even if the registry later reuses a name.
pub fn make_request_category(concrete bool, iface bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!concrete && !iface)
		(result == 1) == concrete
		(result == 2) == (!concrete && iface)
{
	if concrete { return 1 }
	if iface { return 2 }
	return 0
}

// An interface has no concrete input schema yet. An exact request can
// suggest a subset of fields, each of which must pass its whole schema.
pub fn make_request_suggestion(category int, shape bool, has_input bool, fields_valid bool) bool
	ensures
		result == (shape && (category == 1 || category == 2)
			&& (!has_input || (category == 1 && fields_valid)))
{
	if !shape || category < 1 || category > 2 { return false }
	return !has_input || (category == 1 && fields_valid)
}

// The same interface version with conflicting declarations is not a
// compatible implementation. Unknown versions have no contradiction.
pub fn make_request_interface(same_name bool, known_version bool, same_identity bool) bool
	ensures
		result == (same_name && (!known_version || same_identity))
{
	return same_name && (!known_version || same_identity)
}

// Check the current concrete choice against the original target. An
// interface cannot stand in for a formerly concrete registration.
pub fn make_request_match(category int, installed bool, exact bool, registered bool, implements_target bool) bool
	ensures
		result == (installed && ((category == 1 && exact)
			|| (category == 2 && registered && implements_target)))
{
	if !installed { return false }
	if category == 1 { return exact }
	return category == 2 && registered && implements_target
}

// A member may answer or decline only while at least one compatible
// implementation remains available and authorized in the target.
pub fn make_request_respond(member bool, any_choice bool) bool
	ensures
		result == (member && any_choice)
{
	return member && any_choice
}

// Check both the frozen electorate and the specific choice at the
// writer. A sibling implementation's permission cannot authorize it.
pub fn make_request_write(member bool, any_choice bool, open bool, now i64, expires i64,
	grant bool, matches bool, allowed bool, same_registration bool, cancelled bool) bool
	ensures
		result == (member && any_choice && open && now >= 0 && now < expires && expires <= 9007199254740991
			&& !cancelled && (!grant || (matches && allowed && same_registration)))
		!result || !grant || (matches && allowed && same_registration)
		!result || now < expires
		!result || open
{
	if !make_request_respond(member, any_choice) || !open || now < 0 || now >= expires
		|| expires > 9007199254740991 || cancelled {
		return false
	}
	if !grant { return true }
	return matches && allowed && same_registration
}

// 0 no hook ran, 1 retire an uncommitted preparation, 2 dispatch the
// post-commit hook. A failed final write never signals creation.
pub fn make_request_finish(started bool, committed bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == !started
		(result == 1) == (started && !committed)
		(result == 2) == (started && committed)
{
	if !started { return 0 }
	if !committed { return 1 }
	return 2
}
