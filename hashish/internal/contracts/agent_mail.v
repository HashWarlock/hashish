module contracts

// A caller can use only its own current object. Per-operation approval
// is checked for both new work and receipt lookup, including admin agents.
pub fn mail_caller(agent bool, active bool, approved bool, attached bool, enabled bool) bool
	ensures
		result == (agent && active && approved && attached && enabled)
		approved || !result
		enabled || !result
{
	return agent && active && approved && attached && enabled
}

// Start = 1, spend a reply = 2, self = 3, gone = 4, no target network = 5,
// different network = 6, private inbox = 7. Only send can use a grant.
pub fn mail_decision(send bool, own bool, live bool, present bool, same bool, open bool,
	admin bool, grant bool) int
	ensures
		result >= 1 && result <= 7
		(result == 1) == (!own && live && present && (admin || (same && open)))
		(result == 2) == (!own && live && send && grant && (!present || (!admin && (!same || !open))))
		(result == 3) == own
		(result == 4) == (!own && !live)
		result != 5 || !present
		result != 6 || (present && !same && !admin)
		result != 7 || (present && same && !open && !admin)
{
	if own { return 3 }
	if !live { return 4 }
	if present && (admin || (same && open)) { return 1 }
	if send && grant { return 2 }
	if !present { return 5 }
	if !same { return 6 }
	return 7
}

pub fn mail_open(saved bool, was_private bool, open bool, hidden bool) bool
	ensures
		!saved || was_private != hidden || result == open
		(saved && was_private == hidden) || result != hidden
{
	if saved && was_private == hidden { return open }
	return !hidden
}

// 0 refuse, 1 pending / unknown, 2 definite refusal, 3 delivered
// message, 4 delivered reply. Only a refusal can undo a reservation.
pub fn mail_receipt(pending bool, reply bool, placed bool, refused bool, removed bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (!pending || removed || (placed && refused))
		(result == 1) == (pending && !removed && !placed && !refused)
		(result == 2) == (pending && !removed && !placed && refused)
		(result == 3) == (pending && !removed && placed && !refused && !reply)
		(result == 4) == (pending && !removed && placed && !refused && reply)
{
	if !pending || removed || (placed && refused) { return 0 }
	if refused { return 2 }
	if !placed { return 1 }
	return if reply { 4 } else { 3 }
}

pub fn mail_reserve(allowed bool, known bool, same bool, decision int, grant bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (allowed && known && same)
		(result == 2) == (allowed && !known && decision == 1)
		(result == 3) == (allowed && !known && decision == 2 && grant)
		!known || result <= 1
{
	if !allowed { return 0 }
	if known { return if same { 1 } else { 0 } }
	if decision == 1 { return 2 }
	if decision == 2 && grant { return 3 }
	return 0
}
