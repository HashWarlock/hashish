module contracts

// A retained snapshot establishes a writable source only at its first
// publication. It cannot replace a declared source or initialize a replica.
pub fn archive_target(replica bool, revision int, empty bool, writer bool) bool
	ensures
		result == (writer && !replica && revision == 0 && empty)
{
	if !writer || replica { return false }
	return revision == 0 && empty
}

// Only a complete schema 4 Durable archive fits this adapter. The first
// sequence declares the tables. Count excludes the manifest and trailer.
pub fn archive_manifest(format i64, schema i64, head i64, next i64, parts int, writes i64) bool
	ensures
		result == (format == 1 && schema == 4 && head >= 1 && head <= 65536
			&& next >= 2 && next <= 9007199254740991 && parts >= 2 && parts <= 65536
			&& writes == i64(parts) - 2)
		!result || (writes >= 0 && writes <= 65534 && head > 0 && next > 1)
{
	if format != 1 || schema != 4 || head < 1 || head > 65536 { return false }
	if next < 2 || next > 9007199254740991 || parts < 2 || parts > 65536 { return false }
	return writes == i64(parts) - 2
}

// An edit or retirement must fit the original sequence interval.
// Each document changes at most once per commit.
pub fn archive_history(created i64, retired i64, head i64, revision i64) bool
	ensures
		result == (head >= 1 && head <= 65536 && created >= 2 && created <= head
			&& (retired == 0 || (retired >= created && retired <= head))
			&& revision >= 1 && revision <= head - created + 1
			&& (retired == 0 || revision <= retired - created + 1))
{
	if head < 1 || head > 65536 || created < 2 || created > head { return false }
	if retired != 0 && (retired < created || retired > head) { return false }
	if revision < 1 || revision > head - created + 1 { return false }
	return retired == 0 || revision <= retired - created + 1
}

// Retiring a latest-only document drops its content. A replacement base
// can discard older revisions, but rewindable history retains every one.
pub fn archive_retention(latest bool, retired bool, revision i64, kept int, elapsed i64, matches bool) bool
	ensures
		result == (revision >= 1 && revision <= 65536 && kept >= 0 && kept <= revision
			&& ((latest && retired && kept == 0)
			|| ((!latest || !retired) && kept > 0 && matches
			&& ((kept == revision && elapsed == 0)
			|| (latest && kept < revision && elapsed >= revision - kept)))))
		!result || kept > 0 || (latest && retired)
{
	if revision < 1 || revision > 65536 || kept < 0 || kept > revision { return false }
	if latest && retired { return kept == 0 }
	if kept == 0 || !matches { return false }
	if kept == revision { return elapsed == 0 }
	return latest && elapsed >= revision - kept
}

// The outbox starts just after the archive's last sequence. A cursor
// before that boundary must not silently drop missing history.
pub fn archive_offset(floor i64, current i64, after i64) int
	ensures
		(result == -1) == (floor < 0 || current > 65536 || after < floor || after > current)
		result >= -1 && result <= 65536
		result < 0 || i64(result) + floor == after
{
	if floor < 0 || current > 65536 || after < floor || after > current { return -1 }
	return int(after - floor)
}
