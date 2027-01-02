module contracts

// Identifiers and payloads stay at the boundary. An authorized transcript
// treats its first frame as history, including completed nested calls.
pub fn arrival_watch(watched bool, present bool, done bool) bool
	ensures
		result == (present && (watched || !done))
		!result || present
		!result || !done || watched
{
	return present && (watched || !done)
}

// 0 ignore, 1 retain progress, 2 consume silently, 3 deliver once.
// A failed call also consumes its ID before a parent result can list it.
pub fn arrival_nested(watched bool, wanted bool, first bool, told bool, summary bool,
	failed bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!watched || !wanted || told)
		(result == 1) == (watched && wanted && !told && !summary)
		(result >= 2) == (watched && wanted && !told && summary)
		(result == 3) == (watched && wanted && !first && !told && summary && !failed)
{
	if !watched || !wanted || told { return 0 }
	if !summary { return 1 }
	return if first || failed { 2 } else { 3 }
}

pub fn arrival_listed(watched bool, script bool, wanted bool, told bool, ok bool) bool
	ensures
		result == (watched && script && wanted && !told && ok)
		!result || (wanted && !told)
{
	return watched && script && wanted && !told && ok
}

// Entries advance even while nothing is watched. Existing history must
// not notify a future tool with a reused call ID.
pub fn arrival_fresh(newest i64, id i64) bool
	ensures
		result == (newest >= 0 && newest < id && id <= 9007199254740991)
		!result || id > 0
{
	return newest >= 0 && newest < id && id <= 9007199254740991
}
