module main

// Nonnegative units are UTF-16. A negative index refers to an existing
// object in the caller's private table, never a marker in pasted text.
@[wasm_import_namespace: 'prompt']
fn WASM.unit(row int, offset int) int

@[wasm_import_namespace: 'prompt']
fn WASM.emit(unit int)

fn low(unit int) bool {
	return unit >= 0xdc00 && unit <= 0xdfff
}

pub fn splice(length int, first int, last int, added int) int {
	caret := prompt_cut(length, first, last, added)
	if caret < 0 { return -1 }
	// Reject a split even if the surviving halves would form a new pair.
	if (first < length && low(WASM.unit(0, first)))
		|| (last < length && low(WASM.unit(0, last))) { return -1 }
	mut pair := false
	mut chips := 0
	mut seen := 0
	for at := 0; at < caret + (length - last); at++ {
		old := prompt_origin(at, first, last, caret, length)
		if old == -2 { return -1 }
		unit := if old == -1 { WASM.unit(1, at - first) } else { WASM.unit(0, old) }
		if unit < -8 || unit > 65535 || pair != low(unit) { return -1 }
		pair = unit >= 0xd800 && unit <= 0xdbff
		if unit < 0 {
			bit := 1 << (-unit - 1)
			if chips == 4 || seen & bit != 0 { return -1 }
			seen |= bit
			chips++
		}
		WASM.emit(unit)
	}
	if pair { return -1 }
	return caret
}
