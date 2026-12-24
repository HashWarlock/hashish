module model

// A scheduling hint from an approved model, consumed only by the host.
// No provider handle, request identifier or free-form diagnostic crosses.
pub struct ModelDeferred {
	Error
pub:
	poll_after_ms int
}

pub fn (_ ModelDeferred) msg() string {
	return 'Model response deferred'
}
