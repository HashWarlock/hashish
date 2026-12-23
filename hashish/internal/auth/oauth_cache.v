module auth

import hashish.internal.contracts
import os

const oauth_cache_error = 'Cannot safely retire the legacy Hashish session. Check your OS profile permissions.'

// Legacy files are read solely for one-time migration. Never write session
// material to this path, including when the native store is unavailable.
fn oauth_cache_metadata(path string) !contracts.CacheEntry {
	// On Windows lstat follows links. is_link checks the reparse attribute
	// separately, including junctions and dangling links.
	windows := $if windows { true } $else { false }
	if windows && os.is_link(path) {
		return contracts.CacheEntry{ reparse: true }
	}
	st := os.lstat(path) or {
		if err.code() != os.error_code_noent { return error(oauth_cache_error) }
		return contracts.CacheEntry{ missing: true }
	}
	kind := st.get_filetype()
	return contracts.CacheEntry{
		directory: kind == .directory
		regular:   kind == .regular
		links:     st.nlink
		windows:   windows
		owner:     st.uid == u32(os.geteuid())
		mode:      st.mode
	}
}

fn oauth_cache_entry(path string, directory bool, home bool) !bool {
	entry := oauth_cache_metadata(path)!
	if !contracts.cache_entry_allowed(entry, directory, home) { return error(oauth_cache_error) }
	return !entry.missing
}

fn legacy_path(home string) !string {
	if !os.is_absolute(home) || !oauth_cache_entry(home, true, true)! {
		return error(oauth_cache_error)
	}
	dir := os.join_path(home, '.hashstack-auth')
	if !oauth_cache_entry(dir, true, false)! { return '' }
	path := os.join_path(dir, 'session')
	if !oauth_cache_entry(path, false, false)! { return '' }
	return path
}

fn legacy_session(home string) !string {
	path := legacy_path(home)!
	if path == '' { return '' }
	if !contracts.session_size_allowed(os.file_size(path), true) { return error(oauth_cache_error) }
	data := os.read_file(path) or { return error(oauth_cache_error) }
	if !contracts.session_size_allowed(u64(data.len), true) { return error(oauth_cache_error) }
	$if windows {
		return oauth_dpapi(data, true)!
	}
	return data
}

fn retire_legacy(home string) ! {
	path := legacy_path(home)!
	if path != '' { os.rm(path) or { return error(oauth_cache_error) } }
}
