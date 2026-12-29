module contracts

fn private_forward_non_owner(port int, grant bool) bool
	ensures
		!result
{
	return port_openable(false,true,grant,port,0,true) || port_deliver(false,true,true,grant,false,true)
}

fn private_forward_replaced(generation i64, current i64, ended bool) bool
	ensures
		!result
{
	same := generation == current && !ended
	next := port_change(true,!ended,same,false)
	return (!same && next == 1) || (next == 2 && port_deliver(true,true,same,true,false,true))
}

fn private_forward_shutdown(live bool, same bool) bool
	ensures
		!result
{
	return port_change(true,live,same,true) != 0 || port_deliver(true,true,same,live,true,true)
}

fn private_forward_replay(closed bool, changed bool, grant bool) bool
	ensures
		result == (!closed && !changed && grant)
{
	first := port_deliver(true,true,true,true,false,true)
	return first && port_deliver(true,true,!changed,grant,closed,true)
}

fn private_forward_expiry(start i64, now i64, expiry i64, current i64) bool
	ensures
		!result || (now >= start && now < expiry && now < current)
{
	live := facet_grant(true,true,true,start,now,1,1,expiry,current)
	return port_deliver(true,true,true,live,false,true)
}

fn private_forward_bounded(header int, body int, elapsed i64) bool
	ensures
		!result || (elapsed < 3000 && header + body <= 270336)
{
	return port_deliver(true,true,true,true,false,port_response(header,body,elapsed))
}
