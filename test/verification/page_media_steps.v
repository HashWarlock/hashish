module contracts

fn media_cross_narrow(prior int, current int, live bool) bool
	requires
		prior >= -1 && prior <= 1
		current >= -1 && current <= 1
	ensures
		result == (live && ((prior < 0 && current >= 0) || (prior >= 0 && current < 0)))
		!result || prior != current
{
	return media_changed(live, media_compare(1, prior), media_compare(1, current))
}

fn media_new_page(listen bool, already bool, count int, active int, was bool, now bool) bool
	ensures
		!result || (listen && !already && count >= 0 && count < 256 && was != now)
		!result || count > 0 || active < 256
{
	decision := media_subscribe(listen, already, count, active)
	return media_changed(decision == 1, was, now)
}

fn media_teardown(then bool, current bool) bool
	ensures
		!result
{
	return media_changed(false, then, current) || media_changed(true, current, current)
}
