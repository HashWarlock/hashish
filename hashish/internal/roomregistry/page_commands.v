module roomregistry

// Pi target-commands.tsx and public-href.ts (MIT, docs/vroom/PI-LICENSE).
// The trusted host binds both the access reader and the native effects.
// No command inherits a target, public base or permission from the DOM.
import hashish.internal.contracts
import hashish.internal.roombridge
import sync
import time

const command_roles = ['viewer', 'participant', 'editor', 'admin']

pub struct PageSubject {
pub:
	principal string
	product   string
	room      string
	target    PageTarget
}

pub struct PageCommandGrant {
pub:
	visible      bool
	share        bool
	generation   i64
	expires_ms   i64
	public_state string // ready, loading, unavailable or failed
	public_base  string // empty when ready means the current origin
}

pub type PageCommandReader = fn (PageSubject) PageCommandGrant
pub type PageClipboard = fn (string) !

pub struct PageMenu {
pub:
	copy_link bool
	share     bool
	invite    bool
	roles     []string
}

pub struct PageShare {
pub:
	target    PageTarget
	read_only bool
	history   []string
}

pub struct PageInvite {
pub:
	subject    PageSubject
	role       string
	unlimited  bool
	expires_ms i64 // duration, not an absolute timestamp
	generation i64
}

@[heap]
struct CommandState {
	gate &sync.Mutex = sync.new_mutex()
mut:
	closed   bool
	copying  bool
	inviting bool
	writing  bool
	bound    bool
	last_id  int
	layers   []SheetLayer
	unfolded []string
	row_id   string
	writes   map[string]int
	turn     int
}

@[noinit]
pub struct PageCommands {
	links   PageLinks
	subject PageSubject
	origin  string
	reader  PageCommandReader @[required]
	version i64
	until   i64
	state   &CommandState
}

struct CommandFacts {
	grant PageCommandGrant
	route PageRoute
	path  []PageRow
	apps  PageApps
	base  string
	menu  PageMenu
}

// Bind one command scope per mounted target. Use a new binding after a
// role revision. An old binding cannot be revived by restoring the role.
pub fn (links PageLinks) commands(origin string, access PageCommandReader) !PageCommands {
	f := links.frame
	if f.target.kind == '' || f.held != '' || !roombridge.valid_origin(origin) {
		return error(refused)
	}
	scope := links.doc.registry.core.scope
	subject := PageSubject{scope.principal, scope.product, scope.room, f.target}
	start := access(subject)
	cmd := PageCommands{links, subject, origin, access, start.generation, start.expires_ms, &CommandState{}}
	if !start.visible { return error(refused) }
	cmd.facts()!
	return cmd
}

fn (s &CommandState) live() bool {
	s.gate.lock()
	defer { s.gate.unlock() }
	return !s.closed
}

fn (mut s CommandState) start(action int) ! {
	s.gate.lock()
	defer { s.gate.unlock() }
	if !contracts.target_command_begin(action, s.closed, s.copying, s.inviting, s.writing) {
		return error(refused)
	}
	if action == 1 { s.copying = true }
	if action == 2 { s.inviting = true }
	if action == 3 { s.writing = true }
}

fn (mut s CommandState) finish(action int) {
	s.gate.lock()
	defer { s.gate.unlock() }
	if action == 1 { s.copying = false }
	if action == 2 { s.inviting = false }
	if action == 3 { s.writing = false }
}

pub fn (cmd PageCommands) close() {
	mut state := cmd.state
	state.retire()
}

fn trusted_base(base string) bool {
	if !base.starts_with('https://') || base.len > 2048 { return false }
	origin := 'https://' + base[8..].all_before('/')
	return roombridge.valid_link_base(base, origin)
}

fn target_base(grant PageCommandGrant, origin string, frame string) string {
	base := grant.public_base
	match contracts.target_copy_origin(grant.public_state == 'ready', base != '', trusted_base(base), frame != '') {
		1 { return origin }
		2 { return base.trim_right('/') }
		3 { return frame }
		else { return '' }
	}
}

