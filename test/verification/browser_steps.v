module contracts

fn browser_race_step(active bool, close bool, valid bool, same bool) bool
	ensures
		result == (active && !close && valid && same)
{
	admitted := browser_send(active,false,false,true,valid,0)
	return admitted && browser_return(active,close,same,true,0,0)
}

fn browser_other_session_step(bound bool) bool
	ensures
		!result
{
	return browser_start(true,390,844,bound) && browser_return(true,false,false,true,12,0)
}

fn browser_dispose_step(busy bool) bool
	ensures
		result
{
	now := browser_cleanup(true,busy,false,false)
	later := browser_cleanup(true,false,now,false)
	return now != later
}

fn browser_after_close_step(count int) bool
	ensures
		!result
{
	return browser_send(true,true,false,true,true,count) || browser_return(true,true,true,true,0,0)
}

fn browser_failed_start_step(width int, height int, bound bool) bool
	ensures
		result
{
	opened := browser_start(true,width,height,bound)
	return opened || browser_cleanup(!opened,false,false,false)
}
