module auth

// Server-owned form and press state derived from Pi's sign-in-attempt,
// sign-in-form, sign-in-press and provider-tab. See docs/vroom/PI-LICENSE.
import crypto.rand as secure
import hashish.internal.contracts

pub const provider_page_path = '/x/pi.auth/form'

@[heap]
struct ProviderPageState {
	host    SignIns
	config  ProviderForm
	grants  map[string]i64
	key     string
	handler ProviderHandler @[required]
mut:
	closed   bool
	mounted  bool
	picking  bool
	expanded bool
	selected string
	own      string
	tracked  string
	done     bool
	turn     i64
	version  i64 = 1
	revision i64
	question i64
}

@[noinit]
pub struct ProviderPage {
	state &ProviderPageState
}

pub fn (_ ProviderPage) str() string { return '[private sign-in page]' }

struct ProviderEvent {
	op      string
	item    string
	value   string
	turn    i64
	version i64
}

fn (_ ProviderEvent) str() string { return '[private sign-in input]' }

struct ProviderFrame {
	version i64
	turn    i64
	markup  string
	tab     int
	address string
	done    string
	poll    bool
}

fn (_ ProviderFrame) str() string { return '[private sign-in view]' }

struct ProviderDisplay {
	id       string
	method   string
	finished bool
	progress ProviderProgress
	need     SignInNeed
}

// One page belongs to one already authenticated session. Filter the
// supplied method list through the live policy and pin grant generations.
pub fn (host SignIns) provider_page(config ProviderForm, handler ProviderHandler) !ProviderPage {
	local, tls := caught_origin(config.page)
	if (!local && !tls) || !sign_in_name(config.name) || !sign_in_name(config.flow)
		|| !sign_in_name(config.label) || config.methods.len !in 1 .. 33 || config.origins.len > 16
		|| config.style !in ['button', 'row', 'card', 'choices'] || (config.thing != '' && !sign_in_name(config.thing))
		|| (config.target != '' && (config.thing == '' || !sign_in_name(config.target))) {
		return error(no_attempt)
	}
	for origin in config.origins {
		_, secure_origin := caught_origin(origin)
		if !secure_origin { return error(no_attempt) }
	}
	mut methods := []ProviderMethod{}
	mut grants := map[string]i64{}
	mut seen := map[string]bool{}
	s := host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.open { return error(no_attempt) }
	for method in config.methods {
		if method.id in seen || !sign_in_name(method.id) || !sign_in_name(method.label) {
			return error(no_attempt)
		}
		seen[method.id] = true
		epoch := s.grant('start', config.flow, method.id, config.thing, config.target)
		if epoch <= 0 { continue }
		methods << method
		grants[method.id] = epoch
	}
	if methods.len == 0 { return error(no_attempt) }
	return ProviderPage{&ProviderPageState{
		host:    host
		config:  ProviderForm{ ...config, methods: methods, origins: config.origins.clone() }
		grants:  grants
		key:     secure.bytes(32)!.hex()
		handler: handler
	}}
}

fn (f &ProviderPageState) live(s &SignInState) bool {
	if f.closed || !s.open { return false }
	c := f.config
	for id, epoch in f.grants {
		if s.grant('start', c.flow, id, c.thing, c.target) != epoch { return false }
	}
	return true
}

fn (f &ProviderPageState) matches(s &SignInState, e &SignInEntry) bool {
	c := f.config
	return contracts.provider_page_match(!e.taken && s.valid(e) && e.issued == f.grants[e.method], e.flow == c.flow,
		e.thing == c.thing, e.target == c.target, e.method in f.grants, c.started_here, e.id == f.own)
}

fn (mut f ProviderPageState) sync_view(mut s SignInState) !ProviderDisplay {
	s.sweep()
	if !f.live(s) {
		f.closed = true
		return error(no_attempt)
	}
	c := f.config
	mut d := ProviderDisplay{ method: if f.selected != '' { f.selected } else { c.methods[0].id } }
	if entry := s.entries[s.current] {
		if f.matches(s, entry) && (f.selected == '' || f.selected == entry.method) {
			p := entry.page
			if !p.step.valid(c) { return error(no_attempt) }
			need := sign_in_need(c.page, !entry.done && !p.failed, p.step.url != '', p.step.question,
				p.step.return_to, p.option != '', p.step.alternatives.map(it.id))!
			d = ProviderDisplay{entry.id, entry.method, entry.done, p, need}
		}
	}
	if f.tracked != d.id {
		f.turn++
		f.version++
		f.tracked = d.id
		f.expanded = false
		f.picking = false
	}
	if f.done != d.finished || f.revision != d.progress.revision || f.question != d.progress.question {
		if f.question != d.progress.question || d.finished || !d.need.help { f.expanded = false }
		f.done = d.finished
		f.revision = d.progress.revision
		f.question = d.progress.question
		f.version++
	}
	return d
}

fn (f &ProviderPageState) layout(mount bool) int {
	c := f.config
	style := match c.style {
		'button' { 1 }
		'choices' { 3 }
		else { 2 }
	}
	return contracts.provider_page_start(style, c.methods.len, c.methods[0].browser, mount)
}

fn (mut f ProviderPageState) begin(mut s SignInState, method string, option string) ! {
	c := f.config
	if method !in f.grants { return error(no_attempt) }
	id := s.create_entry(c.flow, method, c.thing, c.target, [])!
	mut entry := s.entries[id] or { return error(no_attempt) }
	if entry.issued != f.grants[method] {
		s.remove(id)
		return error(no_attempt)
	}
	f.selected = method
	f.own = id
	entry.page.option = option
	f.dispatch(mut entry, '', [])
}

