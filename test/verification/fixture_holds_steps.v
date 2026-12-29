module contracts

fn fixture_held_restart(was_open bool, released bool, revoked bool, old bool, same bool) bool
	ensures
		result == (was_open && !released && !revoked && !old && same)
{
	bound := fixture_bind(was_open,true,true,2,1,0)
	ran := fixture_held_call(!old,bound && !released,true,true,1,1,0)
	return fixture_held_result(ran,same,!revoked,true) == 2
}

fn fixture_hold_never_recycle(id i64, last i64) bool
	ensures
		result
{
	open := fixture_bind(true,true,true,id,last,0)
	again := fixture_bind(true,true,true,id,id,0)
	return !open || !again
}
