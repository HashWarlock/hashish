module contracts

// A new watch supersedes the previous one even when loading or failed.
// 0 release, 1 reuse, 2 replace. A stale emission may never be shown.
pub fn mail_follow(present bool, healthy bool, found bool, same bool) int
	ensures
		(result == 0) == (!present || !healthy || !found)
		(result == 1) == (present && healthy && found && same)
		(result == 2) == (present && healthy && found && !same)
		result >= 0 && result <= 2
{
	if !present || !healthy || !found { return 0 }
	return if same { 1 } else { 2 }
}

pub fn mail_show(current bool, live bool, send bool, answer bool, stop bool) bool
	ensures
		result == (current && live && (send || answer || stop))
{
	return current && live && (send || answer || stop)
}

// 0 denied, 1 read, 2 read/write, 3 server initialization only.
// Party 1 = person, 2 = agent, 3 = trusted server. Ranks run from
// Viewer (1) through Participant, Editor and Admin (4).
pub fn mail_settings(authorized bool, live bool, party int, rank int) int
	ensures
		result >= 0 && result <= 3
		(result == 3) == (authorized && live && party == 3)
		(result == 2) == (authorized && live && ((party == 1 && rank == 3)
			|| ((party == 1 || party == 2) && rank == 4)))
		(result == 1) == (authorized && live && rank >= 1 &&
			((party == 1 && rank < 3) || (party == 2 && rank < 4)))
		(authorized && live) || result == 0
{
	if !authorized || !live { return 0 }
	if party == 3 { return 3 }
	if party < 1 || party > 2 || rank < 1 || rank > 4 { return 0 }
	if rank == 4 || (party == 1 && rank == 3) { return 2 }
	return 1
}

// The passes are network, admin, replies. 1 = start through network,
// 2 = start as admin, 3 = reply only. A start never appears twice.
pub fn mail_listing(pass int, decision int, same bool, open bool, admin bool, send bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (pass == 1 && decision == 1 && same && open)
		(result == 2) == (decision == 1 && admin && ((pass == 1 && same && !open)
			|| (pass == 2 && !same)))
		(result == 3) == (pass == 3 && send && decision == 2)
		decision <= 2 || result == 0
{
	if pass == 3 && send && decision == 2 { return 3 }
	if decision != 1 { return 0 }
	if pass == 1 && same {
		if open { return 1 }
		if admin { return 2 }
	}
	if pass == 2 && !same && admin { return 2 }
	return 0
}

pub fn mail_page_left(budget int, count int) int
	ensures
		result >= -1 && result <= 50
		(result >= 0) == (budget > 0 && budget <= 50 && count >= 0 && count <= budget)
		result < 0 || (result == budget - count && result <= budget)
{
	if budget < 1 || budget > 50 || count < 0 || count > budget { return -1 }
	return budget - count
}

pub fn mail_receiver(known bool, main bool, callable bool) bool
	ensures
		result == (known && main && callable)
{
	return known && main && callable
}

// Operations use the shared tool family guards. Mail additionally
// requires Admin for changes and confines all worker tools to main.
pub fn mail_tool_access(allowed bool, op int, rank int, agent bool, main bool) bool
	ensures
		result == (allowed && (!agent || main) &&
			(op == 1 || op == 5 || (op >= 2 && op <= 4 && rank == 4)))
		!result || !agent || main
		!result || op == 1 || op == 5 || rank == 4
{
	if !allowed || (agent && !main) { return false }
	if op == 1 || op == 5 { return true }
	return op >= 2 && op <= 4 && rank == 4
}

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
