module main

// 0 rejects a malformed or late event, 1 continues the answer parser,
// 2 permits exactly one diagnostic, with no answer fields alongside it.
fn stream_event_kind(unique bool, fields int, marked bool, diagnostic bool, finished bool,
	metered bool, failed bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (unique && fields > 0 && !marked && !diagnostic && !metered && !failed)
		(result == 2) == (unique && fields == 1 && diagnostic && !finished && !metered && !failed)
		result != 0 || !unique || fields < 1 || metered || failed || marked || diagnostic
{
	if !unique || fields < 1 || metered || failed { return 0 }
	if !diagnostic { return if marked { 0 } else { 1 } }
	if fields != 1 || finished { return 0 }
	return 2
}

// 0 rejects incomplete evidence. 1 releases a redacted provider failure,
// 2 reports an interrupted answer and 3 publishes the completed answer.
// A known provider failure can never fall back to a transport retry.
fn stream_end_action(ready bool, status int, received int, expected int, pending bool,
	failed bool, done bool, partial bool, expired bool) int
	ensures
		result >= 0 && result <= 3
		result == 0 || (ready && status == 200 && received >= 1 && received <= 65536
			&& expected >= -1 && expected <= 65536 && !pending)
		(result == 1) == (ready && status == 200 && received >= 1 && received <= 65536
			&& !pending && failed && !expired && (expected == -1 || expected == received))
		(result == 2) == (ready && status == 200 && received >= 1 && received <= 65536
			&& expected >= -1 && expected <= 65536 && !pending && !failed && (done || partial)
			&& (!done || expired || (expected >= 0 && expected != received)))
		(result == 3) == (ready && status == 200 && received >= 1 && received <= 65536
			&& !pending && !failed && done && !expired && (expected == -1 || expected == received))
		!failed || (result != 2 && result != 3)
{
	if !ready || status != 200 || received < 1 || received > 65536 || expected < -1
		|| expected > 65536 || pending { return 0 }
	incomplete := expired || (expected >= 0 && expected != received)
	if failed {
		if incomplete { return 0 }
		return 1
	}
	if !done && !partial { return 0 }
	if !done || incomplete { return 2 }
	return 3
}
