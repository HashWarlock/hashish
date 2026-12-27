module contracts

// Layers have already been range checked. Negative means absent. In
// particular an explicit zero warning margin must survive inheritance.
pub fn budget_tokens(base i64, room i64, worker_model i64, room_model i64) i64
	ensures
		room_model < 0 || result == room_model
		room_model >= 0 || worker_model < 0 || result == worker_model
		room_model >= 0 || worker_model >= 0 || room < 0 || result == room
		room_model >= 0 || worker_model >= 0 || room >= 0 || result == base
		base < 0 || result >= 0
{
	if room_model >= 0 { return room_model }
	if worker_model >= 0 { return worker_model }
	if room >= 0 { return room }
	return base
}

// A disabled conversation beats a general model override. Only an
// explicit room override for this model can turn compaction back on.
// -1 is absent, 0 is false and 1 is true.
pub fn budget_enabled(base bool, room int, worker_model int, room_model int) bool
	ensures
		result == (room_model == 1 || (room_model == -1 && room != 0
			&& (worker_model == 1 || (worker_model == -1 && (room == 1 || (room == -1 && base))))))
		room != 0 || !result || room_model == 1
{
	if room_model != -1 { return room_model == 1 }
	if room == 0 { return false }
	if worker_model != -1 { return worker_model == 1 }
	if room == -1 { return base }
	return room == 1
}

// A saved selection is a reference, never an independent authorization.
// 0 uses the worker default. 1 uses the named profile. -1 fails closed.
pub fn budget_selection(saved bool, matches bool, offered bool) int
	ensures
		(result == 0) == (!saved || !matches)
		(result == 1) == (saved && matches && offered)
		(result == -1) == (saved && matches && !offered)
{
	if !saved || !matches { return 0 }
	if !offered { return -1 }
	return 1
}

pub fn budget_edit(read bool, write bool, generate bool, run bool, clear bool, approved bool,
	offered bool) bool
	ensures
		result == (read && write && generate && run && (clear || (approved && offered)))
		!result || clear || (approved && offered)
{
	if !read || !write || !generate || !run { return false }
	if clear { return true }
	return approved && offered
}
