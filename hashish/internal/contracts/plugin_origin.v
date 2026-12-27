module contracts

// Roam's explicit allowSources replaces the folder default. An empty list
// therefore rejects every source. Malformed keys and rules are never grants.
pub fn plugin_origin(valid bool, folder bool, own_folders bool, listed bool, matched bool) bool
	ensures
		result == (valid && ((listed && matched) || (!listed && (!folder || own_folders))))
		!result || (valid && (!listed || matched))
{
	if !valid { return false }
	if listed { return matched }
	return own_folders || !folder
}

// Match a canonical Git host and one segment per path component. Zero
// denotes a missing port. Only the pattern may omit a port as a wildcard.
pub fn plugin_git_target(same_host bool, want int, actual int, segments int, count int) bool
	ensures
		result == (same_host && want >= 0 && want <= 65535 && actual >= 0 && actual <= 65535
			&& (want == 0 || want == actual) && segments > 0 && segments == count)
{
	if !same_host || want < 0 || want > 65535 || actual < 0 || actual > 65535 { return false }
	if segments <= 0 || segments != count { return false }
	return want == 0 || want == actual
}
