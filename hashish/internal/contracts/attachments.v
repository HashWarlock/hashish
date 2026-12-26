module contracts

// A file reference is an ordered member of one reviewed room snapshot.
// The resolver supplies the duplicate check and verified digest match.
pub fn attachment_slot(index int, revision int, expected int, duplicate bool, matches bool) bool
	ensures
		result == (index >= 0 && index < 4 && revision > 0 && revision == expected
			&& !duplicate && matches)
{
	if index < 0 || index >= 4 || revision <= 0 || revision != expected { return false }
	return !duplicate && matches
}

// File context requires both read and context access. Sending this
// evidence to a model also requires a current generation grant.
pub fn attachment_access(read bool, context bool, generate bool, sending bool) bool
	ensures
		result == (read && context && (!sending || generate))
{
	if !read || !context { return false }
	return !sending || generate
}

// Conversation history can advance after a queued predecessor answers or
// after an overflow summary is placed. Neither change retargets a file.
// Zero rejects invalid or ambiguous provenance before reading any path.
pub fn attachment_origin(input int, queued bool, admission int, resumed bool, original int) int
	ensures
		result >= 0 && (result == 0 || result <= input)
		!queued || !resumed || result == 0
		result == 0 || !resumed || (result == original && result < input)
		result == 0 || !queued || (admission > 1 && result == admission - 1)
		(result > 0) == (input > 0 && ((!queued && admission == 0
			&& ((!resumed && original == 0) || (resumed && original > 0 && original < input)))
			|| (queued && admission > 1 && admission - 1 <= input && !resumed && original == 0)))
		result == 0 || queued || resumed || result == input
{
	if input <= 0 || (queued && resumed) { return 0 }
	if queued {
		if original != 0 || admission <= 1 || admission - 1 > input { return 0 }
		return admission - 1
	}
	if admission != 0 { return 0 }
	if resumed {
		if original <= 0 || original >= input { return 0 }
		return original
	}
	if original != 0 { return 0 }
	return input
}

// The task stored immediately before resumption is the reference point.
// A continuation may neither add nor drop the approved batch.
pub fn attachment_resume(submitted int, original int, had_files bool, has_files bool, same bool) bool
	ensures
		result == (submitted > 0 && submitted == original && had_files == has_files && (!had_files || same))
		!result || !has_files || (had_files && same)
{
	if submitted < 1 || submitted != original || had_files != has_files { return false }
	return !has_files || same
}
