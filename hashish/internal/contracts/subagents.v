module contracts

// A host-supplied main-only flag can restrict additional tools. It can
// never widen the scope of an agent-to-agent name or namespace.
pub fn sub_main_only(declared bool, mail_name bool, mail_namespace bool) bool
	ensures
		result == (declared || mail_name || mail_namespace)
{
	return declared || mail_name || mail_namespace
}

// A reference that is loading has no usable cached grant. A switch can
// stop new agent calls without dropping accepted work. Membership, live
// authority and the operation grant are mandatory for every delivery.
pub fn sub_access(member bool, live bool, active bool, approved bool, controls bool,
	use bool, enabled bool, generation i64, now i64, expires i64) bool
	ensures
		result == (member && live && active && approved && (!controls || (use && enabled))
			&& generation > 0 && now >= 0 && now < expires)
		!result || (member && live && approved && active)
		!result || !controls || (use && enabled)
		now < expires || !result
{
	if !member || !live || !active || !approved { return false }
	if controls && (!use || !enabled) { return false }
	return generation > 0 && now >= 0 && now < expires
}

pub fn sub_current(granted bool, held i64, fresh i64, issued i64, now i64, deadline i64) bool
	ensures
		result == (granted && held > 0 && fresh == held && issued >= 0 && now >= issued && now < deadline)
		!result || (fresh == held && now < deadline)
{
	if !granted || held <= 0 || held != fresh { return false }
	return issued >= 0 && now >= issued && now < deadline
}

// Direct names and namespaces are different selectors. The parent alone
// can retain main-only tools, including inside a code-mode request.
pub fn sub_selected(main_only bool, inherit bool, kept bool, direct bool, named bool,
	namespace bool) bool
	ensures
		result == (!main_only && (inherit || kept || (direct && named) || (!direct && namespace)))
		!result || !main_only
		!result || inherit || kept || direct || namespace
		!result || inherit || kept || !direct || named
{
	if main_only { return false }
	if inherit || kept { return true }
	if direct { return named }
	return namespace
}

// Ordinary tools must also be held by the parent. A script can invoke
// only members of granted namespaces, never a direct or main-only tool.
pub fn sub_call(available bool, granted bool, nested bool, direct bool, main_only bool) bool
	ensures
		result == (available && granted && !main_only && nested != direct)
		!result || (!main_only && granted)
{
	if !available || !granted || main_only { return false }
	return nested != direct
}

pub fn sub_register(valid bool, reserved bool, taken bool, offered bool, count int) bool
	ensures
		result == (valid && !reserved && !taken && offered && count >= 0 && count < 64)
		!result || (!taken && !reserved && offered)
{
	if !valid || reserved || taken || !offered { return false }
	return count >= 0 && count < 64
}

// 0 refuse, 1 message to main, 2 ordinary send, 3 restore then send.
pub fn sub_route(parent bool, to_parent bool, same bool, wait bool, archived bool, can_restore bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (to_parent && !parent && !wait)
		(result == 2) == (!to_parent && !archived && !(wait && same))
		(result == 3) == (!to_parent && archived && parent && can_restore && !(wait && same))
		result != 3 || parent
		!to_parent || !wait || result == 0
{
	if to_parent {
		if parent || wait { return 0 }
		return 1
	}
	if same && wait { return 0 }
	if !archived { return 2 }
	if !parent || !can_restore { return 0 }
	return 3
}

// Only an identical retry gets the previous operation's durable receipt.
// A changed input cannot reuse a request key, even after a name is reused.
pub fn sub_admit(known bool, same bool, room bool, permitted bool) int
	ensures
		(result == 1) == (permitted && known && same)
		(result == 2) == (permitted && !known && room)
		result >= 0 && result <= 2
{
	if !permitted { return 0 }
	if !known && room { return 2 }
	if known && same { return 1 }
	return 0
}

// Late responses from stopped or replaced runs cannot publish. A send
// may advance the revision without changing the active run or its phase.
pub fn sub_publish(current bool, archived bool, before i64, after i64, phase int,
	fresh_phase int, same_binding bool) bool
	ensures
		result == (current && !archived && before > 0 && before == after && phase >= 1
			&& phase <= 2 && phase == fresh_phase && same_binding)
		!result || (current && !archived && same_binding && before == after)
{
	if !current || archived || before <= 0 || before != after || !same_binding { return false }
	return phase >= 1 && phase <= 2 && phase == fresh_phase
}

// A waited result belongs to its caller. An explicit stop from main is
// quiet. Coalesce answers and user stops per sender, not failed inputs.
pub fn sub_report(done bool, waiting bool, quiet bool, failed bool, reported bool) bool
	ensures
		result == (done && !waiting && !quiet && (failed || !reported))
		!result || (done && !waiting && !quiet)
{
	if !done || waiting || quiet { return false }
	return failed || !reported
}

pub fn sub_ack(present bool, same_recipient bool, permitted bool, delivered bool) int
	ensures
		(result == 0) == (!present || !same_recipient || !permitted)
		(result == 1) == (present && same_recipient && permitted && delivered)
		(result == 2) == (present && same_recipient && permitted && !delivered)
		result >= 0 && result <= 2
{
	if !present || !same_recipient || !permitted { return 0 }
	if delivered { return 1 }
	return 2
}

pub fn sub_archive(archived bool, requested bool, once bool, settled bool) bool
	ensures
		result == (archived || requested || (once && settled))
{
	if archived || requested { return true }
	return once && settled
}

pub fn sub_replay(revision int, next int, receipt bool, declaration bool, matches bool) bool
	ensures
		result == (revision >= 0 && revision < 4096 && next == revision + 1
			&& receipt && declaration == (revision == 0) && matches)
		!result || (receipt && matches)
{
	if !receipt || !matches || revision < 0 || revision >= 4096 { return false }
	return next == revision + 1 && declaration == (revision == 0)
}
