module auth

// Adapted from Pi Auth's pi-ai-texts.ts and messages.ts. The pinned
// dictionary contains fixed phrases only. Provider responses are never
// rendered verbatim. See docs/vroom/PI-LICENSE.
import encoding.utf8
import hashish.internal.contracts
import json2

struct ProviderWords {
	revision string
	literals map[string]string
	labels   map[string]string
	retries  map[string]string
	details  []string
}

fn load_provider_words() ProviderWords {
	return json2.decode[ProviderWords]($embed_file('@VMODROOT/hashish/internal/auth/provider-words.json').to_string(),
		strict: true
	) or { ProviderWords{} }
}

const provider_words = load_provider_words()
const code_note = 'Complete login in your browser, then copy the code Anthropic shows and paste it here.'

struct ProviderPhrase {
	key  string
	kept string
}

fn word_key(kind string, phrase string) string {
	if kind == 'note' {
		for prefix in ['Listening for OAuth callback on http://',
			'Listening for OpenRouter OAuth callback on http://'] {
			if phrase.starts_with(prefix) && phrase.len > prefix.len && !phrase[prefix.len..].contains_any(' \t\r\n') {
				return 'waitingForYou'
			}
		}
	}
	return provider_words.literals[kind + '|' + phrase]
}

fn provider_code(notes []string) bool {
	return code_note in notes
}

fn (step ProviderStep) for_page(name string) ProviderStep {
	code := provider_code([step.notice]) || word_key('question', step.label) == 'pasteProviderCode'
	return ProviderStep{
		...step
		code_only:    code
		label:        provider_notice('question', step.label, name)
		notice:       provider_notice('note', step.notice, name)
		placeholder:  question_placeholder(step.label, step.placeholder)
		return_to:    if code { '' } else { step.return_to }
		choices:      step.choices.map(ProviderOption{it.id, provider_notice('option', it.label, name)})
		alternatives: step.alternatives.map(ProviderOption{it.id, provider_notice('option', it.label, name)})
	}
}

fn question_placeholder(phrase string, text string) string {
	return if word_key('question', phrase) in ['', 'enterpriseAddress'] { text } else { '' }
}

fn provider_label(key string, name string) string {
	label := provider_words.labels[key] or { return 'Signing in failed.' }
	return label.replace('{provider}', name)
}

fn provider_notice(kind string, phrase string, name string) string {
	key := word_key(kind, phrase)
	if key == 'hidden' { return '' }
	if key == '' { return phrase }
	return provider_label(key, name)
}

fn provider_status(text string) string {
	if text.len < 3 { return '' }
	for i in 0 .. text.len - 2 {
		if text[i] < 49 || text[i] > 53 || !text[i + 1].is_digit() || !text[i + 2].is_digit() {
			continue
		}
		if i + 3 < text.len && (text[i + 3].is_alnum() || text[i + 3] == 95) { continue }
		if i == 0 || text[i - 1] == 40 || (i >= 6 && text[i - 6..i] == '(HTTP ')
			|| (i >= 7 && text[i - 7..i] in ['status ', 'status='] && (i == 7 || (!text[i - 8].is_alnum() && text[i - 8] != 95))) {
			return 'HTTP ' + text[i..i + 3]
		}
	}
	return ''
}

fn status_digits(value string) bool {
	return value.len == 3 && value.bytes().all(it.is_digit())
}

fn starts_phrase(text string, pattern string) bool {
	return text == pattern || text.starts_with(pattern + ': ')
}

