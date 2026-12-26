module contracts

// Each migration runs inside the writer's transaction. -1 refuses an
// unknown, damaged or read-only legacy schema. 0 means no DDL is needed.
pub fn pi_schema_step(version int, matches bool, writer bool) int
	ensures
		result >= -1 && result <= 3
		(result == -1) == (!matches || version < 0 || version > 3 || (!writer && version != 3))
		(result == 0) == (matches && version == 3)
		result <= 0 || (writer && matches && version >= 0 && version < 3 && result == version + 1)
{
	if !matches || version < 0 || version > 3 { return -1 }
	if version == 3 { return 0 }
	if !writer { return -1 }
	return version + 1
}

// Pi stores next_id as decimal text, including the exhausted sentinel.
// next_seq is an INTEGER read by node:sqlite, and must remain JS-safe.
pub fn pi_metadata(next_id i64, greatest i64, next_seq i64, last_seen i64) bool
	ensures
		result == (next_id >= 2 && next_id <= 9007199254740992 && next_id > greatest
			&& next_seq >= 1 && next_seq <= 9007199254740991 && next_seq > last_seen && last_seen >= 0)
{
	if next_id < 2 || next_id > 9007199254740992 || next_id <= greatest { return false }
	if last_seen < 0 || next_seq <= last_seen { return false }
	return next_seq <= 9007199254740991
}

// Previous is zero only for the first retained revision. Current-only
// history begins with its latest base and disappears on retirement.
pub fn pi_revision(created i64, retired i64, previous i64, seq i64, head i64, latest bool, base bool) bool
	ensures
		result == (created > 0 && created <= seq && seq <= head && head <= 9007199254740990
			&& previous >= 0 && previous < seq
			&& (previous != 0 || (base && (latest || seq == created)))
			&& (!latest || ((!base || previous == 0) && retired == 0))
			&& (retired == 0 || (retired >= seq && retired <= head)))
{
	if created < 1 || seq < created || seq > head || head > 9007199254740990
		|| previous < 0 || previous >= seq { return false }
	if retired != 0 && (seq > retired || retired > head || latest) { return false }
	if previous == 0 { return base && (latest || seq == created) }
	return !latest || !base
}

pub fn pi_clear_revisions(latest bool, base bool, retire bool) bool
	ensures
		result == (latest && (base || retire))
{
	if !latest { return false }
	return base || retire
}

// Return the new next_seq, or zero for an invalid publication. The request
// can have an accepted prefix. Never issue a sequence for the refused tail.
pub fn pi_next_sequence(writer bool, current i64, expected i64, count int) i64
	ensures
		result == 0 || (result > current && result <= 9007199254740991)
		(result > 0) == (writer && expected >= 0 && current == expected && count >= 1
			&& count <= 64 && current <= 9007199254740990 - i64(count))
		result == 0 || result == expected + i64(count) + 1
{
	if !writer || current != expected || expected < 0 || count < 1 || count > 64 { return 0 }
	if current > 9007199254740990 - i64(count) { return 0 }
	return current + i64(count) + 1
}

pub fn pi_receipt(committed bool, head i64, count int, index int) i64
	ensures
		result >= 0 && result <= 9007199254740990
		(result > 0) == (committed && count > 0 && count <= 64 && index >= 0 && index < count
			&& head >= 0 && head <= 9007199254740990 - i64(count))
		result == 0 || (result == head + i64(index) + 1 && result <= head + i64(count))
{
	if !committed || count <= 0 || count > 64 || index < 0 || index >= count
		|| head < 0 || head > 9007199254740990 - i64(count) { return 0 }
	return head + i64(index) + 1
}
