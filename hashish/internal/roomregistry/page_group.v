module roomregistry

// Pi's MakeGroup and SettingsUp (MIT, docs/vroom/PI-LICENSE).
import hashish.internal.contracts
import sync

pub struct PageGroupOutcome {
pub:
	kind string // dismissed, retry, partial or open
	href string // link to a group made without its role
	move PageMove
}

@[heap]
struct GroupState {
	gate &sync.Mutex = sync.new_mutex()
mut:
	live    bool = true
	pending bool
	made    bool
}

@[noinit]
pub struct PageGroupSheet {
	cmd   PageCommands
	state &GroupState
}

pub fn (cmd PageCommands) group_sheet() !PageGroupSheet {
	cmd.may_manage()!
	if cmd.subject.target.kind != 'workspace' { return error(refused) }
	return PageGroupSheet{cmd, &GroupState{}}
}

pub fn (sheet PageGroupSheet) dismiss() {
	mut state := sheet.state
	state.gate.lock()
	defer { state.gate.unlock() }
	state.live = false
}

fn (mut s GroupState) begin() ! {
	s.gate.lock()
	defer { s.gate.unlock() }
	if !contracts.target_group_submit(s.live, s.pending, s.made) { return error(refused) }
	s.pending = true
}

fn (mut s GroupState) end(made bool, assigned bool) int {
	s.gate.lock()
	defer { s.gate.unlock() }
	s.pending = false
	s.made = made
	return contracts.target_group_result(s.live, made, assigned)
}

// Back can dismiss a pending gesture. The service still finishes the
// requested role if permitted. A group returned by the service consumes
// this sheet even if the second operation fails.
pub fn (sheet PageGroupSheet) make(name string, role string, create fn (PageSubject, string) !string,
	assign fn (PageSubject, string, string) !) !PageGroupOutcome {
	cmd := sheet.cmd
	subject := cmd.subject
	trimmed := name.trim_space()
	chosen := if role == '' { 'participant' } else { role }
	if trimmed == '' || chosen !in command_roles { return error(refused) }
	cmd.may_manage()!
	mut state := sheet.state
	state.begin()!
	mut made := false
	mut assigned := false
	mut ended := false
	defer { if !ended { state.end(made, assigned) } }
	group := create(subject, trimmed) or { '' }
	made = group != ''
	cmd.may_manage()!
	target := PageTarget{'group', subject.target.workspace, group}
	mut path := ''
	if made {
		path = PageDestination{}.arrival(target, cmd.links.drawing())!.address()!
		assigned = true
		assign(subject, group, chosen) or { assigned = false }
		cmd.may_manage()!
	}
	ended = true
	return match state.end(made, assigned) {
		1 { PageGroupOutcome{ kind: 'retry' } }
		2 { PageGroupOutcome{ kind: 'partial', href: cmd.links.href(target, PageDestination{})! } }
		3 { PageGroupOutcome{ kind: 'open', move: PageMove{ kind: 'replace', path: path } } }
		else { PageGroupOutcome{ kind: 'dismissed' } }
	}
}

pub struct PageSettingsLink {
pub:
	kind string
	id   string
	href string
}

// The host supplies presence for the parent in the current Locate path.
// No caller can substitute another workspace or a different source app.
pub fn (cmd PageCommands) settings_up(present bool) !PageSettingsLink {
	f := cmd.facts()!
	t := cmd.subject.target
	if t.kind !in ['workspace', 'thing'] { return error(refused) }
	from := f.route.face.from
	apps := f.apps.index()!
	index := f.path.len - if t.kind == 'thing' { 1 } else { 2 }
	same := f.route.kind == 'target' && t == f.route.target
	return match contracts.target_settings_up(same, f.route.face.kind == 'settings', from != '', from in apps, present && index >= 0) {
		1 { PageSettingsLink{'app', from, cmd.links.home(from, [])!} }
		2 {
			parent := PageTarget{ kind: 'workspace', workspace: f.path[index].workspace }
			PageSettingsLink{'settings', parent.workspace, cmd.links.href(parent, PageDestination{ kind: 'settings' })!}
		}
		else { PageSettingsLink{} }
	}
}
