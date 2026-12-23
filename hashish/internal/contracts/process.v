module contracts

// A worker and its installation directory must be protected from changes by
// other users. The launcher controls the parent directories and Windows ACLs.
pub fn worker_entry_allowed(windows bool, owner bool, mode u32, link bool) bool
	ensures
		result == (!link && (windows || (owner && mode & 0o022 == 0)))
{
	return !link && (windows || (owner && mode & 0o022 == 0))
}

// Only a single-link regular executable may be installed. Do not allow
// either set-user-ID or set-group-ID bits to change the launch identity.
pub fn worker_image_allowed(size u64, regular bool, links u64, mode u32) bool
	ensures
		result == (regular && links == 1 && mode & 0o6000 == 0 && size > 0 && size <= 67108864)
{
	return regular && links == 1 && mode & 0o6000 == 0 && size > 0 && size <= 64 * 1024 * 1024
}

// Check both pipes while the worker runs and while draining buffered data
// after exit. Stderr has its own budget and is never part of the response.
fn worker_in_budget(elapsed_ns i64, stdout_bytes int, stderr_bytes int) bool
	ensures
		result == (elapsed_ns >= 0 && elapsed_ns <= 5000000000
			&& stdout_bytes >= 0 && stdout_bytes <= 65536
			&& stderr_bytes >= 0 && stderr_bytes <= 65536)
{
	return elapsed_ns >= 0 && elapsed_ns <= 5000000000
		&& stdout_bytes >= 0 && stdout_bytes <= 65536
		&& stderr_bytes >= 0 && stderr_bytes <= 65536
}

pub fn worker_frame_allowed(status int, size int) bool
	ensures
		result == (status == 0 && size >= 1 && size <= 65536)
{
	return status == 0 && size > 0 && size <= 64 * 1024
}

pub fn worker_runtime_budget(inference bool, elapsed_ns i64, stdout_bytes int, stderr_bytes int) bool
	ensures
		result == (elapsed_ns >= 0 && ((inference && elapsed_ns <= 60000000000)
			|| (!inference && elapsed_ns <= 5000000000))
			&& stdout_bytes >= 0 && stdout_bytes <= 65536
			&& stderr_bytes >= 0 && stderr_bytes <= 65536)
{
	if !inference { return worker_in_budget(elapsed_ns, stdout_bytes, stderr_bytes) }
	return elapsed_ns >= 0 && elapsed_ns <= 60000000000
		&& stdout_bytes >= 0 && stdout_bytes <= 65536
		&& stderr_bytes >= 0 && stderr_bytes <= 65536
}
