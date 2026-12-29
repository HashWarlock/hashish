module contracts

// Page fixtures bind an existing owner, redeem a viewer invitation,
// or create a person with an explicit workspace role. No fallback.
pub fn world_identity(role string, name bool, live bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (live && role == 'owner')
		(result == 2) == (live && name && role == 'guest')
		(result == 3) == (live && name && (role == 'viewer' || role == 'participant'
			|| role == 'editor' || role == 'admin'))
		result == 0 || live
{
	if !live { return 0 }
	if role == 'owner' { return 1 }
	if !name { return 0 }
	if role == 'guest' { return 2 }
	if role == 'viewer' || role == 'participant' || role == 'editor' || role == 'admin' { return 3 }
	return 0
}

pub fn world_sign_in(mode int, live bool, valid bool, owner bool, made bool, assigned bool) bool
	ensures
		result == (live && valid && ((mode == 1 && owner)
			|| (mode == 2 && !owner && made) || (mode == 3 && !owner && assigned)))
		!result || (mode >= 1 && mode <= 3 && live && valid)
		!result || mode != 2 || (!owner && made)
		!result || mode != 3 || (!owner && assigned)
{
	if !live || !valid { return false }
	if mode == 1 { return owner }
	if owner { return false }
	return (mode == 2 && made) || (mode == 3 && assigned)
}

// The only navigation action that takes a query is built by the
// trusted page fixture. The browser never accepts a raw URL.
pub fn world_probe(workspace bool, name bool, params bool, count int, bytes int) bool
	ensures
		result == (workspace && name && params && count >= 0 && count <= 32
			&& bytes > 0 && bytes <= 4096)
		!result || (workspace && name && params)
		!result || (count <= 32 && bytes <= 4096)
{
	return workspace && name && params && count >= 0 && count <= 32 && bytes > 0 && bytes <= 4096
}

pub fn world_attribute(valid bool, count int, size int, unique bool) bool
	ensures
		result == (valid && count >= 0 && count <= 256 && size >= 0 && size <= 1024 && unique)
		!result || (valid && unique && count <= 256 && size <= 1024)
{
	return valid && count >= 0 && count <= 256 && size >= 0 && size <= 1024 && unique
}
