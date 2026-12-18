module hashish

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

fn oauth_cache_entry(path string, directory bool, home bool) !bool {
	$if windows {
		// Windows lstat follows symbolic links. Reject junctions as well.
		wide := path.to_wide()
		attr := C.GetFileAttributesW(wide)
		unsafe { free(wide) }
		if attr != u32(C.INVALID_FILE_ATTRIBUTES) && attr & u32(C.FILE_ATTRIBUTE_REPARSE_POINT) != 0 {
			return error(oauth_cache_error)
		}
	}
	st := os.lstat(path) or {
		if err.code() == C.ENOENT { return false }
		return error(oauth_cache_error)
	}
	if directory {
		if st.get_filetype() != .directory { return error(oauth_cache_error) }
	} else if st.get_filetype() != .regular || st.nlink != 1 {
		return error(oauth_cache_error)
	}
	$if !windows {
		// The parent may be readable but must not permit another user to
		// replace the directory. The cache itself must be owner-only.
		unsafe_mode := if home { st.mode & 0o022 != 0 } else { st.mode & 0o077 != 0 }
		if st.uid != u32(os.geteuid()) || unsafe_mode { return error(oauth_cache_error) }
	}
	return true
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
	if data.len == 0 || data.len > 65536 { return error(oauth_cache_error) }
	path := oauth_cache_path(home, true)!
	$if windows {
		replace_text(path, oauth_dpapi(data, false)!) or { return error(oauth_cache_error) }
	} $else {
		// Create with private permissions from the first byte, independent of umask.
		tmp := path + '.' + rand.uuid_v4()
		fd := C.open(&char(tmp.str), C.O_WRONLY | C.O_CREAT | C.O_EXCL | C.O_CLOEXEC, 0o600)
		if fd < 0 { return error(oauth_cache_error) }
		written := C.write(fd, data.str, uint(data.len))
		closed := C.close(fd)
		if int(written) != data.len || closed != 0 {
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
	if os.file_size(path) > 131072 { return error(oauth_cache_error) }
	data := os.read_file(path) or { return error(oauth_cache_error) }
	if data.len == 0 { return error(oauth_cache_error) }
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
