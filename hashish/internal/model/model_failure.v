module model

// Only counters explicitly reported for a single model invocation.
pub struct AttemptUsage {
pub:
	model         string
	input_tokens  i64
	output_tokens i64
}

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
	usage            ?AttemptUsage
}

pub fn (_ ModelFailure) msg() string {
	return 'Model provider failed'
}
