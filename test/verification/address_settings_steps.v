module contracts

fn address_replace_step(role int, inherited bool, present bool, taken bool, current bool,
	accepted bool, issued int, reply int) bool
	ensures
		result == (role == 4 && !inherited && present && !taken && current
			&& accepted && issued > 0 && issued == reply)
{
	editable := address_access(role, true, true, true) && !inherited
	intent := address_intent(2, editable, false, true, false, true, false, false, 32)
	fresh := address_guarded_change(true, true, present, true, taken)
	return intent == 1 && fresh && address_finish(issued, reply, current, accepted)
}

fn address_new_draft_step(issued int, reply int, saved bool, same bool, live bool) bool
	ensures
		!result || (live && same && saved && issued == reply && reply > 0)
{
	done := address_finish(issued, reply, live, saved)
	return address_clear_draft(true, done, same)
}