fn (f &ProviderPageState) dispatch(mut entry SignInEntry, question string, input []u8) {
	entry.page.pending = true
	entry.page.revision++
	entry.page.serial++
	entry.page.refusal = ''
	mut action := &ProviderAction{
		stamp:     ProviderSignal{f, entry.method, entry.started}
		name:      f.config.name
		code_only: entry.page.step.code_only
		host:      f.host
		serial:    entry.page.serial
		attempt:   entry.id
		page:      f.config.page
		method:    entry.method
		option:    entry.page.option
		question:  question
		value:     input
		stopped:   entry.stop
	}
	spawn action.perform(f.config, f.handler)
}

// A browser event may choose an offered control. It cannot name
// another person's attempt, policy, issuer, handler, or callback URL.
fn (mut f ProviderPageState) apply(mut s SignInState, d ProviderDisplay, event ProviderEvent) ! {
	c := f.config
	match event.op {
		'mount' {
			if f.mounted { return }
			f.mounted = true
			if f.layout(true) == 1 && d.id == '' { f.begin(mut s, d.method, '')! }
			return
		}
		'status' { return }
		else {}
	}
	cancel := event.op in ['cancel', 'leave']
	if !contracts.provider_page_event(f.mounted, event.turn == f.turn, event.version == f.version, d.progress.pending, cancel) {
		return error(no_attempt)
	}
	if event.op != 'answer' && event.value != '' { return error(no_attempt) }
	active := d.id != '' && !d.finished && !d.progress.failed
	match event.op {
		'cancel', 'leave' {
			if d.id != '' && (!d.finished || event.op == 'cancel') { s.remove(d.id) }
			f.picking = false
			f.expanded = false
			f.own = ''
			if event.op == 'leave' { f.closed = true }
		}
		'choose' {
			if c.style != 'button' || c.methods.len < 2 || event.item !in f.grants || event.item == d.method {
				return error(no_attempt)
			}
			if active { s.remove(d.id) }
			f.selected = event.item
			f.own = ''
		}
		'press' {
			if d.id != '' || f.picking { return error(no_attempt) }
			match f.layout(false) {
				1 { f.begin(mut s, d.method, '')! }
				2 { f.picking = true }
				else { return error(no_attempt) }
			}
		}
		'pick' {
			if !f.picking && f.layout(false) != 3 { return error(no_attempt) }
			if active && event.item == d.method { return error(no_attempt) }
			f.begin(mut s, event.item, '')!
		}
		'help' {
			if !active || !d.need.help || f.expanded { return error(no_attempt) }
			f.expanded = true
		}
		'other' {
			if !active || !f.expanded || event.item !in d.need.others { return error(no_attempt) }
			f.begin(mut s, d.method, event.item)!
		}
		'retry' {
			if !d.progress.failed { return error(no_attempt) }
			f.begin(mut s, d.method, d.progress.retry_option())!
		}
		'answer' {
			if !active { return error(no_attempt) }
			mut entry := s.entries[d.id] or { return error(no_attempt) }
			input := provider_input(d.progress, event.value, d.need.ask || (f.expanded && d.need.paste)) or {
				entry.page.refusal = 'Check your answer and try again.'
				entry.page.revision++
				return
			}
			f.dispatch(mut entry, d.progress.step.question, input)
		}
		else { return error(no_attempt) }
	}
	f.version++
}

fn (page ProviderPage) exchange(event ProviderEvent) !ProviderFrame {
	mut f := page.state
	mut s := f.host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	initial := f.sync_view(mut s)!
	f.apply(mut s, initial, event)!
	if f.closed { return ProviderFrame{ tab: 2 } }
	d := f.sync_view(mut s)!
	return f.frame(d, event.op == 'status' && f.version == event.version)
}

pub fn (page ProviderPage) completed() ?string {
	mut f := page.state
	mut s := f.host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	d := f.sync_view(mut s) or { return none }
	if !d.finished { return none }
	return d.id
}

pub fn (page ProviderPage) close() {
	mut f := page.state
	mut s := f.host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if f.closed { return }
	if entry := s.entries[s.current] {
		if entry.id == f.tracked && !entry.done && f.matches(s, entry) { s.remove(entry.id) }
	}
	f.closed = true
}

// A trusted provider can announce an external status change to matching
// views without granting consent. A signal never identifies an adoptable
// attempt and is unrelated to page.completed() or credential storage.
@[noinit]
pub struct ProviderSignal {
	source  &ProviderPageState
	method  string
	started i64
}

pub fn (_ ProviderSignal) str() string { return '[private provider signal]' }

pub fn (action ProviderAction) signal() ProviderSignal {
	return action.stamp
}

// An observer can hear a late external notification even after the
// initiating form has cancelled. Never deliver it to that form, another
// person or product, a new grant generation, or a fresh-consent page.
pub fn (page ProviderPage) observes(signal ProviderSignal) bool {
	f := page.state
	origin := signal.source
	s := f.host.state
	if s != origin.host.state { return false }
	s.gate.lock()
	defer { s.gate.unlock() }
	method := signal.method
	a := origin.config
	b := f.config
	live := contracts.sign_in_live(s.open, true, origin.grants[method], f.grants[method], signal.started, s.clock(), false)
	matches := contracts.provider_page_match(live, a.flow == b.flow, a.thing == b.thing,
		a.target == b.target, method in f.grants, b.started_here, false)
	return contracts.provider_page_observer(f.live(s), origin != f, matches,
		f.own == '', f.selected == '' || f.selected == method)
}
