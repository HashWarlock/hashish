module hashish

// V already includes windows.h for os. Adding a header here suppresses the
// C prototypes for the entire module, including the SQLite ABI bindings.
fn C.MoveFileExW(existing &u16, replacement &u16, flags u32) i32

// V 0.5.3's os.rename uses _wrename, which fails if the target exists.
fn windows_replace_file(temp string, path string) ! {
	src := temp.replace('/', '\\').to_wide()
	dst := path.replace('/', '\\').to_wide()
	defer {
		unsafe {
			free(src)
			free(dst)
		}
	}
	if C.MoveFileExW(src, dst, C.MOVEFILE_REPLACE_EXISTING) == 0 {
		code := C.GetLastError()
		return error_with_code('Cannot replace ${path} (Windows error ${code})', int(code))
	}
}
