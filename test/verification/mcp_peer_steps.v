module contracts

pub fn mcp_late_response_step(start i64, finish i64, server i64, tool i64, changed bool, closed bool) bool
	ensures
		!result || (server > start && tool > start && server > finish && tool > finish)
		!result || (!changed && !closed && finish >= start)
		start <= 0 || finish < start || server <= finish || tool <= finish || changed || closed || result
{
	first := mcp_live_grant(start,server,tool,true)
	admit := mcp_bound_peer(1,first,false,true,true,false)
	last := mcp_live_grant(finish,server,tool,true)
	return admit && finish >= start && mcp_bound_peer(1,last,closed,true,!changed,false)
}

pub fn mcp_http_session_step(status int, count int, valid bool, same bool, bytes int) int
	ensures
		result == 0 || (status == 200 && bytes > 0 && bytes <= 262144 && (count == 0 || (count == 1 && valid && same)))
		result == 0 || result == 2
{
	ok := mcp_session_header(count,false,valid,same)
	return mcp_http_reply(status,1,bytes,false,ok)
}

pub fn mcp_peer_drain_step(busy bool) bool
	ensures
		result
{
	now := mcp_release_peer(false,busy,true)
	repeated := mcp_release_peer(true,busy,true)
	drained := mcp_release_peer(true,busy,false)
	return now != drained && !repeated
}

pub fn mcp_pipe_step(waited i64, bytes int, received bool, revoked bool) bool
	ensures
		result == (waited >= 0 && waited < 5000 && bytes > 1 && bytes <= 262146 && received && !revoked)
{
	data := mcp_line_state(waited,5000,bytes,0,true,received,true)
	return data == 2 && mcp_bound_peer(2,!revoked,false,true,true,false)
}
