module contracts

fn facet_build_stage(elapsed i64, count int, permit bool, exit_code int, size int,
	unchanged bool, clean bool) bool
	ensures
		!result || (permit && unchanged && clean && exit_code == 0)
		!result || (size > 0 && size <= 16777216 && elapsed >= 0 && elapsed < 120000)
		!result || (count >= 0 && count <= 262144)
{
	accepted := fixture_compile_poll(elapsed, count, permit)
	return fixture_compile_result(exit_code, size, accepted, unchanged, clean)
}

fn facet_lost_approval(start i64, end i64, original i64, active i64, bytes int) bool
	ensures
		!result || (end < original && end < active && start <= end && start > 0)
		!result || bytes > 0
{
	live := plugin_publish(start, end, original, active, false)
	return fixture_compile_result(0, bytes, live, true, true)
}

fn facet_failed_build_retry(code int, bytes int, same bool, clean bool) int
	ensures
		result == 1 || result == 3
		(code == 0 && bytes > 0 && bytes <= 16777216 && same && clean) || result == 3
		result == 3 || (same && clean && code == 0)
{
	valid := fixture_compile_result(code, bytes, true, same, clean)
	published := fixture_facet_release(true, true, same, valid, true, true)
	return fixture_facet_start(true, true, true, published, false)
}
