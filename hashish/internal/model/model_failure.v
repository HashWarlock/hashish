module model

// A transient, in-process signal between the verified worker boundary and
// Durable. The provider body and error message have no place in this type.
// The host also sets provider_limit on a verified context overflow, so it
// cannot trigger a normal HTTP retry, even with a transient status.
pub struct ModelFailure {
	Error
pub:
	http_status      int
	interrupted      bool
	provider_limit   bool
	context_overflow bool
	retry_after_ms   int
}

pub fn (_ ModelFailure) msg() string {
	return 'Model provider failed'
}
