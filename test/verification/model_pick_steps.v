module contracts

fn pick_default_is_not_loading(provider int, model int, level int) bool
	ensures
		result
{
	loading := pick_kind(true, false, provider, model, level)
	inherited := pick_kind(false, true, provider, model, level)
	same := pick_relation(loading, inherited, true, true, true)
	return same == 0 && !pick_visible(true, true, true, true, same == 1)
		&& pick_relation(inherited, inherited, false, false, false) == 1
		&& !pick_allowed(true, true, true, true, inherited, loading)
}

fn pick_overlap_keeps_latest(saved int, taken bool) bool
	requires
		saved >= 0 && saved <= 2
	ensures
		result
{
	current := pick_kind(false, false, 1, 1, 3)
	first := pick_allowed(true, true, true, true, saved, current)
	second := pick_allowed(true, true, true, true, current, current)
	stale := pick_reply(true, true, first, !second, taken)
	latest := pick_reply(true, true, second, true, taken)
	return first && second && stale != 1 && stale != 3
		&& (stale == 2) == !taken && (latest == 1) == taken && (latest == 3) == !taken
		&& pick_reply(true, true, false, true, taken) == 0
}

fn pick_revoke_denies_every_reply(read bool, configure bool, current bool, taken bool) bool
	requires
		!read || !configure
	ensures
		result
{
	return !pick_allowed(true, read, configure, true, 2, 2)
		&& !pick_visible(true, read, configure, true, true)
		&& pick_reply(true, read && configure, true, current, taken) == 0
		&& pick_reply(false, true, true, current, taken) == 0
}

fn pick_accept_removes_repeated_choice(provider bool, model bool, level bool) bool
	ensures
		result
{
	relation := pick_relation(2, 2, provider, model, level)
	result_code := pick_reply(true, true, true, true, true)
	retained := result_code != 1 || relation != 1
	return (pick_visible(true, true, true, true, retained) == !(provider && model && level))
		&& (relation == 2) == (provider && model && !level)
}

fn pick_rejects_invalid_choice(provider int, model int, level int) bool
	ensures
		result
{
	next := pick_kind(false, false, provider, model, level)
	allowed := pick_allowed(true, true, true, true, 1, next)
	return allowed == (provider >= 1 && provider <= 200 && model >= 1 && model <= 200 && level >= 0 && level <= 6)
		&& !pick_allowed(true, true, true, false, 1, next)
}
