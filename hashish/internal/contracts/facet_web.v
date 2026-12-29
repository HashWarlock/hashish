module contracts

// Browser fixtures declare only pure entry points. Neither worker nor
// server capabilities can ride along with a web build.
pub fn fixture_web_plan(web bool, exports int, tools int, commands int, sections bool) bool
	ensures
		result == (web && exports >= 1 && exports <= 32 && tools == 0 && commands == 0 && !sections)
		!result || (web && exports + 4 <= 36)
{
	return web && exports >= 1 && exports <= 32 && tools == 0 && commands == 0 && !sections
}

// Read a sized field only after its prefix. Avoid wrapping the cursor
// on malformed lengths, including on hosts with 32-bit indexing.
pub fn fixture_web_end(cursor int, size int, limit int) int
	ensures
		result == -1 || (cursor >= 0 && result >= cursor && result <= limit && limit <= 1048576)
		result == -1 || result - cursor == size
		(result >= 0) == (limit >= 0 && limit <= 1048576 && cursor >= 0 && cursor <= limit
			&& size >= 0 && size <= limit - cursor)
{
	if limit < 0 || limit > 1048576 || cursor < 0 || cursor > limit || size < 0
		|| size > limit - cursor { return -1 }
	return cursor + size
}

// Only sections emitted by the pinned backend are accepted. A fixture
// cannot request host imports (2) or implicit code on instantiation (8).
pub fn fixture_web_section(id int, sections int, duplicate bool) bool
	ensures
		result == (id >= 0 && id <= 12 && id != 2 && id != 8 && sections >= 0
			&& sections < 64 && (id == 0 || !duplicate))
		!result || (sections + 1 <= 64 && id != 2 && id != 8)
{
	return id >= 0 && id <= 12 && id != 2 && id != 8 && sections >= 0
		&& sections < 64 && (id == 0 || !duplicate)
}

pub fn fixture_web_release(current bool, permit bool, exports int, matched int, bytes int) bool
	ensures
		result == (current && permit && exports >= 1 && exports <= 32 && matched == exports
			&& bytes > 8 && bytes <= 1048576)
		!result || (current && permit && matched > 0 && matched <= 32)
{
	return current && permit && exports >= 1 && exports <= 32 && matched == exports
		&& bytes > 8 && bytes <= 1048576
}
