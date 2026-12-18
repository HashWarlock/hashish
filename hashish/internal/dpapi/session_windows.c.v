module dpapi

// Keep Windows SDK prototypes in their own module. A C include in the
// parent module would also suppress V's headerless SQLite declarations.
#include <windows.h>

// User-scoped Windows Data Protection API. Restrict loading to System32.
// Both functions take a DATA_BLOB, five optional/flag fields and an output
// DATA_BLOB. Passing NULL for the description works in both directions.
struct DpapiBlob {
	size u32
	data &u8 = unsafe { nil }
}

type DpapiOperation = fn (&DpapiBlob, voidptr, voidptr, voidptr, voidptr, u32, &DpapiBlob) i32

fn C.LoadLibraryExW(file_name &u16, file voidptr, flags u32) voidptr
fn C.GetProcAddress(handle voidptr, procname &u8) voidptr
fn C.FreeLibrary(handle voidptr) bool

pub fn transform(value string, decrypt bool) ?string {
	name := 'crypt32.dll'.to_wide()
	lib := C.LoadLibraryExW(name, 0, 0x800) // LOAD_LIBRARY_SEARCH_SYSTEM32
	unsafe { free(name) }
	if isnil(lib) { return none }
	defer { C.FreeLibrary(lib) }
	symbol := if decrypt { 'CryptUnprotectData' } else { 'CryptProtectData' }
	address := C.GetProcAddress(lib, symbol.str)
	if isnil(address) { return none }
	operation := DpapiOperation(address)
	input := DpapiBlob{u32(value.len), value.str}
	mut output := DpapiBlob{}
	if operation(&input, 0, 0, 0, 0, 1, &output) == 0 { // CRYPTPROTECT_UI_FORBIDDEN
		return none
	}
	defer { C.LocalFree(output.data) }
	return unsafe { output.data.vstring_with_len(int(output.size)).clone() }
}
