module contracts

fn facet_stale_ticket_step(authorized bool) bool
	ensures
		!result
{
	first := facet_publish(false, true, 0, 0, 1, 1)
	next := facet_publish(false, first, 1, 1, 2, 1)
	return facet_publish(false, authorized && next, 2, 1, 3, 1)
}

fn facet_reload_step(allowed bool, running bool) bool
	ensures
		!result
{
	start := facet_invoke(allowed, running, 1, 1, 3, 3)
	return facet_invoke(start, running, 1, 2, 3, 3)
}

fn facet_lost_role_step(next i64, live bool, now i64) bool
	ensures
		!live || next == 8 || !result
		now < 60 || !result
		(result == true) == (live && next == 8 && now >= 20 && now < 60)
{
	before := facet_grant(true, true, true, 10, 20, 8, 8, 60, 80)
	after := facet_grant(live, true, before, 20, now, 8, next, 60, 120)
	return facet_invoke(after, true, 1, 1, 8, next)
}

fn facet_override_step(plain bool, another bool) int
	ensures
		(result == 3) == another
		(result == 0) == !another
{
	first := facet_component(true, true, false, plain)
	return facet_component(true, another, first == 1 || first == 2, plain)
}

fn facet_record_step(another bool, silent bool) int
	ensures
		result == 2 || result == 3 || result == 0
		(result == 2) == !another
		(result == 3) == (another && !silent)
{
	initial := facet_key(false, false, false, false)
	return facet_key(initial == 1, !another, false, silent)
}

fn facet_first_step(absent bool, warn bool) int
	ensures
		(result == 1) == absent
		(result == 2) == (!absent && warn)
{
	taken := facet_first(false, absent, warn)
	return facet_first(taken == 1, false, warn)
}

fn facet_busy_step(a i64, b i64) i64
	ensures
		a >= 0 || result == -1
		b >= 0 || result == -1
		result == -1 || result == a + b
{
	first := facet_busy(0, a)
	return facet_busy(first, b)
}

fn facet_hook_step(changed bool, installed bool) int
	ensures
		(result == 2) == (changed && installed)
		(result == 1) == (!changed && installed)
{
	start := facet_invoke(true, true, 4, 4, 1, 1)
	finish := facet_invoke(start, true, 4, if changed { 5 } else { 4 }, 1, 1)
	return facet_hook(start, installed, finish)
}
