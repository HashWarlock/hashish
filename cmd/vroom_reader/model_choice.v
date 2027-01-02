module main

// Pi plugins/transcript/model-choice.ts (MIT, docs/vroom/PI-LICENSE).
// The bridge owns the strings. Only lengths and equality enter Wasm.
// 0 is still loading, 1 inherits the agent default, 2 is an explicit pick.
// -1 is a malformed choice, never equal even to another malformed pick.
pub fn pick_kind(loading bool, inherited bool, provider int, model int, level int) int
	ensures
		result >= -1 && result <= 2
		(result == 0) == loading
		(result == 1) == (!loading && inherited)
		(result == 2) == (!loading && !inherited && provider > 0 && provider <= 200
			&& model > 0 && model <= 200 && level >= 0 && level <= 6)
{
	if loading { return 0 }
	if inherited { return 1 }
	if provider < 1 { return -1 }
	if provider > 200 { return -1 }
	if model < 1 { return -1 }
	if model > 200 { return -1 }
	if level < 0 { return -1 }
	if level > 6 { return -1 }
	return 2
}

// 1 means the same choice, 2 a level change within a single model.
pub fn pick_relation(left int, right int, provider bool, model bool, level bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (left == right && (left == 0 || left == 1 || (left == 2 && provider && model && level)))
		(result == 2) == (left == 2 && right == 2 && provider && model && !level)
{
	if left != right { return 0 }
	if left == 0 { return 1 }
	if left == 1 { return 1 }
	if left != 2 { return 0 }
	if !provider { return 0 }
	if !model { return 0 }
	if level { return 1 }
	return 2
}

// A saved choice outside the entire chain of pending choices supersedes
// the chain. The ability to configure can disappear without losing read.
pub fn pick_visible(attached bool, read bool, configure bool, pending bool, over bool) bool
	ensures
		result == (attached && read && configure && pending && over)
{
	if !attached { return false }
	if !read { return false }
	if !configure { return false }
	if !pending { return false }
	return over
}

pub fn pick_allowed(attached bool, read bool, configure bool, setter bool, saved int, next int) bool
	ensures
		result == (attached && read && configure && setter && saved >= 0 && saved <= 2 && next == 2)
{
	if !attached { return false }
	if !read { return false }
	if !configure { return false }
	if !setter { return false }
	if saved < 0 { return false }
	if saved > 2 { return false }
	return next == 2
}

// 0 ignores a retired or duplicate reply, 1 prunes the accepted choice
// from its own predecessors, 2 reports an earlier refusal without changing
// a newer choice, 3 rolls back the current pick and reports its refusal.
pub fn pick_reply(live bool, allowed bool, outstanding bool, current bool, taken bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (live && allowed && outstanding && current && taken)
		(result == 2) == (live && allowed && outstanding && !current && !taken)
		(result == 3) == (live && allowed && outstanding && current && !taken)
		result == 0 || (live && allowed && outstanding)
{
	if !live { return 0 }
	if !allowed { return 0 }
	if !outstanding { return 0 }
	if taken {
		if current { return 1 }
		return 0
	}
	if current { return 3 }
	return 2
}
