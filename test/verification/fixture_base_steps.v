module contracts

// An approved worker update may survive only a successful scan or an
// immutable build. Losing the host during a read invalidates the update.
pub fn fixture_base_publish_step(next int, installed bool, has_reader bool, busy bool,
	still_current bool, valid bool, recorded bool, same bool) bool
	ensures
		result
{
	scan := fixture_base_scan(true, true, busy, installed, has_reader)
	if scan == 0 { return busy }
	if scan == 1 {
		return (installed || !has_reader)
			&& (fixture_base_publish(next, still_current, 0) == (next > 0 && still_current))
	}
	observation := fixture_base_observe(still_current, valid, recorded, same)
	if observation == 0 { return !still_current || !valid }
	changes := if observation == 3 { 1 } else { 0 }
	publish := fixture_base_publish(next, still_current, changes)
	return !busy && !installed && has_reader && valid && still_current
		&& (publish == (next > 0 && (!recorded || same)))
}

// Successive rejected edits cannot replace a good record. Restoring the
// exact inputs permits a new comparison without discarding that record.
pub fn fixture_base_recovery_step(next int, changed int) bool
	ensures
		result
{
	failed := fixture_base_observe(true, false, true, false)
	refused := fixture_base_observe(true, true, true, false)
	restored := fixture_base_observe(true, true, true, true)
	fresh := fixture_base_observe(true, true, false, false)
	return failed == 0 && refused == 3 && restored == 2 && fresh == 1
		&& (changed == 0 || !fixture_base_publish(next, true, changed))
		&& (!fixture_base_publish(next, false, 0))
}
