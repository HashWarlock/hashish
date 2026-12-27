module contracts

// Admission is independent of the hello and the peer's untrusted hold.
// A page cannot gain the worker tick by choosing the worker's object.
pub fn ingest_admit(worker bool, worker_host bool, same_peer bool, same_role bool, allowed bool) bool
	ensures
		result == (worker == worker_host && same_peer && same_role && allowed)
		!result || !worker || worker_host
{
	return same_peer && same_role && allowed && worker == worker_host
}

// One owner per channel. 0 closed, 1 greeting, 2 holding, 3 waiting
// for the server's binding to be acknowledged, 4 live. Actions are
// 1 hello, 2 hold, 3 bound, 4 ack, 5 call, 6 reply. Release closes the connection separately.
pub fn ingest_transition(collector bool, stage int, action int, admitted bool) int
	ensures
		result >= 0 && result <= 4 && result != 1
		result == 0 || (stage >= 1 && stage <= 4)
		admitted || result == 0
		(result == 2) == (admitted && stage == 1 && action == 1)
		(result == 3) == (admitted && collector && stage == 2 && action == 2)
		(result == 4) == (admitted && ((collector && stage == 3 && action == 4) ||
			(!collector && stage == 2 && action == 3) ||
			(stage == 4 && ((collector && action == 5) || (!collector && action == 6)))))
		(result != 0) == (admitted && ((stage == 1 && action == 1) ||
			(stage == 2 && ((collector && action == 2) || (!collector && action == 3))) ||
			(collector && stage == 3 && action == 4) ||
			(stage == 4 && ((collector && action == 5) || (!collector && action == 6)))))
{
	if !admitted { return 0 }
	if stage == 1 && action == 1 { return 2 }
	if collector {
		if stage == 2 && action == 2 { return 3 }
		if stage == 3 && action == 4 { return 4 }
		if stage == 4 && action == 5 { return 4 }
	} else {
		if stage == 2 && action == 3 { return 4 }
		if stage == 4 && action == 6 { return 4 }
	}
	return 0
}

// Disconnects and replies only affect the connection that delivered them.
pub fn ingest_current(current i64, arrival i64, stage int) bool
	ensures
		result == (stage >= 1 && stage <= 4 && current > 0 && current == arrival)
{
	return stage > 0 && stage <= 4 && current > 0 && arrival == current
}

pub fn ingest_request(live bool, method i64, hold i64, expected i64, call i64) bool
	ensures
		result == (live && method == 0 && hold == 0 && expected == call
			&& call >= 0 && call <= 9007199254740991)
		!result || expected + 1 <= 9007199254740992
{
	return live && method == 0 && hold == 0 && expected == call
		&& call >= 0 && call <= 9007199254740991
}

// A positive reply must account for every submitted span exactly once.
// A metrics-only delivery has zero spans. Do not add untrusted integers.
pub fn ingest_ack(active bool, expected i64, call i64, sent int, written i64, dropped i64) bool
	ensures
		result == (active && expected >= 0 && expected == call && sent >= 0 && sent <= 1000
			&& written >= 0 && written <= sent && dropped == sent - written)
		!result || (dropped >= 0 && dropped <= 1000 && written + dropped == sent)
{
	if !active || expected < 0 || call != expected || sent < 0 || sent > 1000 { return false }
	if written < 0 || written > sent { return false }
	return dropped == sent - written
}

// A dispatch before binding requeues. A disconnect after transmission
// refuses once, including when the collector already accepted the call.
pub fn ingest_delivery(live bool, allowed bool, pending bool, issued bool) int
	ensures
		result >= 0 && result <= 3
		(result == 3) == issued
		(result == 0) == (!issued && !pending)
		(result == 1) == (!issued && pending && (!live || !allowed))
		(result == 2) == (!issued && pending && live && allowed)
{
	if issued { return 3 }
	if !pending { return 0 }
	if !live || !allowed { return 1 }
	return 2
}

// A revision carrier must name this pipe's incarnation and this call.
// The original argument-free untraced request remains valid.
pub fn revision_envelope(width int, isolated bool, empty_args bool, exact bool) bool
	ensures
		result == (width == 4 || (width == 7 && isolated && empty_args && exact))
		!result || width == 4 || exact
{
	if width == 4 { return true }
	return isolated && width == 7 && empty_args && exact
}
