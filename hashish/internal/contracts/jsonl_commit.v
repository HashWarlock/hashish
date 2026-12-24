module contracts

// Compare the sequence before any writes. Leave room for the whole
// request within the integer range shared with the Pi reader.
pub fn jsonl_can_commit(clean bool, actual i64, expected i64, count int) bool
	ensures
		result == (clean && actual == expected && expected >= 0 && count >= 1 && count <= 64
			&& expected <= 9007199254740991 - i64(count))
{
	if !clean || actual != expected || expected < 0 { return false }
	if count < 1 || count > 64 { return false }
	return expected <= 9007199254740991 - i64(count)
}

// Pi can accept a prefix. The CLI publishes a new directory only after
// every batch succeeded and an independent reopen reproduced its bytes.
pub fn jsonl_publishable(requested int, accepted int, refused bool, stable bool) bool
	ensures
		result == (requested > 0 && requested <= 64 && accepted == requested && !refused && stable)
{
	if refused || !stable || requested < 1 || requested > 64 { return false }
	return requested == accepted
}
