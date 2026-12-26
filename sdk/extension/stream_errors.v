module extension

import encoding.utf8

// Port of the provider classifier in packages/ai/src/utils/retry.ts at
// Pi 2411087 (MIT, docs/vroom/PI-LICENSE). Only an adapter that validated
// a complete terminal error event should call this. Never scan model text,
// raw HTTP bodies, exceptions or user inputs for permission to retry.
pub fn model_stream_error(diagnostic string) IError {
	valid := diagnostic.len > 0 && diagnostic.len <= max_bytes && utf8.validate_str(diagnostic)
	if !valid { return error('Invalid model stream error') }
	text := diagnostic.to_lower_ascii()
	limited := provider_limit(text)
	overflow := provider_overflow(text)
	transient := !limited && !overflow && provider_transient(text)
	if stream_retry_allowed(diagnostic.len, valid, limited, overflow, transient) {
		return model_interrupted()
	}
	return error('Model stream failed')
}

// Literal expressions and the exact alternatives of the optional-word
// patterns. Use bounded searches rather than compiling provider input.
const transient_terms = [
	'overloaded', 'server_busy', 'servers are currently busy', 'currently experiencing high demand',
	'model is at capacity', 'admission ceiling', 'too many requests', 'rate increased too quickly',
	'exceeded request buffer limit while retrying upstream', 'unable to forward upstream',
	'upstream_stream_read_error', 'stream was interrupted', 'http2 stream failed', 'http/2 stream failed',
	'other side closed', 'fetch failed', 'getaddrinfo', 'connection reset by peer', 'enotfound',
	'eai_again', 'reset before headers', 'socket hang up', 'socket connection was closed',
	'time out', 'timed out', 'timeout', 'terminated', 'schema_enforcement_failed', 'ended without',
	'stream ended before message_stop', 'stream ended before a terminal response event',
	'http2 request did not get a response', 'provider finish_reason: error',
	'provider stopped with: error', 'provider stopped with: malformed_response',
	'returned an empty response', 'stopped before completing the response',
	'stream disconnected before completion', 'cut short after the reply had begun',
	'ended the response before it was complete', 'connection to the provider was reset',
	'reported a failure while generating the response', 'pending stream has been canceled',
	'retry delay', 'you can retry your request', 'try your request again', 'please retry your request',
	'repeat the request later', 'resourceexhausted', 'subscription_sharing_usage_unavailable',
	'subscription_sharing_user_unavailable',
]

const transient_phrases = [
	['rate', 'limit'],
	['service', 'unavailable'],
	['service', 'is', 'unavailable'],
	['service', 'temporarily', 'unavailable'],
	['service', 'is', 'temporarily', 'unavailable'],
	['provider', 'temporarily', 'unavailable'],
	['provider', 'is', 'temporarily', 'unavailable'],
	['server', 'error'],
	['internal', 'error'],
	['provider', 'returned', 'error'],
	['provider', 'returned', 'an', 'error'],
	['upstream', 'request', 'failed'],
	['upstream', 'sse', 'stream', 'failed'],
	['network', 'error'],
	['connection', 'error'],
	['connection', 'refused'],
	['connection', 'lost'],
	['connection', 'closed'],
	['upstream', 'connect'],
	['websocket', 'closed'],
	['websocket', 'error'],
	['websocket', 'connection', 'limit', 'reached'],
]

fn provider_transient(text string) bool {
	if text.starts_with('throttling error:') { return true }
	for term in transient_terms {
		if text.contains(term) { return true }
	}
	for code in ['429', '500', '502', '503', '504', '520', '524', '525'] {
		if stream_code(text, code, false) { return true }
	}
	for code in ['econnreset', 'econnaborted', 'econnrefused', 'etimedout', 'epipe'] {
		if stream_code(text, code, true) { return true }
	}
	for phrase in transient_phrases {
		if stream_phrase(text, phrase) { return true }
	}
	return stream_api_error(text) || stream_request_error(text)
}

fn stream_code(text string, code string, socket bool) bool {
	mut pos := 0
	for {
		start := text.index_after(code, pos) or { return false }
		end := start + code.len
		before := if start == 0 { -1 } else { int(text[start - 1]) }
		after := if end == text.len { -1 } else { int(text[end]) }
		if stream_code_edge(before, socket) && stream_code_edge(after, socket) { return true }
		pos = start + 1
	}
	return false
}

fn stream_phrase(text string, words []string) bool {
	mut pos := 0
	for {
		start := text.index_after(words[0], pos) or { return false }
		pos = start + 1
		mut at := start + words[0].len
		mut matched := true
		for word in words[1..] {
			if !diagnostic_at(text, at, word) && at < text.len {
				ch, size := utf8.decode_rune_at(text, at)
				if stream_separator(int(ch)) { at += size }
			}
			if !diagnostic_at(text, at, word) {
				matched = false
				break
			}
			at += word.len
		}
		if matched { return true }
	}
	return false
}

fn stream_api_error(text string) bool {
	mut pos := 0
	for {
		start := text.index_after('"type"', pos) or { return false }
		pos = diagnostic_space_end(text, start + 6)
		if pos >= text.len || text[pos] != `:` { continue }
		pos = diagnostic_space_end(text, pos + 1)
		if diagnostic_at(text, pos, '"api_error"') { return true }
	}
	return false
}

fn stream_request_error(text string) bool {
	mut pos := 0
	for {
		start := text.index_after('request to ', pos) or { return false }
		pos = start + 11
		mut at := pos
		for at < text.len && diagnostic_space_end(text, at) == at {
			_, size := utf8.decode_rune_at(text, at)
			at += size
		}
		if at > pos && diagnostic_at(text, at, ' failed, reason:') { return true }
	}
	return false
}
