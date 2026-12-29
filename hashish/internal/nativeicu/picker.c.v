module nativeicu

// Resolve the optional picker API separately. A missing collation
// library must not disable tool search. Use the same trusted system
// directory and ICU version for all of the functions in one operation.
import dl
import sync

type CollatorOpen = fn (&char, &i32) voidptr
type CollatorKey = fn (voidptr, &u16, i32, &u8, i32) i32

struct PickerApi {
	nfkd  Nfc          = unsafe { nil }
	open  CollatorOpen = unsafe { nil }
	key   CollatorKey  = unsafe { nil }
	close CloseWord    = unsafe { nil }
	ready bool
}

fn bind_picker(api Api, handle voidptr) !PickerApi {
	if handle == 0 { return error(unavailable) }
	return PickerApi{
		nfkd: Nfc(dl.sym_opt(api.handle, 'unorm2_getNFKDInstance' + api.suffix)!)
		open: CollatorOpen(dl.sym_opt(handle, 'ucol_open' + api.suffix)!)
		key: CollatorKey(dl.sym_opt(handle, 'ucol_getSortKey' + api.suffix)!)
		close: CloseWord(dl.sym_opt(handle, 'ucol_close' + api.suffix)!)
		ready: true
	}
}

fn load_picker() PickerApi {
	api := bindings() or { return PickerApi{} }
	if api.locale_lib == '' {
		return bind_picker(api, api.handle) or { PickerApi{} }
	}
	handle := dl.open(api.locale_lib, dl.rtld_now)
	return bind_picker(api, handle) or {
		if handle != 0 { dl.close(handle) }
		PickerApi{}
	}
}

const picker_library = sync.new_lazy_lock[PickerApi](load_picker)

fn picker_bindings() !PickerApi {
	mut once := picker_library
	api := once.get()
	if !api.ready { return error('Model search requires system ICU') }
	return api
}
