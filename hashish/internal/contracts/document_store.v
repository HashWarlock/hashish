module contracts

// Chord's schema-4 metadata and outbox must describe the same head.
// A trimmed or disabled log may be empty, never ahead of the store.
pub fn persistence_head(head i64, next i64, used i64, enabled bool, floor i64, tail i64) bool
	ensures
		result == (head >= 0 && head <= 9007199254740991 && next >= 2 && next <= 9007199254740991
			&& used >= 0 && used < next && floor >= 0 && floor <= head && (enabled || floor == 0)
			&& ((enabled && floor < head && tail == head) || ((!enabled || floor == head) && tail == 0)))
		!result || (tail <= head && next > used)
{
	if head < 0 || head > 9007199254740991 || next < 2 || next > 9007199254740991 { return false }
	if used < 0 || used >= next || floor < 0 || floor > head { return false }
	if !enabled { return floor == 0 && tail == 0 }
	if floor == head { return tail == 0 }
	return tail == head
}

// Check the global sequence under the writer lock. Zero means refuse.
pub fn persistence_sequence(writable bool, head i64, expected i64, count int) i64
	ensures
		result >= 0 && result <= 9007199254740991
		(result > 0) == (writable && head == expected && head >= 0 && head < 9007199254740991
			&& count > 0 && count <= 128)
		result == 0 || result == head + 1
{
	if !writable || count < 1 || count > 128 { return 0 }
	if head != expected || head < 0 || head >= 9007199254740991 { return 0 }
	return head + 1
}

// Allocation is all or nothing. The last safe integer marks exhaustion.
pub fn persistence_allocate(first i64, additions int) i64
	ensures
		result == 0 || (result >= first && result <= 9007199254740991 && result == first + i64(additions))
		(result > 0) == (first >= 2 && first <= 9007199254740991 && additions >= 0 && additions <= 128
			&& first <= 9007199254740991 - i64(additions))
{
	if first < 2 || first > 9007199254740991 || additions < 0 || additions > 128 { return 0 }
	if first > 9007199254740991 - i64(additions) { return 0 }
	return first + i64(additions)
}

// Revision alone is insufficient when a key is retired then recreated.
pub fn persistence_match(id i64, revision i64, expected_id i64, expected_revision i64) bool
	ensures
		result == (id == expected_id && revision == expected_revision
			&& ((id == 0 && revision == 0) || (id >= 2 && id < 9007199254740991
			&& revision > 0 && revision <= 9007199254740991)))
{
	if id != expected_id || revision != expected_revision { return false }
	if id == 0 { return revision == 0 }
	return id >= 2 && id < 9007199254740991 && revision > 0 && revision <= 9007199254740991
}

// 0 reject, 1 absent retirement, 2 retirement, 3 creation,
// 4 retire then create, 5 delta, 6 new base.
pub fn persistence_action(revision i64, retire bool, write bool, depth int, period int) int
	requires
		revision >= 0 && revision <= 9007199254740991
		depth >= 0 && depth <= 64
		period >= 0 && period <= 64
	ensures
		result >= 0 && result <= 6
		(result == 0) == (!retire && (!write || revision == 9007199254740991))
		(result == 1) == (retire && !write && revision == 0)
		(result == 2) == (retire && !write && revision > 0)
		(result == 3) == (write && revision == 0)
		(result == 4) == (write && retire && revision > 0)
		(result == 5) == (write && !retire && revision > 0 && revision < 9007199254740991 && depth < period)
		(result == 6) == (write && !retire && revision > 0 && revision < 9007199254740991 && depth >= period)
{
	if !write {
		if !retire { return 0 }
		if revision == 0 { return 1 }
		return 2
	}
	if revision == 0 { return 3 }
	if retire { return 4 }
	if revision >= 9007199254740991 { return 0 }
	if depth < period { return 5 }
	return 6
}

pub fn persistence_part(first bool, base bool, same_version bool, previous i64, seq i64, head i64) bool
	ensures
		result == (first == base && same_version && previous >= 0 && previous < seq
			&& seq <= head && head <= 9007199254740991)
		!result || (seq > previous && seq <= head)
{
	return first == base && same_version && previous >= 0 && previous < seq
		&& seq <= head && head <= 9007199254740991
}
