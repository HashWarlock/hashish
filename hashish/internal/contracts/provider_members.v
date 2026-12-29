module contracts

// A held interface has one fixed method set. A person can read (1)
// or manage (2). A worker can use the provider (3). Zero denies a hold.
pub fn provider_member_role(matching bool, person bool, worker bool, read bool, manage bool, use_key bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (matching && person && !worker && read && !manage)
		(result == 2) == (matching && person && !worker && manage)
		(result == 3) == (matching && !person && worker && use_key)
		matching || result == 0
		person != worker || result == 0
{
	if !matching || person == worker { return 0 }
	if worker {
		if use_key { return 3 }
		return 0
	}
	if manage { return 2 }
	if read { return 1 }
	return 0
}

// A held handle never gains rights on revalidation. Even a promotion
// requires a fresh hold. Operation zero reads the current state.
pub fn provider_member_call(held int, current int, same_grant bool, operation int) bool
	ensures
		result == (held == current && same_grant && held >= 1 && held <= 3
			&& (operation == 0 || (operation == 1 && held == 3)
			|| (operation >= 2 && operation <= 4 && held == 2)))
		!result || held == current
		!result || operation != 1 || current == 3
		!result || operation < 2 || current == 2
		!result || same_grant
{
	if held != current || !same_grant || held < 1 || held > 3 { return false }
	if operation == 0 { return true }
	if operation == 1 { return held == 3 }
	return operation >= 2 && operation <= 4 && held == 2
}

// 0 invalid, 1 model required, 2 stale, 3 missing, 4 provider-wide,
// 5 bound. Only the last two outcomes may reach the credential resolver.
pub fn provider_request_mode(model bool, revision bool, configured bool, offered bool, same bool) int
	ensures
		result >= 0 && result <= 5
		(result == 0) == (model != revision)
		(result == 1) == (!model && !revision && configured)
		(result == 2) == (model && revision && offered && !same)
		(result == 3) == (model && revision && !offered)
		(result == 4) == (!model && !revision && !configured)
		(result == 5) == (model && revision && offered && same)
{
	if model != revision { return 0 }
	if !model {
		if configured { return 1 }
		return 4
	}
	if !offered { return 3 }
	if !same { return 2 }
	return 5
}

// Never convert an access loss, failed lookup or changed route into
// an answer. A held model can disappear while key custody is checked.
pub fn provider_request_finish(before int, after int, live bool, resolved bool) int
	ensures
		result >= 0 && result <= 5
		(result == 5) == (live && resolved && before == 5 && after == 5)
		(result == 4) == (live && resolved && before == 4 && after == 4)
		(result == 1) == (live && resolved && before >= 4 && before <= 5 && after == 1)
		(result == 2) == (live && resolved && before >= 4 && before <= 5 && after == 2)
		(result == 3) == (live && resolved && before >= 4 && before <= 5 && after == 3)
		result < 4 || before == after
		live || result == 0
		resolved || result == 0
		before >= 4 || result == 0
{
	if !live || !resolved || before < 4 || before > 5 { return 0 }
	if after >= 1 && after <= 3 { return after }
	if before != after { return 0 }
	return before
}

// The prompt cache patch can change either field or both. Unknown
// retentions must be rejected by the decoder before entering this rule.
pub fn provider_patch_field(previous bool, given bool, next bool) bool
	ensures
		result == ((given && next) || (!given && previous))
		given || result == previous
		!given || result == next
{
	if given { return next }
	return previous
}
