module nativefs

import os

fn append_uploads(root string, session string, names []string, files map[string]string, guard fn () bool) ! {
	parent := publication_directory(root)!
	defer { C.CloseHandle(parent) }
	path := os.join_path(root, session)
	// Hold both directories without delete sharing during every CREATE_NEW.
	child := publication_directory(path)!
	defer { C.CloseHandle(child) }
	if !guard() { return error(upload_failed) }
	write_recovery_stage(path, names, files)!
}
