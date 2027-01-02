module nativeprocess

import hashish.internal.contracts

// Allocate the target here. Callers can never pass arbitrary pointers,
// interior addresses, stack values or a manually freed object to Boehm.
pub fn generation_mark(number int) !(&contracts.GenerationMark, GCWeakReference) {
	mark := &contracts.GenerationMark{number}
	weak := unsafe { gc_weak_reference(mark) } or {
		return error('Plugin retention checks require Boehm weak references')
	}
	if isnil(weak.get()) || mark.number != number { return error('Invalid generation handle') }
	return mark, weak
}
