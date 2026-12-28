module contracts

pub fn history_replay_step(start i64, end i64) bool
	ensures
		result == (start >= 0 && start < end && end <= 9007199254740991)
{
	first := history_advance(start,start,end,true,false)
	if first < 0 || first <= start { return false }
	second := history_advance(first,start,end,true,false)
	return second == first && !history_entry(first,second,end)
}

pub fn history_remove_step(start i64, end i64, held i64) bool
	ensures
		result
{
	return history_advance(start,start,end,true,true) == -1
		&& !history_repair(held,start,0,true,true)
		&& !history_release(true,true,true,true,false)
}

pub fn history_repair_step(held i64, watermark i64, cut i64) bool
	ensures
		result == (held == watermark && cut >= 0 && cut < watermark && watermark <= 9007199254740991)
{
	if !history_repair(held,watermark,cut,true,false) { return false }
	return history_advance(cut,cut,watermark,false,false) == -1
		&& !history_repair(held,cut,0,true,false)
		&& history_advance(cut,cut,watermark,true,false) == watermark
}

pub fn history_revoked_step(person bool, serving bool, provider bool, granted bool) bool
	ensures
		result
{
	command := history_command(person,true,serving,provider)
	return !history_release(command,true,granted,false,true)
		&& !history_release(command,false,granted,true,true)
		&& !history_command(person,true,serving,false)
}

pub fn history_reload_step(empty bool, compatible bool) bool
	ensures
		result == compatible
{
	if !history_open(false,empty,compatible) { return false }
	return history_open(true,empty,compatible)
}
