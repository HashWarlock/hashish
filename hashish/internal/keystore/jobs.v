module keystore

// The engine supplies a digest of the full job scope and a fresh slot.
// Secrets and human-readable product or user names never label accounts.
fn job_account(scope string) !string {
	if scope.len != 64 || !scope.bytes().all(it.is_digit() || (it >= `a` && it <= `f`)) {
		return error('Invalid deferred job scope')
	}
	return 'deferred-v1-' + scope
}

pub fn store_job(scope string, value string) ! {
	name := job_account(scope)!
	if value.len !in 1 .. 3501 || value.contains_any('\r\n\x00') {
		return error('Invalid deferred job')
	}
	platform_put(name, scope + '\n' + value) or { return error(unavailable) }
}

pub fn load_job(scope string) !string {
	name := job_account(scope)!
	value := platform_get(name) or { return error(unavailable) }
	if !value.starts_with(scope + '\n') || value.len !in 66 .. 3566 {
		return error('Private job unavailable')
	}
	return value[65..]
}

pub fn erase_job(scope string) ! {
	name := job_account(scope)!
	platform_delete(name) or { return error(unavailable) }
}
