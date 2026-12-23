module roomfs

// These logical stage roots exist at every room revision, including the
// first revision and rooms originally created before filesystem support.
pub const stages = ['plan', 'design', 'build', 'verify', 'release', 'operate', 'respond', 'retire']

fn portable(name string) bool {
	// Windows reserves these stems even with an extension or different case.
	if name in ['con', 'prn', 'aux', 'nul'] { return false }
	return !(name.len == 4 && (name.starts_with('com') || name.starts_with('lpt'))
		&& name[3].is_digit())
}

pub fn valid_product(value string) bool {
	return value.len in 1 .. 129 && !value.starts_with('-') && !value.ends_with('-')
		&& !value.contains('--') && value.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it == `-`)
}

pub fn valid_room(value string) bool {
	if value.len != 36 { return false }
	for i, ch in value {
		if i in [8, 13, 18, 23] {
			if ch != `-` { return false }
		} else if !ch.is_digit() && (ch < `a` || ch > `f`) {
			return false
		}
	}
	return true
}

pub fn portable_product(value string) bool {
	return valid_product(value) && portable(value)
}

// Paths are identifiers in the room namespace. Reject ambiguous paths
// before comparing a grant or opening an OS checkout on any platform.
pub fn valid_path(path string) bool {
	if path.len < 1 || path.len > 64 { return false }
	stage, file := path.split_once('/') or { return false }
	if stage !in stages { return false }
	name, ext := file.split_once('.') or { return false }
	if name.len == 0 || !name[0].is_alnum() || ext !in ['md', 'txt', 'json'] || !portable(name) {
		return false
	}
	return name.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it == `-` || it == `_`)
}
