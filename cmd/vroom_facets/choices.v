module main

// These bodies are compiled to WebAssembly. The verifier also reads the
// marked postconditions, which the pinned WebAssembly backend cannot parse.

// A registration belongs to the exact script element loading this pair.
// Reject the entire load after a duplicate or a mismatched registration.
pub fn facet_register(first bool, owner bool, digest bool, callable bool) bool
// verify 	ensures
// verify 		result == (first && owner && digest && callable)
{
	return first && owner && digest && callable
}

// Only a completed, still current load can enter the CommonJS adapter.
pub fn facet_loaded(complete bool, single bool, current bool) bool
// verify 	ensures
// verify 		result == (complete && single && current)
{
	return complete && single && current
}

pub fn facet_require(text bool, own bool) bool
// verify 	ensures
// verify 		result == (text && own)
{
	return text && own
}

pub fn facet_export(object_value bool, setup bool) bool
// verify 	ensures
// verify 		result == (object_value && setup)
{
	return object_value && setup
}

// Refresh and teardown retire the previous page's scope. Never dispatch
// a retained button after an identity, product or permission change.
pub fn facet_mount(current bool, listed bool, read bool, eligible bool, ready bool) bool
// verify 	ensures
// verify 		result == (current && listed && read && eligible && ready)
// verify 		!current || !result || (listed && read)
{
	if !current || !listed || !read { return false }
	return eligible && ready
}

pub fn facet_contribution(first bool, supported bool, synchronous bool) bool
// verify 	ensures
// verify 		result == (first && supported && synchronous)
{
	return synchronous && first && supported
}
