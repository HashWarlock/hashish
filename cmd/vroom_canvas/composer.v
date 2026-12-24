module main

// Roam's transcript/composer.tsx leaves input-method events to the editor.
// WebKit can clear isComposing on the confirming key while reporting 229.
pub fn key_available(composing bool, key_code int, prevented bool) bool {
	return !composing && key_code != 229 && !prevented
}

// 0 leaves the key to the field, 1 consumes a held shortcut, 2 posts once.
// Only a deliberate Ctrl+Enter or Command+Enter posts a shared message.
// The separate model form never participates in this decision.
pub fn composer_key(enter bool, ctrl bool, meta bool, shift bool, alt bool, repeated bool,
	composing bool, key_code int, prevented bool) int {
	if !key_available(composing, key_code, prevented) || !enter || ctrl == meta || shift || alt {
		return 0
	}
	if repeated { return 1 }
	return 2
}

// The browser measures UTF-8 after trimming. Distinguish an empty optional
// field from a note containing only spaces, which must not clear context.
// 0 rejects input, 1 omits the field, 2 submits the trimmed text.
pub fn composer_input(optional bool, supplied bool, bytes int) int {
	if !supplied && optional && bytes == 0 { return 1 }
	if !supplied || bytes < 1 || bytes > 4096 { return 0 }
	return 2
}
