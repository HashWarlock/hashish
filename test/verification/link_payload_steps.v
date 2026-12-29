module contracts

fn payload_reserved_no_injection(marked bool, keys int, index i64, total int) bool
	ensures
		!result
{
	allowed := payload_origin(marked, true, false)
	resolve := payload_leaf(marked, true, keys, true, index, total)
	return allowed && resolve == 1
}

fn payload_append_index(prior int) int
	requires
		prior >= 0
		prior < 65536
	ensures
		result == 1
{
	return payload_leaf(true, true, 1, true, prior, prior + 1)
}

fn payload_no_sum_wrap(used int, size int, limit int) int
	ensures
		result >= 0 && result <= 4194304
{
	if !payload_fits(used, size, limit) { return 0 }
	return used + size
}

fn payload_no_downgrade(marked bool, outputs bool) int
	ensures
		result == 0
{
	return fixture_payload_mode(true, true, marked, !marked, outputs)
}

fn payload_no_fallback(granted bool) int
	ensures
		result == 0
{
	return fixture_payload_mode(granted, false, true, false, false)
}

fn payload_revoked_before_release(marked bool, extended bool, wire int, raw int) bool
	ensures
		!result
{
	return fixture_payload_fits(extended, marked, wire, raw)
		&& fixture_payload_release(true, true, false, extended, wire)
}

fn payload_frame_size(extended bool, marked bool, wire int, raw int) int
	ensures
		result >= 0 && result <= 1064970
{
	if !fixture_payload_fits(extended, marked, wire, raw) { return 0 }
	return wire + fixture_header(true, wire)
}

fn payload_one_chunk(metadata int) bool
	requires
		metadata >= 1
		metadata <= 16384
	ensures
		result
{
	total := 1048576 + metadata
	return fixture_payload_fits(true, true, total, 1048576)
		&& !fixture_payload_fits(false, true, total, 1048576)
		&& fixture_header(true, total) == 10
}
