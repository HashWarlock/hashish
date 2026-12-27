module contracts

// 0 refuse, 1 authenticated HTTP, 2 an approved local executable.
// Plain HTTP is limited to the explicitly enabled IPv4 loopback transport.
pub fn mcp_peer_kind(web bool, local bool, tls bool, loopback bool, consent bool, executable bool, pin bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (web && !local && (tls || (loopback && consent)) && !executable && !pin)
		(result == 2) == (!web && local && !tls && !loopback && !consent && executable && pin)
		result != 1 || tls || (consent && loopback)
{
	if web {
		if local || executable || pin { return 0 }
		if tls || (loopback && consent) { return 1 }
		return 0
	}
	if !local || tls || loopback || consent || !executable || !pin { return 0 }
	return 2
}

// Expiry is exclusive. Failed clocks and absent grants cannot authorize
// the first handshake, a tool call, or the publication of its response.
pub fn mcp_live_grant(now i64, server i64, tool i64, calling bool) bool
	ensures
		result == (now > 0 && server > now && (!calling || tool > now))
		!result || server > now
		!result || !calling || tool > now
{
	if now <= 0 || server <= now { return false }
	return !calling || tool > now
}

// Wire access also requires the original credential generation or the
// same approved worker. No fallback to an anonymous connection.
pub fn mcp_bound_peer(kind int, live bool, retired bool, material bool, same bool, first bool) bool
	ensures
		result == ((kind == 1 || kind == 2) && live && !retired && material && (first || same))
		!result || (live && material && !retired)
		!result || first || same
{
	if kind < 1 || kind > 2 || !live || retired || !material { return false }
	return first || same
}

// 0 refuse, 1 empty acknowledgement, 2 JSON reply, 3 finite event stream.
// A challenge, redirect, expired session or ambiguous status never retries.
pub fn mcp_http_reply(status int, media int, bytes int, notification bool, session bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (notification && session && bytes == 0 && (status == 202 || status == 204))
		(result == 2) == (!notification && session && status == 200 && bytes > 0 && bytes <= 262144 && media == 1)
		(result == 3) == (!notification && session && status == 200 && bytes > 0 && bytes <= 262144 && media == 2)
		result == 0 || (status >= 200 && status <= 204 && session)
{
	if !session { return 0 }
	if notification {
		if bytes == 0 && (status == 202 || status == 204) { return 1 }
		return 0
	}
	if status != 200 || bytes <= 0 || bytes > 262144 { return 0 }
	if media == 1 { return 2 }
	if media == 2 { return 3 }
	return 0
}

// A peer may choose a session on initialization. No later response may
// rebind an existing connection or inject a new session into a stateless one.
pub fn mcp_session_header(count int, initial bool, valid bool, same bool) bool
	ensures
		result == (count == 0 || (count == 1 && valid && (initial || same)))
		!result || count == 0 || (count == 1 && valid)
{
	if count == 0 { return true }
	if count != 1 || !valid { return false }
	return initial || same
}

// 0 abort, 1 read more, 2 deliver exactly one bounded line.
// Includes up to two bytes of LF or CRLF framing in the stdout budget.
pub fn mcp_line_state(elapsed i64, timeout i64, bytes int, diagnostics int, alive bool, complete bool, single bool) int
	ensures
		result >= 0 && result <= 2
		(result != 0) == (elapsed >= 0 && elapsed < timeout && timeout <= 30000 && bytes >= 0 && bytes <= 262146
			&& diagnostics >= 0 && diagnostics <= 65536 && alive && single && (!complete || bytes > 1))
		result != 2 || (complete && single && elapsed < timeout && bytes > 1)
		result != 1 || (!complete && alive)
{
	if elapsed < 0 || elapsed >= timeout || timeout > 30000 || bytes < 0 || bytes > 262146
		|| diagnostics < 0 || diagnostics > 65536 || !alive || !single { return 0 }
	if !complete { return 1 }
	if bytes <= 1 { return 0 }
	return 2
}

// The first close releases idle transports immediately. An in-flight
// exchange owns the pipes until it drains, even under reentrant close.
pub fn mcp_release_peer(closed bool, busy bool, closing bool) bool
	ensures
		result == ((closing && !closed && !busy) || (!closing && closed && busy))
		!result || !closing || !busy
{
	if closing { return !closed && !busy }
	return closed && busy
}
