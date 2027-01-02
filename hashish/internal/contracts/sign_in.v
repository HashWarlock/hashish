module contracts

// 1 loopback with an allowed callback path, 2 any HTTPS or local
// origin. Exact, missing-state and server-only flows keep their listener.
pub fn sign_in_redirect(kind int, admitted bool, state bool, local bool, secure bool, path bool) bool
	ensures
		result == (admitted && state && ((kind == 1 && local && path) || (kind == 2 && (secure || local))))
		!admitted || state || !result
{
	if !admitted || !state { return false }
	if kind == 1 { return local && path }
	return kind == 2 && (local || secure)
}

// 0 closed, 1 provider denial, 2 one-shot success.
pub fn sign_in_answer(used bool, cancelled bool, denied bool, code bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (!used && !cancelled && denied && !code)
		(result == 2) == (!used && !cancelled && !denied && code)
{
	if used || cancelled || denied == code { return 0 }
	if denied { return 1 }
	return 2
}

pub fn sign_in_reachable(page bool, address bool, same bool, local_page bool, local_address bool) bool
	ensures
		result == (page && address && (same || (local_page && local_address)))
{
	return page && address && (same || (local_page && local_address))
}

// 0 no question, 1 ask now, 2 keep the paste as a fallback.
pub fn sign_in_prompt(working bool, asked bool, manual bool, alternate bool, stranded bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!working || !asked)
		(result == 2) == (working && asked && manual && !alternate && !stranded)
		(result == 1) == (working && asked && (!manual || alternate || stranded))
{
	if !working || !asked { return 0 }
	if manual && !alternate && !stranded { return 2 }
	return 1
}

pub fn sign_in_help(working bool, waiting bool, alternate bool, paste bool, options int) bool
	ensures
		result == (working && waiting && !alternate && (paste || options > 0))
{
	return working && waiting && !alternate && (paste || options > 0)
}

// First ask whether the current policy still approves this exact flow.
// A fresh grant, even one with identical permissions, needs a new start.
pub fn sign_in_live(open bool, same bool, issued i64, current i64, started i64, now i64, held bool) bool
	ensures
		result == (open && same && issued > 0 && issued == current && started >= 0 && now >= started && ((held && now - started < 900000) || (!held && now - started < 600000)))
{
	if !open || !same || issued <= 0 || issued != current || started < 0 || now < started {
		return false
	}
	if held { return now - started < 900000 }
	return now - started < 600000
}

// An unbound hold is valid only at an explicitly unbound destination.
// The caller separately authorizes the new item's exact write scope.
pub fn sign_in_adopt(live bool, done bool, person bool, flow bool, attempt bool, bound bool, wants_bound bool, item bool, target bool, write bool) bool
	ensures
		result == (live && done && person && flow && attempt && bound == wants_bound && (!bound || item) && target && write)
		!result || (person && flow && attempt && write)
{
	if !live || !done || !person || !flow || !attempt || !target || !write { return false }
	return bound == wants_bound && (!bound || item)
}

// 0 refuse, 1 consume the finished attempt, 2 store, 3 release the
// opaque handle. Later failure never puts a consumed attempt back.
pub fn sign_in_save(phase int, taken bool, live bool, shape bool, bytes int, stored bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (phase == 0 && !taken && live && !stored)
		(result == 2) == (phase == 1 && taken && live && shape && bytes >= 1 && bytes <= 65536 && !stored)
		(result == 3) == (phase == 2 && taken && live && shape && bytes >= 1 && bytes <= 65536 && stored)
		!taken || result != 1
{
	if !live { return 0 }
	if phase == 0 && !taken && !stored { return 1 }
	if !taken || !shape || bytes < 1 || bytes > 65536 { return 0 }
	if phase == 1 && !stored { return 2 }
	if phase == 2 && stored { return 3 }
	return 0
}

// A browser code is usable for one pending login on its own gateway.
// The gateway is already validated as an approved origin by the host.
pub fn sign_in_exchange(live bool, pending bool, code bool, issuer bool, verifier int) bool
	ensures
		result == (live && pending && code && issuer && verifier >= 43 && verifier <= 128)
		!result || (live && issuer && code)
{
	return live && pending && code && issuer && verifier >= 43 && verifier <= 128
}

// A Radius reply must remain usable after the provider's 60 s skew.
pub fn sign_in_tokens(status int, access bool, refresh bool, bearer bool, seconds int) bool
	ensures
		result == (status == 200 && access && refresh && bearer && seconds > 60)
		!result || (seconds > 60 && access && refresh)
{
	return status == 200 && access && refresh && bearer && seconds > 60
}
