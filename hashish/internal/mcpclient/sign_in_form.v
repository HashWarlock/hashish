module mcpclient

// Pi MCP sign-in-form (MIT, docs/vroom/PI-LICENSE). An empty reply
// acknowledges one request. It never delegates a credential or an Edit.
import hashish.internal.contracts
import sync

pub struct SignInTarget {
pub:
	principal string
	product   string
	request   string
	workspace string
	server    string
}

pub struct SignInRights {
pub:
	generation i64
	open       bool
	refreshing bool
	pending    bool
}

pub struct SignInServer {
pub:
	status    string
	url       string
	sourced   bool
	challenge i64
}

pub struct SignInAttempt {
pub:
	location string
	ready    fn () bool @[required]
	finish   fn () ! @[required]
	cancel   fn () @[required]
}

pub fn (_ SignInAttempt) str() string { return '[private sign-in attempt]' }

// These are trusted host callbacks. rights and reply must validate the
// entire target against the authenticated person's current request.
// reply rechecks the generation at settlement, under the request writer.
pub struct SignInActions {
pub:
	rights    fn (SignInTarget) !SignInRights @[required]
	watch     fn (SignInTarget) !SignInServer @[required]
	reconnect fn (SignInTarget) ! @[required]
	reply     fn (SignInTarget, i64, bool) ! @[required]
}

struct SignInView {
	rights    SignInRights
	hold      int
	server    SignInServer
	account   LoginAccess
	selected  FileLoginStatus
	editor    bool
}

fn (view SignInView) same_server(other SignInView) bool {
	return view.editor && other.editor && view.rights.generation == other.rights.generation
		&& view.account == other.account && view.server.url == other.server.url
}

fn (view SignInView) same_challenge(next SignInView) bool {
	return contracts.mcp_form_challenge(view.server.challenge, next.server.challenge,
		view.same_server(next), next.server.status == 'signIn')
}

fn (view SignInView) progress(next SignInView) int {
	return contracts.mcp_form_progress(true, view.same_server(next) && view.selected == next.selected,
		view.same_challenge(next), next.server.status == 'connecting', next.server.status == 'connected',
		next.rights.refreshing, next.hold == 2, next.rights.pending)
}

struct SignInFlow {
	view    SignInView
	attempt SignInAttempt
}

@[heap]
struct SignInState {
	gate &sync.Mutex = sync.new_mutex()
mut:
	ticket  string
	expires i64
	offered SignInView
	flow    ?SignInFlow
	kept    ?SignInView
	message string
	settled string
}

@[noinit]
pub struct SignInPanel {
	target SignInTarget
	name   string
	origin string
	address string
	issuer string
	actions SignInActions
	account fn () !LoginAccess @[required]
	status  fn () !FileLoginStatus @[required]
	open    fn (string, fn () bool) !SignInAttempt @[required]
	state  &SignInState
}

pub fn (_ SignInPanel) str() string { return '[private MCP sign-in form]' }

pub fn sign_in_panel(target SignInTarget, origin string, login FileLogin, actions SignInActions,
	open fn (string, fn () bool) !SignInAttempt) !SignInPanel {
	config := login.managed or { return error(refused) }
	scope := login.workspace.account_scope() or { return error(refused) }
	if scope.principal != target.principal || scope.product != target.product
		|| scope.room != target.workspace { return error(refused) }
	if target.request.len !in 1 .. 257 || target.server != login.server || origin == '' {
		return error(refused)
	}
	return SignInPanel{target, login.name, origin, login.url, origin_of(config.provider.authorization),
		actions, fn [login, target] () !LoginAccess {
			account := login.access(true)!
			if account.view.room != target.workspace || account.view.principal != target.principal
				|| account.view.product != target.product { return error(refused) }
			return account
		}, login.status, open, &SignInState{}}
}

