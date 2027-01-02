module roomplugins

import encoding.utf8

fn placed_segments(parts []string) bool {
	return parts.all(it !in ['', '.', '..'])
}

// Check the same joined spelling on every OS, including a share's
// required trailing slash at its root. Never normalize an invalid input.
pub fn session_folder_valid(path string) bool {
	if path.len !in 1 .. 4097 || path.contains_u8(0) || !utf8.validate_str(path) {
		return false
	}
	if path[0] == `/` {
		return path == '/' || placed_segments(path[1..].split('/'))
	}
	if path.contains('/') { return false }
	if path.len >= 3 && path[0].is_letter() && path[1..3] == ':\\' {
		return path.len == 3 || placed_segments(path[3..].split('\\'))
	}
	if !path.starts_with('\\\\') { return false }
	parts := path[2..].split('\\')
	if parts.len < 3 || parts[0] == '?' || !placed_segments(parts[..2]) { return false }
	return (parts.len == 3 && parts[2] == '') || placed_segments(parts[2..])
}
