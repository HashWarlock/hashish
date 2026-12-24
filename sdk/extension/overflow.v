module extension

// Pi 2411087, packages/ai/src/utils/overflow.ts. See docs/vroom/PI-LICENSE.
// The caller supplies the lowercase body of an otherwise retryable HTTP
// error. The status prefix in Pi excludes the anchored 400/413 and Bedrock
// cases here. Successful responses and usage estimates never enter this path.
import encoding.utf8

// Exclude throttling first. Group the longer checks by required text.
// A keyword alone never establishes an overflow.
fn provider_overflow(text string) bool {
	if text.contains('rate limit') || text.contains('too many requests') { return false }
	return (text.contains('prompt') && prompt_limit(text))
		|| (text.contains('context') && context_limit(text))
		|| (text.contains('input') && input_limit(text))
		|| (text.contains('token') && (text.contains('exceeded model token limit')
		|| text.contains('too many tokens') || text.contains('token limit exceeded')))
		|| request_too_large(text)
		|| (text.contains('messages') && text.contains('reduce the length of the messages'))
		|| (text.contains('exceeds') && (overflow_counts(text, false, 'decoded body exceeds ', ' bytes')
		|| overflow_counts(text, false, 'exceeds the limit of ', '')))
}

fn prompt_limit(text string) bool {
	return text.contains('prompt too long') || text.contains('prompt is too long')
		|| text.contains('prompt exceeds max length')
		|| overflow_counts(text, false, 'maximum prompt length is ', '')
		|| overflow_counts(text, true, 'prompt has ', ' token, but the configured context size is ', ' token')
		|| overflow_counts(text, true, 'prompt has ', ' tokens, but the configured context size is ', ' token')
}

fn context_limit(text string) bool {
	return text.contains('exceeds the context window') || text.contains('context window exceeded')
		|| text.contains('exceeds the available context size') || text.contains('greater than the context length')
		|| text.contains('context window exceeds limit') || text.contains('model_context_window_exceeded')
		|| text.contains('context_length_exceeded') || text.contains('context_length exceeded')
		|| text.contains('context length_exceeded') || text.contains('context length exceeded')
		|| exceeds_max_context(text)
		|| overflow_counts(text, false, 'maximum context length is ', ' tokens')
		|| overflow_counts(text, false, 'too large for model with ', ' maximum context length')
		|| overflow_counts(text, false, 'input (', " tokens) is longer than the model's context length (", ' tokens)')
		|| overflow_counts(text, false, 'input (', ' tokens) is longer than the models context length (', ' tokens)')
}

fn input_limit(text string) bool {
	if text.contains('input token count') {
		// The gap in the Gemini diagnostic cannot cross a line terminator.
		lines := text.replace_each(['\r', '\n', '\u2028', '\n', '\u2029', '\n'])
		for line in lines.split('\n') {
			pos := line.index('input token count') or { continue }
			if _ := line.index_after('exceeds the maximum', pos) { return true }
		}
	}
	return text.contains('input is too long for requested model')
		|| text.contains('range of input length should be')
		|| overflow_counts(text, true, 'exceeds maximum allowed input length of ', ' token')
		|| overflow_counts(text, true, 'exceeds the maximum allowed input length of ', ' token')
}

fn request_too_large(text string) bool {
	code := 'request_too_large'
	mut pos := 0
	for {
		start := text.index_after(code, pos) or { return false }
		pos = start + code.len
		if start > 0 && (text[start - 1].is_alnum() || text[start - 1] == `_`) { continue }
		if pos == text.len || (!text[pos].is_alnum() && text[pos] != `_`) { return true }
	}
	return false
}

// Consume digit runs without converting untrusted lengths to integers.
// Some providers format counts with commas. Each suffix is preceded by
// exactly one count, including the two-count Together and DS4 diagnostics.
fn overflow_counts(text string, commas bool, prefix string, suffixes ...string) bool {
	mut pos := 0
	for {
		start := text.index_after(prefix, pos) or { return false }
		pos = start + prefix.len
		if counts_at(text, pos, commas, suffixes) { return true }
	}
	return false
}

fn counts_at(text string, start int, commas bool, suffixes []string) bool {
	mut pos := start
	for suffix in suffixes {
		before := pos
		for pos < text.len && (text[pos].is_digit() || (commas && text[pos] == `,`)) { pos++ }
		if pos == before || !diagnostic_at(text, pos, suffix) { return false }
		pos += suffix.len
	}
	return true
}

fn diagnostic_at(text string, pos int, phrase string) bool {
	return pos + phrase.len <= text.len && text[pos..pos + phrase.len] == phrase
}

// ECMAScript whitespace includes the byte order mark and excludes NEL.
fn diagnostic_space_end(text string, start int) int {
	mut pos := start
	for pos < text.len {
		ch, n := utf8.decode_rune_at(text, pos)
		if ch == 0x85 || (ch != 0xfeff && !utf8.is_space(ch)) { break }
		pos += n
	}
	return pos
}

fn exceeds_max_context(text string) bool {
	prefix := 'exceeds '
	phrase := 'maximum context length'
	mut pos := 0
	for {
		start := text.index_after(prefix, pos) or { return false }
		pos = start + prefix.len
		if diagnostic_at(text, pos, 'the ') { pos += 4 }
		if diagnostic_at(text, pos, "model's ") {
			pos += 8
		} else if diagnostic_at(text, pos, 'models ') {
			pos += 7
		}
		if !diagnostic_at(text, pos, phrase) { continue }
		pos += phrase.len
		if diagnostic_at(text, pos, ' of ') && counts_at(text, pos + 4, true, [' token']) {
			return true
		}
		pos = diagnostic_space_end(text, pos)
		if diagnostic_at(text, pos, '(') && counts_at(text, pos + 1, true, [')']) { return true }
	}
	return false
}
