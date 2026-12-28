module contracts

// The signed-in host supplies identity, role and worker ownership.
// A history request itself cannot select a session or conversation.
pub fn history_admit(worker bool, identified bool, owns bool, conversation i64, grant bool) bool
	ensures
		result == (worker && identified && owns && grant && conversation > 0 && conversation <= 9007199254740991)
		worker || !result
		owns || !result
{
	return worker && identified && owns && conversation > 0 && conversation <= 9007199254740991 && grant
}

pub fn history_visible(owned bool, main bool, named bool, archived bool) bool
	ensures
		result == (!owned || main || named || archived)
{
	if !owned || main { return true }
	return named || archived
}

// -1 fences the writer. Replays and gaps leave the bookmark unchanged.
// A batch overlapping the watermark contributes only its unseen suffix.
pub fn history_advance(current i64, after i64, through i64, generation bool, removed bool) i64
	ensures
		(result == -1) == (!generation || removed || current < 0 || current > 9007199254740991
			|| after < 0 || through < after || through > 9007199254740991)
		result == -1 || (result >= current && result <= 9007199254740991)
		result == -1 || ((result > current) == (after <= current && through > current))
		result == -1 || result == current || result == through
{
	if !generation || removed || current < 0 || current > 9007199254740991
		|| after < 0 || through < after || through > 9007199254740991 { return -1 }
	if after > current || through <= current { return current }
	return through
}

pub fn history_entry(current i64, through i64, entry i64) bool
	ensures
		result == (current >= 0 && entry > current && entry <= through && through <= 9007199254740991)
{
	return current >= 0 && current < entry && entry <= through && through <= 9007199254740991
}

// A repair requires the exact bookmark read before checking the source.
pub fn history_repair(held i64, current i64, cut i64, same bool, removed bool) bool
	ensures
		result == (same && !removed && held == current && cut >= 0 && cut < current && current <= 9007199254740991)
{
	return same && !removed && current == held && cut >= 0 && cut < current && current <= 9007199254740991
}

pub fn history_open(startup bool, empty bool, compatible bool) bool
	ensures
		result == (compatible || (empty && startup))
		startup || !result || compatible
{
	if compatible { return true }
	return startup && empty
}

pub fn history_command(person bool, identified bool, serving bool, provider bool) bool
	ensures
		result == (person && identified && serving && provider)
{
	return serving && person && identified && provider
}

// Match the private result ticket as well as the current grant. An old
// provider, an index repair or a removal can all invalidate a result.
pub fn history_release(command bool, ticket bool, before bool, after bool, present bool) bool
	ensures
		result == (command && ticket && before && after && present)
		after || !result
		present || !result
{
	return command && ticket && before && after && present
}
