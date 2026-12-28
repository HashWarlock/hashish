module contracts

pub fn language_reset_step(offered bool, device bool) bool
	ensures
		result
{
	state := web_choice(false, offered)
	source := language_source(state == 1, device, true, false)
	return state == 0 && ((device && source == 2) || (!device && source == 3))
}

pub fn language_unavailable_step(matched bool, device bool) bool
	ensures
		result
{
	// A missing exact tag may still have a base or related catalog.
	state := web_choice(true, false)
	source := language_source(matched, device, true, false)
	return state == 2 && (source == 1) == matched && source != 4
}

pub fn language_persist_step(device bool, version i64) bool
	ensures
		result
{
	enabled := web_controls(true, true, version, 1)
	state := web_choice(enabled, true)
	source := language_source(state == 1, device, true, false)
	return (source == 1) == (version == 1)
}

pub fn language_revoked_step(available bool, light bool, dark bool) bool
	ensures
		result
{
	enabled := web_controls(false, available, 1, 1)
	return web_scheme(enabled, light, dark) == 0 && web_choice(enabled, true) == 0
}

pub fn language_failure_step(authorized bool, device bool) bool
	ensures
		result
{
	enabled := web_controls(authorized, false, 1, 1)
	return language_source(enabled, device, true, false) != 1 && web_scheme(enabled, true, false) == 0
}

pub fn language_request_step(present bool, count int, size int, ascii bool) bool
	ensures
		result
{
	page := web_languages(present, true, count)
	valid := web_language_tag(true, size, ascii)
	return page != 1 || !valid || (present && ascii && count >= 0 && count <= 16 && size > 0 && size <= 255)
}
