module contracts

// Check agreement across the SDK and host even if a worker is replaced.
// A valid pair never suffices without the exact schema and the model pin.
pub fn failure_boundary(input i64, output i64, fields int, exact bool, valid bool, selected bool,
	same bool, prefix bool, same_prefix bool, tool bool, same_tool bool) bool
	ensures
		result == (fields == 3 && exact && valid && input >= 0 && input <= 10000000
			&& output >= 0 && output <= 10000000 && (!selected || same)
			&& (!prefix || same_prefix) && (!tool || same_tool))
{
	return worker_usage_valid(input, output) && failure_counts(fields, valid, exact, input, output)
		&& attempt_matches(selected, same, prefix, same_prefix, tool, same_tool)
}

// A worker can lose time while waiting on the writer. The old attempt
// must still be running, owned and live when the write becomes visible.
pub fn failure_at_commit(owner bool, running bool, matches bool, until i64, read i64, write i64,
	reported bool) bool
	ensures
		result == (owner && running && matches && reported && until >= 1
			&& until <= 9007199254740991 && read >= 0 && read < until && write >= 0 && write < until)
{
	return durable_settle(owner, running, matches, lease_window(until, read) == 1)
		&& lease_window(until, write) == 1 && attempt_meter(false, true, reported) == 2
}

// Model either token counter. A retry has a new lease. After the failure
// the old worker can race the next run or its completed state. Neither
// ordering contributes a second delta, including a zero-token receipt.
pub fn metered_retry(baseline i64, failed i64, reply i64, reported bool, old_lease int,
	new_lease int, retry_running bool) (total i64, repeated bool)
	requires
		baseline >= 0 && baseline <= 9223372036834775807
		failed >= 0 && failed <= 10000000
		reply >= 0 && reply <= 10000000
		old_lease != new_lease
	ensures
		!repeated
		!reported || total == baseline + failed + reply
		reported || total == baseline + reply
{
	replay := durable_settle(true, retry_running, old_lease == new_lease, true)
	if replay || attempt_meter(true, false, false) != 1 { return -1, true }
	if attempt_meter(false, true, reported) == 2 {
		return durable_counter(durable_counter(baseline, failed), reply), false
	}
	return durable_counter(baseline, reply), false
}
