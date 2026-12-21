module contracts

// Curl appends a newline and three ASCII digits to the untrusted body.
// A malformed suffix is never a successful HTTP status.
pub fn http_status(status string) int
	ensures
		result == 0 || (result >= 100 && result <= 599)
		(result != 0) == (status.len == 3 && status[0] >= 49 && status[0] <= 53
			&& status[1] >= 48 && status[1] <= 57 && status[2] >= 48 && status[2] <= 57)
		result == 0 || (status.len == 3 && result == (int(status[0]) - 48) * 100 +
			(int(status[1]) - 48) * 10 + int(status[2]) - 48)
{
	if status.len != 3 {
		return 0
	}
	hundreds := int(status[0]) - 48
	tens := int(status[1]) - 48
	units := int(status[2]) - 48
	if hundreds < 1 || hundreds > 5 || tens < 0 || tens > 9 || units < 0 || units > 9 {
		return 0
	}
	return hundreds * 100 + tens * 10 + units
}

pub fn http_success(code int) bool
	ensures
		result == (code >= 200 && code < 300)
{
	return code >= 200 && code <= 299
}

// Apply the same limits while draining stdout and after reading the last block.
pub fn transfer_within_limits(elapsed_ns i64, size int, timeout_ns i64, max_bytes int) bool
	ensures
		result == (elapsed_ns >= 0 && elapsed_ns <= timeout_ns && size >= 0 && size <= max_bytes)
{
	return elapsed_ns >= 0 && size >= 0 && elapsed_ns <= timeout_ns && size <= max_bytes
}

// Filter bytes before slicing off the scheme or invoking the URL parser.
pub fn oauth_url_safe(https bool, size int, printable bool, fragment_or_backslash bool) bool
	ensures
		result == (https && size > 8 && size <= 2048 && printable && !fragment_or_backslash)
{
	return https && printable && !fragment_or_backslash && size > 8 && size <= 2048
}

// The literal authority and the URL parser must agree. Discovered endpoints,
// unlike trusted launcher configuration, additionally require an exact match
// against the launcher's approved origins.
pub fn oauth_authority(size int, valid_chars bool, same_host bool, restricted bool, listed bool) (valid bool, approved bool)
	ensures
		valid == (size > 0 && valid_chars && same_host)
		approved == (valid && (!restricted || listed))
{
	if size <= 0 || !valid_chars || !same_host {
		return false, false
	}
	return true, !restricted || listed
}

// The JSON body may carry a grant or an RFC 8628 polling error. Authentication
// failures invalidate the session without inspecting the provider's message.
pub fn oauth_http_response(exit_code int, framed bool, status int) (decode bool, rejected bool)
	ensures
		decode == (exit_code == 0 && framed && (status == 200 || status == 400))
		rejected == (exit_code == 0 && framed && (status == 401 || status == 403))
		!decode || !rejected
{
	if exit_code != 0 || !framed {
		return false, false
	}
	return status == 200 || status == 400, status == 401 || status == 403
}

// Elapsed seconds are rounded down. The delay and TTL are whole seconds,
// so a poll at the exact deadline is forbidden. Zero delay rechecks after sleep.
pub fn oauth_poll_in_time(elapsed i64, delay int, ttl int) bool
	ensures
		result == (elapsed >= 0 && ttl > 0 && ttl <= 1800 && delay >= 0 && delay < ttl
			&& elapsed < ttl - delay)
{
	if elapsed < 0 || ttl <= 0 || ttl > 1800 || delay < 0 || delay >= ttl {
		return false
	}
	return elapsed < ttl - delay
}

pub const oauth_failed = 0
pub const oauth_retry = 1
pub const oauth_denied = 2
pub const oauth_expired = 3
pub const oauth_granted = 4

// Only a pending grant or a slowdown request can trigger another poll.
// Preserve the current delay on pending and add exactly five seconds on
// slowdown. The caller rechecks the deadline before waiting again.
pub fn oauth_token_step(status int, has_error bool, reason string, kind string, interval int) (action int, delay int)
	ensures
		action >= 0 && action <= 4
		(action == 4) == (status == 200 && !has_error && kind == 'bearer')
		(action == 1) == (status == 400 && has_error && interval >= 1 && interval < 1800
			&& (reason == 'authorization_pending' || reason == 'slow_down'))
		(action == 2) == (status == 400 && has_error && reason == 'access_denied')
		(action == 3) == (status == 400 && has_error && reason == 'expired_token')
		(action == 1) == (delay > 0)
		action != 1 || reason != 'authorization_pending' || delay == interval
		action != 1 || reason != 'slow_down' || delay == interval + 5
{
	if status == 200 && !has_error && kind == 'bearer' {
		return oauth_granted, 0
	}
	if status != 400 || !has_error {
		return oauth_failed, 0
	}
	if reason == 'access_denied' {
		return oauth_denied, 0
	}
	if reason == 'expired_token' {
		return oauth_expired, 0
	}
	if interval > 0 && interval < 1800 {
		if reason == 'authorization_pending' {
			return oauth_retry, interval
		}
		if reason == 'slow_down' {
			return oauth_retry, interval + 5
		}
	}
	return oauth_failed, 0
}

// Bind the live UserInfo response to the configured issuer if it supplies
// one. Only a nonempty printable subject may enter the session or audit trail.
pub fn oauth_profile(status int, size int, printable bool, has_issuer bool, same_issuer bool) bool
	ensures
		result == (status == 200 && size >= 1 && size <= 255 && printable
			&& (!has_issuer || same_issuer))
{
	if status != 200 || (has_issuer && !same_issuer) {
		return false
	}
	return size > 0 && size <= 255 && printable
}
