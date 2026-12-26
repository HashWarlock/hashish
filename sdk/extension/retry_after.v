module extension

import time

// Convert an unsigned decimal without binary floating point or a narrowing
// cast. Round a positive fraction of a millisecond up. Continue scanning an
// oversized value so trailing non-digits cannot turn it into a valid wait.
fn retry_numeric(raw string, seconds bool) ?int {
	if raw == '' { return none }
	mut total := 0
	mut point := false
	mut digits := 0
	mut round_up := false
	mut scale := if seconds { 1000 } else { 1 }
	for c in raw {
		if c == `.` && !point {
			point = true
			continue
		}
		if !c.is_digit() { return none }
		digits++
		if total > 60000 { continue }
		digit := int(c - `0`)
		if !point {
			total = total * 10 + digit * scale
		} else {
			scale /= 10
			total += digit * scale
			if scale == 0 && digit != 0 { round_up = true }
		}
	}
	if digits == 0 { return none }
	return bounded_header_delay(total + int(round_up), 0)
}

// model_retry_after reads Retry-After-Ms first, then Retry-After in seconds
// or IMF-fixdate. Call only with validated, unique response headers and a
// host clock in Unix milliseconds. Never parse the model output as headers.
pub fn model_retry_after(milliseconds string, after string, now_ms i64) int {
	if ms := retry_numeric(milliseconds.trim(' \t'), false) { return ms }
	raw := after.trim(' \t')
	if ms := retry_numeric(raw, true) { return ms }
	if raw.len != 29 || !raw.ends_with(' GMT') { return 0 }
	date := time.parse_http_header_string(raw) or { return 0 }
	if date.http_header_string() != raw { return 0 }
	return bounded_header_delay(date.unix_milli(), now_ms)
}
