module contracts

// Pi's ConfigurationEditor and ConnectionActions (MIT, docs/vroom/PI-LICENSE).
// 0 no configuration, 1 read-only, 2 alias only, 3 alias and transport.
pub fn mcp_settings_fields(editor bool, inherited bool, managed bool, kept bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!editor || managed)
		(result == 1) == (editor && !managed && inherited)
		(result == 2) == (editor && !managed && !inherited && kept)
		(result == 3) == (editor && !managed && !inherited && !kept)
{
	if !editor || managed { return 0 }
	if inherited { return 1 }
	return if kept { 2 } else { 3 }
}

// 0 hidden, 1 sign in, 2 sign in again and sign out.
pub fn mcp_settings_login(fields int, web bool, challenge bool, signed bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == ((fields == 2 || fields == 3) && web && challenge)
		(result == 2) == ((fields == 2 || fields == 3) && web && !challenge && signed)
		result == 0 || (web && (fields == 2 || fields == 3))
{
	if !web || (fields != 2 && fields != 3) { return 0 }
	if challenge { return 1 }
	return if signed { 2 } else { 0 }
}

// 0 follow live, 1 apply, 2 conflict. A field untouched since rendering
// cannot overwrite a concurrent edit. Equal proposals converge.
pub fn mcp_settings_field(touched bool, equal bool, same_base bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!touched || equal)
		(result == 1) == (touched && !equal && same_base)
		(result == 2) == (touched && !equal && !same_base)
{
	if !touched || equal { return 0 }
	return if same_base { 1 } else { 2 }
}

// -1 refused, 0 no change, 1 alias, 2 route, 3 alias then route.
// Validate both fields before committing either, including Enter.
pub fn mcp_settings_plan(fields int, live bool, valid bool, alias int, route int) int
	ensures
		result >= -1 && result <= 3
		result < 0 || (live && valid && fields >= 2 && fields <= 3)
		result < 0 || (alias >= 0 && alias <= 1 && route >= 0 && route <= 1)
		(result == 3) == (live && valid && fields == 3 && alias == 1 && route == 1)
		(result == 2) == (live && valid && fields == 3 && alias == 0 && route == 1)
		(result == 1) == (live && valid && (fields == 2 || fields == 3) && alias == 1 && route == 0)
		(result == 0) == (live && valid && (fields == 2 || fields == 3) && alias == 0 && route == 0)
{
	if !live || !valid || fields < 2 || fields > 3 || alias < 0 || alias > 1
		|| route < 0 || route > 1 || (route == 1 && fields != 3) { return -1 }
	if route == 1 { return if alias == 1 { 3 } else { 2 } }
	return alias
}

// First write may succeed independently. Never continue after refusal.
// A retry re-plans against the row actually committed.
pub fn mcp_settings_second(plan int, first_ok bool, live bool, unchanged bool) bool
	ensures
		result == ((plan == 2 || (plan == 3 && first_ok)) && live && unchanged)
		!result || (live && unchanged)
		!result || plan == 2 || first_ok
{
	if !live || !unchanged { return false }
	return plan == 2 || (plan == 3 && first_ok)
}

// Live authorization is checked inside the writer and before every
// catalog operation, even if the same address was selected again.
pub fn mcp_selection_current(issued i64, now i64, same_server bool, same_revision bool, admitted bool) bool
	ensures
		result == (issued > 0 && issued == now && same_server && same_revision && admitted)
		!result || (issued == now && now > 0 && same_server && same_revision && admitted)
{
	return issued > 0 && issued == now && same_server && same_revision && admitted
}

pub fn mcp_settings_post(signed bool, origin bool, once bool, open bool, issued i64, now i64) bool
	ensures
		result == (signed && origin && once && open && issued > 0 && issued == now)
		!result || (signed && origin && once && open && now > 0)
{
	return signed && origin && once && open && issued > 0 && issued == now
}

// A host registration must match exactly, including any program
// arguments and working directory. Never turn a draft into a command.
pub fn mcp_settings_registered(matches int, approved bool, local bool, work bool) bool
	ensures
		result == (matches == 1 && approved && (!local || work))
		!result || (approved && matches == 1)
		!local || !result || work
{
	return matches == 1 && approved && (!local || work)
}
