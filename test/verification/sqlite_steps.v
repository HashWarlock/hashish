module contracts

// Three contiguous steps cover every known version. On any failed step,
// rolling back the single SQLite transaction must restore the old version.
fn pi_upgrade_path(version int, writer bool, failed_at int) (visible int, ready bool)
	requires
		version >= 0 && version <= 3 && failed_at >= 0 && failed_at <= 3
	ensures
		visible == version || visible == 3
		ready == (version == 3 || (writer && failed_at <= version))
		ready == (visible == 3)
{
	a := pi_schema_step(version, true, writer)
	if a <= 0 { return version, a == 0 }
	if a == failed_at { return version, false }
	b := pi_schema_step(a, true, writer)
	if b == 0 { return a, true }
	if b == failed_at { return version, false }
	c := pi_schema_step(b, true, writer)
	if c == 0 { return b, true }
	if c == failed_at { return version, false }
	return c, true
}

// A failed database transaction emits no receipt. Only an accepted,
// committed batch can move the observable cursor. Retrying a stale
// request after a successful write cannot advance it twice.
fn pi_write_retry(head i64, count int, index int, committed bool) (receipt i64, retry i64)
	requires
		head >= 0 && count >= 1 && count <= 64 && head <= 9007199254740990 - i64(count)
	ensures
		(receipt > 0) == (committed && index >= 0 && index < count)
		receipt == 0 || receipt == head + i64(index) + 1
		(committed && retry == 0) || (!committed && retry == head + i64(count) + 1)
{
	next := pi_next_sequence(true, head, head, count)
	received := pi_receipt(committed && next > 0, head, count, index)
	observed := if committed { next - 1 } else { head }
	return received, pi_next_sequence(true, observed, head, count)
}
