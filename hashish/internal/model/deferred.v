module model

// A scheduling hint from an approved model, consumed only by the host.
// A private job is never included in diagnostics or passed to room storage.
pub struct ModelDeferred {
	Error
pub:
	poll_after_ms int
	private_job string
}

pub fn (_ ModelDeferred) msg() string {
	return 'Model response deferred'
}
