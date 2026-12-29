module contracts

fn facet_import_cycle(count int, safe bool, exact bool) int
	requires
		count >= 0 && count <= 64
	ensures
		result >= -1 && result <= 64
		!safe || !exact || count == 64 || result == count + 1
		(safe && exact && count < 64) || result == -1
{
	first := fixture_import_edge(true, exact, safe, false, count)
	if first != 1 { return -1 }
	again := fixture_import_edge(true, exact, safe, true, count + first)
	return count + first + again
}

fn facet_import_start(known bool, missing bool, current bool, cached bool, pending bool) int
	ensures
		(result > 0) == (known && !missing && current)
		!missing || result == 0
		current || result == 0
{
	ready := fixture_import_ready(known, missing)
	return fixture_facet_start(true, ready, current, cached, pending)
}

fn facet_import_publish(known bool, missing bool, changed bool, valid bool) bool
	ensures
		!result || (known && !missing && !changed && valid)
		!changed || !result
{
	ready := fixture_import_ready(known, missing)
	return fixture_facet_release(true, ready, !changed, valid, true, true)
}
fn facet_import_contract(sdk bool, builtin bool, owner bool, named bool, valid bool,
	collision bool, count int) bool
	ensures
		!result || (!sdk && builtin && owner && named)
		!result || (valid && !collision && count >= 0 && count < 64)
{
	reserved := fixture_import_reserved(sdk, true, builtin, owner, named)
	return fixture_import_root(valid, reserved, collision, count)
}

fn facet_import_dirty_launch(exists bool, same bool, missing bool, cached bool) int
	ensures
		result == 0 || (exists && same && !missing)
		!missing || result == 0
		!exists || !same || missing || result > 0
{
	dirty := fixture_facet_dirty(true, exists, same, missing)
	return fixture_facet_start(true, true, !dirty, cached, false)
}
