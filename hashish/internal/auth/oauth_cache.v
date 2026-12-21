module auth

import hashish.internal.contracts
import hashish.internal.nativefs
import hashish.internal.storage { replace_file, replace_text }
import os
import rand

const oauth_cache_error = 'Cannot use the private Hashish session cache'
const oauth_missing = 'No saved session. Run hashish login.'

// The caller's OS profile is the trust boundary. Never accept a cache path
// from a catalog, a request, or a project-specific environment override.
fn save_oauth_cache(data string) ! {
	save_oauth_cache_at(os.user_home_dir()!, data)!
}

fn read_oauth_cache() !string {
	return read_oauth_cache_at(os.user_home_dir()!)!
}

fn clear_oauth_cache() ! {
	clear_oauth_cache_at(os.user_home_dir()!)!
}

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

fn oauth_cache_path(home string, create bool) !string {
	if !os.is_absolute(home) || !oauth_cache_entry(home, true, true)! {
		return error(oauth_cache_error)
	}
	dir := os.join_path(home, '.hashstack-auth')
	if !oauth_cache_entry(dir, true, false)! {
		if !create { return '' }
		os.mkdir(dir, mode: 0o700) or { return error(oauth_cache_error) }
		if !oauth_cache_entry(dir, true, false)! { return error(oauth_cache_error) }
	}
	path := os.join_path(dir, 'session')
	if !oauth_cache_entry(path, false, false)! && !create { return '' }
	return path
}

fn save_oauth_cache_at(home string, data string) ! {
	if !contracts.session_size_allowed(u64(data.len), false) { return error(oauth_cache_error) }
	path := oauth_cache_path(home, true)!
	$if windows {
		replace_text(path, oauth_dpapi(data, false)!) or { return error(oauth_cache_error) }
	} $else {
		tmp := path + '.' + rand.uuid_v4()
		written, closed := nativefs.write_private(tmp, data) or { return error(oauth_cache_error) }
		if !contracts.write_complete(data.len, written, closed) {
			os.rm(tmp) or {}
			return error(oauth_cache_error)
		}
		replace_file(tmp, path) or {
			os.rm(tmp) or {}
			return error(oauth_cache_error)
		}
	}
}

fn read_oauth_cache_at(home string) !string {
	path := oauth_cache_path(home, false)!
	if path == '' { return error(oauth_missing) }
	if !contracts.session_size_allowed(os.file_size(path), true) { return error(oauth_cache_error) }
	data := os.read_file(path) or { return error(oauth_cache_error) }
	if !contracts.session_size_allowed(u64(data.len), true) { return error(oauth_cache_error) }
	$if windows {
		return oauth_dpapi(data, true)!
	}
	return data
}

fn clear_oauth_cache_at(home string) ! {
	path := oauth_cache_path(home, false)!
	if path != '' {
		os.rm(path) or { return error(oauth_cache_error) }
	}
}
