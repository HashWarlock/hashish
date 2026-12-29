module contracts

fn web_image_published(web bool, count int, tools int, commands int, sections bool,
	code int, size int, approved bool, copied bool, cleaned bool, current bool,
	granted bool, matched int) bool
	ensures
		!result || (web && tools == 0 && commands == 0 && !sections && count == matched && count >= 1)
		!result || (code == 0 && size > 8 && size <= 1048576 && approved && copied && cleaned)
		!result || (current && granted)
{
	return fixture_web_plan(web, count, tools, commands, sections)
		&& fixture_compile_result(code, size, approved, copied, cleaned)
		&& fixture_web_release(current, granted, count, matched, size)
}

fn web_confined_section(id int, seen int, duplicate bool, offset int, length int, bytes int) int
	ensures
		result == -1 || (id != 2 && id != 8 && seen >= 0 && seen < 64)
		result == -1 || (offset >= 0 && result >= offset && result <= bytes && bytes <= 1048576)
		!duplicate || result == -1 || id == 0
{
	if !fixture_web_section(id, seen, duplicate) { return -1 }
	return fixture_web_end(offset, length, bytes)
}

fn web_cached_release(was_granted bool, open bool, same bool, active bool, count int, size int) bool
	ensures
		!result || (was_granted && open && same && active && count > 0 && size <= 1048576)
		!was_granted || !open || !same || active || !result
{
	if fixture_facet_start(open, was_granted, same, true, false) != 1 { return false }
	return fixture_web_release(same, active, count, count, size)
}