// Match fixed operation names, then exactly the status. Do not copy
// a reason phrase, JSON object or the rest of a provider response.
fn service_status(text string) ?ProviderPhrase {
	if text.len >= 3 && status_digits(text[..3]) {
		rest := text[3..]
		reason := rest.all_before(': ')
		if rest == '' || (rest.contains(': ') && (reason == '' || (reason.starts_with(' ') && reason.bytes().all(it.is_letter() || it in [
			u8(32),
			39,
			45,
		])))) {
			return ProviderPhrase{'notCompleted', text[..3]}
		}
	}
	for prefix in ['OpenAI Codex token exchange failed (', 'OpenAI OAuth token request failed (',
		'OpenRouter OAuth key exchange failed (HTTP ', 'Kimi Code device token request failed (status ',
		'xAI OAuth device authorization failed (HTTP ', 'xAI OAuth device token polling failed (HTTP ',
		'xAI OAuth returned invalid JSON (HTTP ', 'Meta session expired (status '] {
		if !text.starts_with(prefix) { continue }
		if text.len < prefix.len + 4 || text[prefix.len + 3] != 41 || !status_digits(text[prefix.len..prefix.len + 3]) {
			return none
		}
		kept := text[..prefix.len + 4]
		if prefix.starts_with('Meta') {
			if text.starts_with(kept + '.') { return ProviderPhrase{'notAccepted', kept + '.'} }
			return none
		}
		if prefix.starts_with('xAI OAuth returned') {
			if text == kept { return ProviderPhrase{'notUnderstood', kept} }
			return none
		}
		return ProviderPhrase{'notCompleted', kept}
	}
	for prefix in ['Google sign-in failed: ', 'Meta API key mint failed with status ',
		'OpenAI Codex device code request failed with status ',
		'OpenAI Codex device auth failed with status ',
		'Kimi Code device authorization failed with status ',
		'Kimi Code device token request failed with status ',
		'Meta device authorization failed with status ', 'Meta device token request failed with status '] {
		if !text.starts_with(prefix) { continue }
		if text.len >= prefix.len + 3 && status_digits(text[prefix.len..prefix.len + 3]) {
			return ProviderPhrase{'notCompleted', text[..prefix.len + 3]}
		}
	}
	if text.starts_with('HTTP ') && status_digits(text[5..]) && text[5] in 49 .. 54 {
		return ProviderPhrase{'failedTo', text}
	}
	return none
}

fn dynamic_failure(text string) ?ProviderPhrase {
	if matched := service_status(text) { return matched }
	for name in ['Anthropic', 'OpenAI', 'OpenRouter', 'Radius', 'Google AI Ultra plan'] {
		prefix := name + ' authorization failed'
		if starts_phrase(text, prefix) { return ProviderPhrase{'refused', prefix} }
	}
	for name in ['Invalid OpenAI Codex device code response',
		'Invalid OpenAI Codex device auth token response',
		'Invalid Kimi Code device authorization response', 'Invalid Meta device authorization response',
		'OpenAI Codex token exchange response missing fields',
		'Kimi Code token poll response missing fields'] {
		if starts_phrase(text, name) { return ProviderPhrase{'notUnderstood', name} }
	}
	for name in ['Radius OAuth token request failed', 'Radius OAuth device authorization failed'] {
		if starts_phrase(text, name) { return ProviderPhrase{'notCompleted', name} }
	}
	for verb in ['Token exchange request failed.', 'Token exchange returned invalid JSON.'] {
		if text.starts_with(verb) {
			key := if verb.contains('invalid') { 'notUnderstood' } else { 'notCompleted' }
			return ProviderPhrase{key, verb}
		}
	}
	// Keep only standard error or field names. A server returning a
	// credential as an error identifier must not expose it as detail.
	for prefix in ['Device flow failed: ', 'ChatGPT authorization failed: '] {
		if !text.starts_with(prefix) { continue }
		code := text[prefix.len..].all_before(': ')
		if code !in ['access_denied', 'expired_token', 'unsupported_grant_type', 'invalid_grant',
			'invalid_request', 'invalid_client', 'server_error', 'invalid_scope',
			'authorization_pending', 'slow_down', 'temporarily_unavailable', 'unauthorized_client',
			'unsupported_response_type'] {
			return none
		}
		key := if prefix.starts_with('ChatGPT') {
			'refused'
		} else if code == 'access_denied' {
			'declined'
		} else if code == 'expired_token' {
			'codeRanOut'
		} else {
			'notCompleted'
		}
		return ProviderPhrase{key, prefix + code}
	}
	for prefix in ['Invalid xAI OAuth response field: ', 'OpenAI OAuth token response has invalid '] {
		if text.starts_with(prefix) && text[prefix.len..] in ['user_code', 'device_code',
			'verification_uri', 'interval', 'expires_in', 'access_token', 'token_type', 'id_token',
			'refresh_token', 'scope'] {
			return ProviderPhrase{'notUnderstood', text}
		}
	}
	if text in ['OpenAI OAuth grant did not include api.connectors.invoke',
		'OpenAI OAuth grant did not include offline_access'] {
		return ProviderPhrase{'notUnderstood', text}
	}
	if text.starts_with('Port ') {
		port := text[5..].all_before(' ')
		phrase := 'Port ' + port + ' is in use, probably by an unfinished login in another pi session or by the Codex CLI.'
		if port.len in 1 .. 6 && port.bytes().all(it.is_digit()) && text.starts_with(phrase) {
			return ProviderPhrase{'portTaken', phrase}
		}
	}
	if text == 'Meta did not issue an API key.' || text == 'Meta did not issue an API key. Complete setup at https://developers.meta.com/setup' {
		return ProviderPhrase{'noApiKey', text}
	}
	if text.starts_with('The pasted callback URL must start with http://') {
		raw := text.all_after('with ')
		return_target(raw) or { return none }
		return ProviderPhrase{'otherAddress', text}
	}
	for prefix in ['Could not load Radius OAuth config from ', 'Invalid Radius OAuth config from '] {
		if !text.starts_with(prefix) { continue }
		origin := text[prefix.len..].all_before(': ')
		local, tls := caught_origin(origin)
		if !local && !tls { return none }
		if prefix.starts_with('Invalid') && text == prefix + origin {
			return ProviderPhrase{'notUnderstood', text}
		}
		digits := text.all_after(': ').all_before(' ')
		if prefix.starts_with('Could') && status_digits(digits) {
			return ProviderPhrase{'notCompleted', prefix + origin + ': ' + digits}
		}
	}
	return none
}

