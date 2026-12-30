module contracts

fn session_route_person_step(kind int, signed bool, named bool, depth int, rank int,
	refused bool, generation i64) bool
	ensures
		!result || (kind == 1 && signed && named && depth == 0 && !refused)
		!result || (rank >= 1 && rank <= 4 && generation > 0)
{
	answer := session_agent_answer(true, true, depth, rank)
	return session_page_route(signed && kind == 1, named, true,
		session_link(kind, answer, refused), generation)
}

fn session_route_send_step(rank int, method int, slot bool, listed bool) bool
	ensures
		result == (rank >= 2 && rank <= 4 && method >= 0 && method <= 255 && slot && listed)
{
	held := session_object_tick(1, false, slot, true, session_agent_tick(rank, 2, false))
	return session_method(method, listed, slot, held)
}

fn session_route_reply_step(sent bool, signed bool, same bool, bound i64, latest i64,
	unchanged bool, success bool) int
	ensures
		result != 2 || (sent && signed && same && unchanged && bound > 0 && bound == latest && success)
		(bound == latest && same && unchanged && signed) || result == 0
{
	live := session_route_current(signed, same, bound, latest, unchanged)
	return fixture_held_result(sent, signed, live, success)
}

fn session_route_push_step(active bool, bound i64, current i64, pending int, revoked bool) bool
	ensures
		!result || (active && !revoked && bound > 0 && current == bound && pending >= 0 && pending < 2)
{
	live := session_route_current(active, true, bound, current, !revoked)
	return fixture_stream_push(active, true, live, false, pending)
}

fn session_route_query_step(own bool, same bool, rank int) bool
	ensures
		!result || (own && same && rank >= 1 && rank <= 4)
{
	return session_inquiry(1, own, false) && session_inquiry(2, false, same)
		&& session_agent_answer(true, true, 0, rank)
}