fn command_menu(t PageTarget, ready bool, grant bool) PageMenu {
	workspace := t.kind == 'workspace'
	thing := t.kind == 'thing'
	root := t.workspace == 'pi'
	invite := contracts.target_command(3, true, workspace, thing, root, ready, grant)
	return PageMenu{
		copy_link: contracts.target_command(1, true, workspace, thing, root, ready, grant)
		share:     contracts.target_command(2, true, workspace, thing, root, ready, grant)
		invite:    invite
		roles:     if invite { command_roles.clone() } else { []string{} }
	}
}

fn (cmd PageCommands) facts() !CommandFacts {
	if !cmd.state.live() { return error(refused) }
	links := cmd.links
	mut doc := links.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	if links.frame != doc.previous.frame { return error(refused) }
	grant := cmd.reader(cmd.subject)
	before := doc.check(links.frame, false)!
	frame := links.base(lease)!
	now := time.now().unix_milli()
	if !contracts.target_command_live(grant.visible, cmd.state.live() && now < cmd.until,
		cmd.version, grant.generation, grant.expires_ms, now) {
		cmd.close()
		return error(refused)
	}
	base := target_base(grant, cmd.origin, frame)
	return CommandFacts{grant, before.request, before.rows, before.apps, base, command_menu(cmd.subject.target, base != '', grant.share)}
}

pub fn (cmd PageCommands) menu() !PageMenu {
	return cmd.facts()!.menu
}

// The command menu's entry is left before the sheet gets its own.
pub fn (cmd PageCommands) share(from_menu bool) !PageShare {
	facts := cmd.facts()!
	if !facts.menu.share { return error(refused) }
	history := if from_menu { ['traverse', 'push'] } else { ['push'] }
	return PageShare{cmd.subject.target, !facts.grant.share, history}
}

// Clipboard data goes directly to the host. Never put an invitation URL
// in a menu, a history entry, an error or an observer event.
pub fn (cmd PageCommands) copy(write PageClipboard) ! {
	mut state := cmd.state
	state.start(1)!
	defer { state.finish(1) }
	current := cmd.facts()!
	if !current.menu.copy_link { return error(refused) }
	at := PageDestination{}.arrival(cmd.subject.target, cmd.links.drawing())!
	write(based_path(current.base, at.address()!)) or { return error('Copy link failed') }
}

fn invitation_address(origin string, grant PageCommandGrant, raw string) !string {
	if raw.len > 8192 || !raw.contains('#') { return error(refused) }
	path := raw.all_before('#')
	token := raw.all_after_first('#')
	if token == '' || !token.bytes().all(it.is_alnum() || it in [45, 46, 95, 126]) {
		return error(refused)
	}
	for suffix in ['/_pi-roam/invite', '/_pi-roam/invite/'] {
		if path == suffix { return origin + raw }
		if path == origin + suffix { return raw }
		if grant.public_state == 'ready' && trusted_base(grant.public_base)
			&& path == grant.public_base.trim_right('/') + suffix {
			return raw
		}
	}
	return error(refused)
}

// The producer is the authorized workspace service. It must validate
// membership again at commit. A late reply never reaches the clipboard
// after a page change, access revocation or sign-out.
pub fn (cmd PageCommands) invite(role string, issue fn (PageInvite) !string, write PageClipboard) ! {
	mut state := cmd.state
	state.start(2)!
	defer { state.finish(2) }
	start := cmd.facts()!
	mode := contracts.target_invite_default(start.menu.invite, command_roles.index(role))
	if mode == 0 { return error(refused) }
	offer := PageInvite{cmd.subject, role, mode == 2, contracts.target_invite_lifetime(mode), cmd.version}
	raw := issue(offer) or { return error('Invite failed') }
	finish := cmd.facts()!
	if !finish.menu.invite { return error(refused) }
	address := invitation_address(cmd.origin, finish.grant, raw)!
	write(address) or { return error('Copy invitation failed') }
}
