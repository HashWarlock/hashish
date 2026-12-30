module main

// Pointer distance and keyboard increments use the parent split's units.
// The host computes lo and hi from just the two participating children.
// Return the first child's fraction of the pair, as in Pi's ResizeEdit.
pub fn tab_share(a f64, b f64, delta f64, low f64, high f64) f64 {
	if !(a > 0.0 && b > 0.0 && low > 0.0 && low <= high && high <= a + b)
		|| delta != delta {
		return -1.0
	}
	before := a + delta
	if before <= low { return low / (a + b) }
	if before >= high { return high / (a + b) }
	return before / (a + b)
}
