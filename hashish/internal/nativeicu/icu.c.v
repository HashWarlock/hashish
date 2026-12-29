module nativeicu

// Native Unicode access for tool and model search. ICU's C API uses UTF-16 offsets
// and signed 32-bit error codes. The loader keeps one immutable set of
// functions for the lifetime of the process. Iterators are never shared.
import dl
import sync

type Nfc = fn (&i32) voidptr
type Normalize = fn (voidptr, &u16, i32, &u16, i32, &i32) i32
type Lower = fn (&u16, i32, &u16, i32, &char, &i32) i32
type Category = fn (i32) i8
type OpenWord = fn (i32, &char, &u16, i32, &i32) voidptr
type ReadWord = fn (voidptr) i32
type CloseWord = fn (voidptr)

struct Api {
	handle    voidptr
	suffix    string
	locale_lib string
	nfc       Nfc       = unsafe { nil }
	normalize Normalize = unsafe { nil }
	lower     Lower     = unsafe { nil }
	category  Category  = unsafe { nil }
	open      OpenWord  = unsafe { nil }
	next      ReadWord  = unsafe { nil }
	status    ReadWord  = unsafe { nil }
	close     CloseWord = unsafe { nil }
	ready     bool
}

const library = sync.new_lazy_lock[Api](load)
const unavailable = 'Unicode tool search requires system ICU'

$if windows {
	fn C.LoadLibraryExW(file_name &u16, file voidptr, flags u32) voidptr
}

fn bind(handle voidptr, suffix string, locale_lib string) !Api {
	if handle == 0 { return error(unavailable) }
	return Api{
		handle: handle
		suffix: suffix
		locale_lib: locale_lib
		nfc:       Nfc(dl.sym_opt(handle, 'unorm2_getNFCInstance' + suffix)!)
		normalize: Normalize(dl.sym_opt(handle, 'unorm2_normalize' + suffix)!)
		lower:     Lower(dl.sym_opt(handle, 'u_strToLower' + suffix)!)
		category:  Category(dl.sym_opt(handle, 'u_charType' + suffix)!)
		open:      OpenWord(dl.sym_opt(handle, 'ubrk_open' + suffix)!)
		next:      ReadWord(dl.sym_opt(handle, 'ubrk_next' + suffix)!)
		status:    ReadWord(dl.sym_opt(handle, 'ubrk_getRuleStatus' + suffix)!)
		close:     CloseWord(dl.sym_opt(handle, 'ubrk_close' + suffix)!)
		ready:     true
	}
}

fn load() Api {
	// No lookup in a product folder or a plugin's search path.
	$if windows {
		name := 'icu.dll'.to_wide()
		defer { unsafe { free(name) } }
		handle := C.LoadLibraryExW(name, unsafe { nil }, 0x800) // LOAD_LIBRARY_SEARCH_SYSTEM32
		return bind(handle, '', '') or { Api{} }
	} $else $if macos {
		handle := dl.open('/usr/lib/libicucore.A.dylib', dl.rtld_now)
		return bind(handle, '', '') or { Api{} }
	} $else {
		// Linux distribution packages version both the soname and C symbols.
		for major := 90; major >= 60; major-- {
			for base in ['/usr/lib/x86_64-linux-gnu', '/usr/lib/aarch64-linux-gnu',
				'/usr/lib64', '/usr/lib', '/lib64', '/lib'] {
				handle := dl.open('${base}/libicuuc.so.${major}', dl.rtld_now)
				if handle == 0 { continue }
				api := bind(handle, '_${major}', '${base}/libicui18n.so.${major}') or {
					dl.close(handle)
					continue
				}
				return api
			}
		}
		return Api{}
	}
}

fn bindings() !Api {
	mut once := library
	api := once.get()
	if !api.ready { return error(unavailable) }
	return api
}