fn provider_phrase(text string) ?ProviderPhrase {
	if text.len > 65536 || !utf8.validate_str(text) { return none }
	exact := word_key('failure', text)
	if exact != '' { return ProviderPhrase{exact, text} }
	return dynamic_failure(text)
}

fn provider_public_text(text string) string {
	if text.len > 65536 || !utf8.validate_str(text) { return '' }
	if matched := provider_phrase(text) { return matched.kept }
	return provider_status(text)
}

struct ProviderFailure {
	key    string
	detail string
	retry  string
}

fn provider_failure(text string, code bool, fallback bool) ProviderFailure {
	safe := if fallback { provider_public_text(text) } else { text }
	rule := provider_phrase(safe) or {
		if fallback { return ProviderFailure{'failedTo', '', 'choose'} }
		return ProviderFailure{}
	}
	key := if code && rule.key == 'olderAddress' {
		'olderCode'
	} else if code && rule.key == 'noCodeInAddress' {
		'noCode'
	} else {
		rule.key
	}
	return ProviderFailure{key, if key in provider_words.details { rule.kept } else { '' }, provider_words.retries[key]}
}

// Generate a displayable status from a fixed operation and three
// digits. Never echo a diagnostic, provider origin, or response body.
fn provider_error_status(failure ProviderFailure) string {
	if failure.key != 'notCompleted' { return '' }
	for prefix in ['OpenAI Codex token exchange failed (', 'OpenAI OAuth token request failed (',
		'OpenRouter OAuth key exchange failed (HTTP '] {
		if !failure.detail.starts_with(prefix) || !failure.detail.ends_with(')') || failure.detail.len != prefix.len + 4 {
			continue
		}
		code := failure.detail[prefix.len..prefix.len + 3]
		if status_digits(code) && code.int() >= 400 && code.int() <= 599 {
			return prefix + code.int().str() + ')'
		}
	}
	return ''
}

// Only a local, fixed label reaches the UI.
fn failure_label(failure ProviderFailure, name string) string {
	if !contracts.provider_page_failure(failure.key in provider_words.labels, failure.retry == 'same', failure.retry == 'choose') {
		return 'Signing in failed.'
	}
	return provider_label(failure.key, name)
}
