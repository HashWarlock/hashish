module extension

fn test_overflow_counts_and_whitespace_boundaries() {
	for gap in ['', '\t', '\r\n', '\u00a0\ufeff', '\u2028', '\u2029'] {
		assert provider_overflow('exceeds maximum context length' + gap + '(32,768)')
	}
	for gap in ['\r', '\n', '\u2028', '\u2029'] {
		assert !provider_overflow('input token count ' + gap + ' exceeds the maximum')
	}
	assert !provider_overflow('exceeds maximum context length\u0085(32,768)')
	assert provider_overflow('input token count exceeds the maximum')
	assert provider_overflow('exceeds the limit of 1')
	assert !provider_overflow('exceeds the limit of ')
	assert provider_overflow('prompt has 1 token, but the configured context size is 2 tokens')
	assert !provider_overflow('input (42 tokens) is longer than the models context length (4 tokens')
	assert provider_overflow('xrequest_too_large request_too_large2 🧭request_too_large')
}

fn test_repeated_partial_overflow_patterns_and_large_counts() {
	prefix := 'exceeds maximum context length ('
	digits := '9'.repeat(max_bytes - prefix.len - 1)
	assert provider_overflow(prefix + digits + ')')
	assert !provider_overflow(prefix + digits + 'x')
	partial := 'exceeds maximum context length () input token count request_too_large_ '
	text := partial.repeat(800)
	assert !provider_overflow(text)
	assert provider_overflow(text + 'request_too_large')
	assert !provider_overflow(text + 'too many requests request_too_large')
}

fn test_keywords_never_decide_limits_on_their_own_or_hide_a_late_match() {
	words := 'usage quota balance google prompt context input token messages exceeds '
	padding := words.repeat(max_bytes / words.len)
	assert !provider_limit(padding) && !provider_overflow(padding)
	// Force every family to run before matching the end of a full-size body.
	for phrase in ['monthly usage limit reached', 'insufficient_quota', 'available balance',
		'is not available on the google ai ultra plan', 'reached your monthly allowance'] {
		text := padding[..max_bytes - phrase.len - words.len] + words + phrase
		assert text.len == max_bytes
		assert provider_limit(text), phrase
	}
	for phrase in ['prompt is too long', 'model_context_window_exceeded', 'input is too long for requested model',
		'too many tokens', 'reduce the length of the messages', 'decoded body exceeds 42 bytes'] {
		text := padding[..max_bytes - phrase.len - words.len] + words + phrase
		assert text.len == max_bytes
		assert provider_overflow(text), phrase
		assert !provider_overflow('rate limit ' + text[11..]), phrase
	}
}