fn (p SignInPanel) snapshot() SignInView {
	if p.state.settled != '' { return SignInView{} }
	rights := p.actions.rights(p.target) or { return SignInView{} }
	hold := contracts.mcp_form_hold(rights.generation, rights.open, rights.refreshing, rights.pending)
	if hold == 0 { return SignInView{} }
	basic := SignInView{rights: rights, hold: hold}
	account := p.account() or { return basic }
	server := p.actions.watch(p.target) or { return basic }
	if !contracts.mcp_form_server(account.view.edit, account.use, server.url == p.address,
		server.url.starts_with('https://') || server.url.starts_with('http://'), server.sourced) {
		return basic
	}
	selected := p.status() or { return basic }
	if p.account() or { return basic } != account { return basic }
	if p.actions.rights(p.target) or { return SignInView{} } != rights { return SignInView{} }
	return SignInView{rights, hold, server, account, selected, true}
}

fn (mut s SignInState) detach() {
	if flow := s.flow {
		s.flow = none
		flow.attempt.cancel()
	}
	s.kept = none
	s.ticket = ''
}

// Every operation uses the same nonblocking lease. A competing view,
// duplicate POST or reentrant watch cannot spend the same ticket.
pub fn (p SignInPanel) close() ! {
	mut s := p.state
	if !s.gate.try_lock() { return error(refused) }
	defer { s.gate.unlock() }
	s.detach()
	s.settled = 'Closed'
}

fn (p SignInPanel) settle(view SignInView, accept bool) {
	mut s := p.state
	s.detach()
	p.actions.reply(p.target, view.rights.generation, accept) or {
		s.message = 'Your reply didn’t go through. Try again.'
		return
	}
	s.message = ''
	s.settled = if accept { 'Request answered' } else { 'Request declined' }
}

fn (p SignInPanel) start(view SignInView) !string {
	mut s := p.state
	s.detach()
	// This guard runs during discovery and again at keyring commit. It
	// must not read the keyring or reenter the panel.
	current := fn [p, view] () bool {
		rights := p.actions.rights(p.target) or { return false }
		if !rights.open || rights.generation != view.rights.generation || rights.pending { return false }
		server := p.actions.watch(p.target) or { return false }
		return server == view.server
	}
	attempt := p.open(view.selected.revision, current)!
	if p.snapshot() != view || origin_of(attempt.location) != p.issuer {
		attempt.cancel()
		return error(refused)
	}
	s.flow = SignInFlow{view, attempt}
	return attempt.location
}

fn (p SignInPanel) reconnect() {
	mut s := p.state
	p.actions.reconnect(p.target) or {
		s.kept = none
		s.message = 'Couldn’t connect. Try again.'
	}
}

// Called by the native receiver after a callback and by the connection
// watcher on changes. A GET only renders. It never redeems or answers.
pub fn (p SignInPanel) advance() ! {
	mut s := p.state
	if !s.gate.try_lock() { return error(refused) }
	defer { s.gate.unlock() }
	mut view := p.snapshot()
	if flow := s.flow {
		if !flow.view.same_challenge(view) || view.selected != flow.view.selected {
			s.detach()
			return
		}
		if view.hold != 2 || !flow.attempt.ready() { return }
		s.flow = none
		s.ticket = ''
		defer { flow.attempt.cancel() }
		flow.attempt.finish() or {
			s.message = 'Sign-in failed. Try again.'
			return
		}
		after := p.snapshot()
		if !view.same_server(after) || !after.selected.signed_in
			|| view.selected.revision == after.selected.revision { return }
		kept := SignInView{...view, selected: after.selected}
		// The watcher may have advanced during exchange. Never start
		// over a replacement challenge or hide an intervening failure.
		if kept.progress(after) == 0 { return }
		s.kept = kept
		if view.same_challenge(after) { p.reconnect() }
		view = p.snapshot()
	}
	if kept := s.kept {
		match kept.progress(view) {
			1 { return }
			2 { p.settle(view, true) }
			else { s.kept = none }
		}
	}
}
