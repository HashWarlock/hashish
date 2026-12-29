module nativefs

fn append_uploads(root string, session string, names []string, files map[string]string, guard fn () bool) ! {
	flags := C.O_DIRECTORY | C.O_RDONLY | C.O_CLOEXEC | C.O_NOFOLLOW
	parent := C.open(&char(root.str), flags)
	if parent < 0 { return error(upload_failed) }
	defer { C.close(parent) }
	child := C.openat(parent, &char(session.str), flags)
	if child < 0 { return error(upload_failed) }
	defer { C.close(child) }
	mut info := C.stat{}
	if C.fstat(child, &info) != 0 || info.st_uid != u32(C.geteuid())
		|| u32(info.st_mode) & 0o777 != 0o700 || !guard() {
		return error(upload_failed)
	}
	write_recovery_files(child, names, files)!
	mut entry := C.stat{}
	if C.fstatat(parent, &char(session.str), &entry, C.AT_SYMLINK_NOFOLLOW) != 0
		|| info.st_dev != entry.st_dev || info.st_ino != entry.st_ino {
		return error(upload_failed)
	}
}
