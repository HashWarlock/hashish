module contracts

// Holds start at zero with no followed members. A replacement is the
// whole set, including an empty set that drops every observer.
pub fn fixture_follow(auth bool, attached bool, declared bool, count int, previous i64, next i64) bool
	ensures
		result == (auth && attached && declared && count >= 0 && count <= 256
			&& previous >= 0 && previous < 9007199254740991 && next == previous + 1)
		!result || (next > previous && next <= 9007199254740991)
{
	if previous < 0 || previous >= 9007199254740991 { return false }
	return auth && attached && declared && count >= 0 && count <= 256 && next == previous + 1
}

// -1 rejects an invalid acknowledgement. Event credits count messages,
// never the number of entries, and cannot be spent on state or bindings.
pub fn fixture_stream_ack(events bool, pending int, count i64) int
	ensures
		(result == -1) == (pending < 1 || count < 1 || count > pending
			|| (events && pending > 32) || (!events && count != 1))
		result == -1 || (result >= 0 && result < pending && result == pending - count)
		!events || result < 32
{
	if pending < 1 || count < 1 || count > pending || (events && pending > 32)
		|| (!events && count != 1) { return -1 }
	return pending - int(count)
}

// First bindings are answers. Subsequent state and event pushes have
// independent windows. Check membership again just before publication.
pub fn fixture_stream_push(auth bool, attached bool, live bool, events bool, pending int) bool
	ensures
		result == (auth && attached && live && pending >= 0
			&& ((events && pending < 32) || (!events && pending < 2)))
		!result || (pending <= 31 && auth && live && attached)
{
	if !auth || !attached || !live || pending < 0 { return false }
	if events { return pending < 32 }
	return pending < 2
}

// A retained member keeps its original start. A new member ignores
// deltas in flight until its own fresh marker arrives.
pub fn fixture_stream_take(attached bool, waiting bool, start i64, marker i64) bool
	ensures
		result == (attached && start > 0 && start <= 9007199254740991
			&& ((waiting && marker == start) || (!waiting && marker == 0)))
		!result || (attached && ((marker > 0) == waiting))
{
	if !attached || start < 1 || start > 9007199254740991 { return false }
	if waiting { return marker == start }
	return marker == 0
}
