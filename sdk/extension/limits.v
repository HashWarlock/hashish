module extension

import encoding.utf8

// model_http_response handles a complete HTTP error, before any preview.
// Only a limit can override the status, never a suggestion to retry.
pub fn model_http_response(status int, body string) IError {
	return model_http_response_after(status, body, 0)
}

// model_http_response_after accepts the normalized delay from model_retry_after.
// A request beyond the provider cap is a terminal veto, never an early retry.
pub fn model_http_response_after(status int, body string, wait_ms int) IError {
	if !model_limit_candidate(status) {
		return model_http_error(status)
	}
	if body.len > max_bytes || !utf8.validate_str(body) {
		return error('Invalid model error body')
	}
	// A quota or billing veto takes precedence even if the same diagnostic
	// also mentions the context window. Never invite a summary for a quota.
	text := body.to_lower_ascii()
	if provider_limit(text) {
		return ModelFailure{status: status, provider_limit: retry_status(status)}
	}
	if provider_overflow(text) { return ModelFailure{status: status, context_overflow: true} }
	if !retry_status(status) { return model_http_error(status) }
	if !worker_hint_valid(status, false, false, false, wait_ms) {
		return ModelFailure{status: status, provider_limit: true}
	}
	return ModelFailure{status: status, retry_after_ms: wait_ms}
}

// Pi 2411087, packages/ai/src/utils/retry.ts. See docs/vroom/PI-LICENSE.
// The diagnostic is text. Never interpret the body as a worker frame.
// Every expression behind a short search must contain its search term.
// A missing term can then rule out a whole family of longer scans.
fn provider_limit(text string) bool {
	if text.contains('billing') || text.contains('out of budget') { return true }
	if text.contains('usage') && (text.contains('gousagelimiterror')
		|| text.contains('freeusagelimiterror') || text.contains('monthly usage limit reached')
		|| text.contains('subscription_sharing_usage_limit_exceeded')
		|| text.contains('subscription_sharing_workplace_individual_usage_limit_exceeded')) {
		return true
	}
	if text.contains('quota') && (text.contains('insufficient_quota') || text.contains('quota exceeded')) {
		return true
	}
	if text.contains('balance') && text.contains('available balance') { return true }
	if text.contains('google') && (text.contains('monthly google ai ultra allowance reached')
		|| text.contains('is not available on the google ai ultra plan')) { return true }
	if text.contains('"code"') && plan_code(text) { return true }
	if !text.contains('reached ') { return false }
	// Dot in Pi's allowance pattern cannot cross a line terminator.
	lines := text.replace_each(['\r', '\n', '\u2028', '\n', '\u2029', '\n'])
	for line in lines.split('\n') {
		for prefix in ['reached your monthly ', "reached today's "] {
			start := line.index(prefix) or { continue }
			tail := line[start + prefix.len..]
			if tail.contains('allowance') || tail.contains('limit') { return true }
		}
	}
	return false
}

// A provider can send the plan code as a number or a quoted value.
// Scan each occurrence once. 13080 and unrelated numeric fields do not match.
fn plan_code(text string) bool {
	mut offset := 0
	for {
		start := text.index_after('"code"', offset) or { return false }
		offset = start + 6
		offset = diagnostic_space_end(text, offset)
		if offset == text.len || text[offset] != `:` { continue }
		offset++
		offset = diagnostic_space_end(text, offset)
		if offset < text.len && text[offset] == `"` { offset++ }
		end := offset + 4
		if end <= text.len && text[offset..end] == '1308'
			&& (end == text.len || !text[end].is_digit()) {
			return true
		}
	}
	return false
}
