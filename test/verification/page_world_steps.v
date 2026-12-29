module contracts

pub fn world_guest_steps(live bool, named bool, redeemed bool, reused_owner bool,
	valid bool, cancelled bool) bool
	ensures
		result == (live && named && redeemed && !reused_owner && valid && !cancelled)
		!result || (redeemed && !reused_owner)
{
	mode := world_identity('guest', named, live)
	return world_sign_in(mode, !cancelled, valid, reused_owner, redeemed, false)
}

pub fn world_editor_steps(live bool, assigned bool, refused bool, owner bool) bool
	ensures
		result == (live && assigned && !refused && !owner)
{
	mode := world_identity('editor', true, live)
	return world_sign_in(mode, !refused, true, owner, false, assigned)
}

pub fn world_refused_steps(role string, valid bool) bool
	ensures
		!result
{
	mode := world_identity(role, true, true)
	return world_sign_in(mode, true, valid, false, false, false)
}

pub fn world_probe_steps(allowed bool, count int, width int, same bool, size int) bool
	ensures
		!result || (allowed && same && count >= 0 && count <= 32
			&& width > 0 && width <= 4096 && size >= 0 && size <= 1024)
{
	if !world_probe(allowed, true, true, count, width) { return false }
	return world_attribute(true, 1, size, same)
}
