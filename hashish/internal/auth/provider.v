module auth

// A trusted V provider drives the protocol. One call may return a
// question, publish a browser/device step, or finish with private bytes.
// No page chooses the person, product, handler, destination or origins.
import crypto.subtle
import encoding.utf8
import hashish.internal.contracts
import net.urllib

pub struct ProviderMethod {
pub:
	id      string
	label   string
	browser bool
}

pub struct ProviderOption {
pub:
	id    string
	label string
}

pub struct ProviderStep {
	code_only bool
pub:
	placeholder string
	// A terminal provider error. Never included in stored page state.
	failure      string
	url          string
	device       string
	verification string
	notice       string
	question     string
	label        string
	return_to    string
	choices      []ProviderOption
	alternatives []ProviderOption
}

pub fn (_ ProviderStep) str() string { return '[private provider step]' }

pub struct ProviderForm {
pub:
	page         string
	flow         string
	name         string
	thing        string
	target       string
	methods      []ProviderMethod
	origins      []string
	style        string = 'button'
	label        string = 'Sign in'
	started_here bool
}

struct ProviderProgress {
mut:
	step     ProviderStep
	pending  bool
	failed   bool
	refusal  string
	detail   string
	retry    string
	option   string
	revision i64
	serial   i64
	question i64
}

@[noinit]
pub struct ProviderAction {
	stamp     ProviderSignal @[required]
	name      string
	code_only bool
	host      SignIns
	serial    i64
pub:
	attempt  string
	page     string
	method   string
	option   string
	question string
	stopped  chan int
pub mut:
	value []u8
}

pub fn (_ ProviderAction) str() string { return '[private provider action]' }

pub type ProviderHandler = fn (ProviderAction) !ProviderStep

fn safe_option_list(list []ProviderOption) bool {
	if list.len > 32 { return false }
	mut seen := map[string]bool{}
	for item in list {
		if !sign_in_name(item.id) || item.id.len > 128 || !sign_in_name(item.label) || item.id in seen {
			return false
		}
		seen[item.id] = true
	}
	return true
}

fn approved_provider_url(url string, origins []string) bool {
	if url == '' { return true }
	origin := oauth_checked_origin(url, origins) or { return false }
	if !url.starts_with(origin + '/') || url.starts_with(origin + '//') { return false }
	return true
}

fn (step ProviderStep) valid(config ProviderForm) bool {
	if !approved_provider_url(step.url, config.origins) || !approved_provider_url(step.verification, config.origins)
		|| (step.device == '') != (step.verification == '') || (step.device != '' && !sign_in_name(step.device))
		|| (step.device != '' && step.url != '') || !safe_option_list(step.choices) || !safe_option_list(step.alternatives)
		|| (step.placeholder != '' && !sign_in_name(step.placeholder))
		|| (step.notice != '' && !sign_in_name(step.notice)) || (step.label != '' && !sign_in_name(step.label))
		|| step.question !in ['', 'select', 'secret', 'text', 'manual_code']
		|| (step.question == 'select') != (step.choices.len > 0)
		|| (step.question != '' && step.question != 'manual_code' && step.label == '') {
		return false
	}
	if step.return_to != '' {
		if step.question != 'manual_code' { return false }
		return_target(step.return_to) or { return false }
	}
	return true
}

// Normalize only in the provider's declared return field. Never fetch
// a pasted URL or take its origin as authority.
fn provider_paste(raw string, address string) !string {
	if address == '' { return raw }
	pasted := raw.trim_space()
	if pasted == '' || pasted.contains_any('\r\n\x00') { return error(no_attempt) }
	if pasted.contains('://') {
		if pasted.all_before('?') != address { return error(no_attempt) }
		return pasted
	}
	if pasted.contains('=') {
		query := if pasted.contains('?') { pasted.all_after('?') } else { pasted }
		return address + '?' + query
	}
	parts := pasted.split('#')
	mut url := address + '?code=' + urllib.query_escape(parts[0])
	if parts.len > 1 { url += '&state=' + urllib.query_escape(parts[1]) }
	return url
}

// Valid only for the outstanding provider call. The host clones the
// bytes, the provider remains responsible for clearing its own copy.
pub fn (action ProviderAction) finish(raw []u8) ! {
	if !credential_json(raw, 65536) { return error(credential_failed) }
	mut s := action.host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	mut entry := s.entries[action.attempt] or { return error(no_attempt) }
	if !action.current(s, entry) { return error(no_attempt) }
	s.finish_entry(action.attempt, raw)!
}

// A live provider may update a notice without replacing its question.
pub fn (action ProviderAction) notice(text string) ! {
	if !sign_in_name(text) { return error(no_attempt) }
	mut s := action.host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	mut entry := s.entries[action.attempt] or { return error(no_attempt) }
	if !s.valid(entry) || entry.done || entry.taken || entry.page.serial != action.serial {
		return error(no_attempt)
	}
	entry.page.step = ProviderStep{ ...entry.page.step, notice: provider_notice('note', text, action.name) }
	entry.page.revision++
}

fn (action ProviderAction) current(s &SignInState, entry &SignInEntry) bool {
	return contracts.provider_page_delivery(s.valid(entry), s.current == entry.id, !entry.done && !entry.taken, entry.page.pending, action.serial, entry.page.serial)
}

fn (mut action ProviderAction) perform(config ProviderForm, handler ProviderHandler) {
	defer { subtle.secure_zero(mut action.value) }
	mut failure := ProviderFailure{}
	result := handler(action) or {
		failure = provider_failure(err.msg(), action.code_only, true)
		ProviderStep{}
	}

	valid := result.valid(config)
	if valid && result.failure != '' {
		failure = provider_failure(result.failure, action.code_only, true)
	}
	mut s := action.host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	mut entry := s.entries[action.attempt] or { return }
	if !action.current(s, entry) { return }
	entry.page.pending = false
	entry.page.revision++
	if failure.key != '' || !valid {
		// Provider failures can include raw codes. Show fixed text only.
		entry.page.failed = action.question == '' || result.failure != ''
		if valid && result.failure != '' {
			// Show only the already public context of the failed step.
			entry.page.step = ProviderStep{ url: result.url, notice: provider_notice('note', result.notice, config.name) }
			entry.page.detail = provider_error_status(failure)
		}
		entry.page.retry = failure.retry
		entry.page.refusal = if failure.key !in ['', 'failedTo'] || entry.page.failed {
			failure_label(failure, config.name)
		} else if action.question == 'manual_code' && !action.code_only {
			'That address is from another sign-in.'
		} else {
			'That answer was not accepted. Try again.'
		}
		return
	}
	entry.page.step = result.for_page(config.name)
	entry.page.question++
	entry.page.refusal = ''
}

fn (p ProviderProgress) retry_option() string {
	if contracts.provider_retry_option(p.failed, p.retry == 'same', p.option != '') {
		return p.option
	}
	return ''
}

fn provider_input(progress ProviderProgress, value string, visible bool) ![]u8 {
	step := progress.step
	if !contracts.provider_page_answer(!progress.failed, step.question != '', visible, !progress.pending, value.len,
		step.question == 'select', step.choices.any(it.id == value)) || !utf8.validate_str(value) || value.contains('\x00') {
		return error(no_attempt)
	}
	if step.question == 'manual_code' { return provider_paste(value, step.return_to)!.bytes() }
	return value.bytes()
}
