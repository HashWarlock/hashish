module contracts

// A partial, looping or out-of-budget listing never grants a ticket.
pub fn mcp_listing_step(page int, prior int, count int, bytes int, more bool, repeated bool, live bool) int
	ensures
		result == 0 || (live && !more && page > 0 && page <= 16 && prior >= 0
			&& count >= 0 && prior + count <= 256 && bytes >= 1 && bytes <= 1048576)
		result == 0 || result == 2
{
	next := mcp_page(page,prior,count,bytes,more,repeated)
	return mcp_publish(next == 1,live,false,false)
}

pub fn mcp_relist_step(held bool, current bool, unchanged bool, listed bool, permitted bool, valid bool) bool
	ensures
		result == (held && current && unchanged && listed && permitted && valid)
{
	begun := mcp_acquire(false,false,true,held,true)
	fresh := mcp_publish(current,permitted,held,unchanged)
	offered := mcp_dispatch(begun,fresh == 1,listed,held,permitted,valid)
	return mcp_exchange(2,4,current,held,offered)
}

// A previously admitted request cannot make a revoked or invalidated
// reply observable. An already completed transport is never retried.
pub fn mcp_reply_step(granted bool, active bool, server bool, tool bool, changed bool) bool
	ensures
		result == (granted && active && server && tool && !changed)
{
	admitted := mcp_exchange(2,4,true,true,granted)
	received := mcp_exchange(2,4,active && !changed,server,tool)
	return mcp_dispatch(received,!changed,admitted,server,tool,true)
}

pub fn mcp_handshake_step(stage int, authorized bool, confirmed bool) bool
	ensures
		result == (stage == 0 && authorized && confirmed)
{
	first := mcp_exchange(stage,1,true,authorized,false)
	second := mcp_exchange(1,2,first,confirmed,false)
	return mcp_exchange(2,3,second,confirmed,false)
}
