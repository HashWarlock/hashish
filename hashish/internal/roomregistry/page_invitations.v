module roomregistry

// LinkRows, LinkSheet and RevokeConfirm in Pi's Things plugin (MIT,
// docs/vroom/PI-LICENSE). The host only supplies visible columns. No
// credential or verifier ever belongs to an invitation list.
import hashish.internal.contracts
import sync

pub struct PageInviteRow {
pub:
	id         string
	note       string
	role       string
	target     string
	name       string
	group      string
	group_name string
	creator    string
	expires    i64
	used       i64
	uses       i64 // zero means unlimited
}

pub struct PageLinkPerson {
pub:
	id    string
	name  string
	opens bool
	goes  bool
}

// The invitation list, its selected people and revision must come from
// one authorized read. Include people only for the requested row.
pub struct PageInviteSnapshot {
pub:
	revision i64
	now      i64
	rows     []PageInviteRow
	loaded   bool
	people   []PageLinkPerson
}

pub type PageInviteSource = fn (PageSubject, string) !PageInviteSnapshot

pub struct PageInviteList {
pub:
	open        []PageInviteRow
	used        []PageInviteRow
	next_expiry i64
}

pub struct PageInviteDetail {
pub:
	row        PageInviteRow
	people     []PageLinkPerson
	show_link  bool
	can_revoke bool
}

pub struct PageRevoke {
pub:
	subject       PageSubject
	id            string
	revision      i64
	remove_people bool
}

pub struct PageConsequences {
pub:
	stay  []string
	leave []string
}

@[noinit]
pub struct PageInvitations {
	cmd    PageCommands
	group  string
	source PageInviteSource @[required]
}

@[heap]
struct QuestionState {
	gate &sync.Mutex = sync.new_mutex()
mut:
	used bool
}

@[noinit]
pub struct PageRevokeQuestion {
	links    PageInvitations
	state    &QuestionState
	revision i64
	row      PageInviteRow
	people   []PageLinkPerson
}

pub fn (row PageInviteRow) title() string {
	if row.note != '' { return row.note }
	if row.target != '' { return row.name }
	return 'Invite link'
}

fn (row PageInviteRow) available(now i64) bool {
	return contracts.target_invite_open(row.expires, now, row.uses == 0, row.used, row.uses)
}

fn (cmd PageCommands) may_manage() !PageCommandGrant {
	facts := cmd.facts()!
	if !facts.grant.share || cmd.subject.target.kind !in ['workspace', 'thing'] {
		return error(refused)
	}
	return facts.grant
}

pub fn (cmd PageCommands) invitations(group string, source PageInviteSource) !PageInvitations {
	cmd.may_manage()!
	return PageInvitations{cmd, group, source}
}

fn order_link(a &PageInviteRow, b &PageInviteRow) int {
	if a.expires != b.expires { return if a.expires < b.expires { -1 } else { 1 } }
	if a.id == b.id { return 0 }
	return if a.id < b.id { -1 } else { 1 }
}

fn (links PageInvitations) read(id string) !(PageInviteSnapshot, PageInviteList) {
	links.cmd.may_manage()!
	subject := links.cmd.subject
	held := links.source(subject, id) or { return error(refused) }
	grant := links.cmd.may_manage()!
	if held.now <= 0 || held.revision <= 0 { return error(refused) }
	mut active := []PageInviteRow{}
	mut used := []PageInviteRow{}
	mut next := i64(0)
	mut seen := map[string]bool{}
	t := subject.target
	for row in held.rows {
		if row.id == '' || row.id in seen || row.role !in command_roles || row.uses < 0 || row.expires <= 0
			|| row.used < 0 || (row.uses > 0 && row.used > row.uses) {
			return error(refused)
		}
		seen[row.id] = true
		bucket := contracts.target_invite_row(grant.share, t.kind != 'thing' || t.id == row.target,
			links.group == '' || links.group == row.group, row.available(held.now))
		if bucket == 0 { continue }
		if row.expires > held.now && (next == 0 || row.expires < next) { next = row.expires }
		if bucket == 1 { active << row } else { used << row }
	}
	active.sort_with_compare(order_link)
	used.sort_with_compare(order_link)
	return held, PageInviteList{active, used, next}
}

pub fn (links PageInvitations) list() !PageInviteList {
	_, list := links.read('')!
	return list
}

fn (links PageInvitations) selected(id string) !(PageInviteSnapshot, PageInviteRow) {
	if id == '' { return error(refused) }
	held, list := links.read(id)!
	for rows in [list.open, list.used] {
		for row in rows {
			if row.id == id { return held, row }
		}
	}
	return error(refused)
}

pub fn (links PageInvitations) detail(id string) !PageInviteDetail {
	held, row := links.selected(id)!
	people := if held.loaded { held.people.clone() } else { []PageLinkPerson{} }
	return PageInviteDetail{row, people, row.available(held.now), held.loaded}
}

pub fn (links PageInvitations) copy(id string, fetch fn (PageSubject, string) !string, write PageClipboard) ! {
	mut s := links.cmd.state
	s.start(1)!
	defer { s.finish(1) }
	start, row := links.selected(id)!
	if !row.available(start.now) { return error(refused) }
	raw := fetch(links.cmd.subject, id) or { return error('Invitation unavailable') }
	finish, again := links.selected(id)!
	if again != row || finish.revision != start.revision || !again.available(finish.now) {
		return error(refused)
	}
	grant := links.cmd.may_manage()!
	address := invitation_address(links.cmd.origin, grant, raw)!
	write(address) or { return error('Copy invitation failed') }
}

pub fn (links PageInvitations) ask(id string) !PageRevokeQuestion {
	held, row := links.selected(id)!
	if !held.loaded { return error(refused) }
	mut seen := map[string]bool{}
	for p in held.people {
		if p.id == '' || p.id in seen { return error(refused) }
		seen[p.id] = true
	}
	return PageRevokeQuestion{links, &QuestionState{}, held.revision, row, held.people.clone()}
}

fn (q PageRevokeQuestion) current() !bool {
	held, row := q.links.selected(q.row.id)!
	return held.loaded && held.revision == q.revision && row == q.row && held.people == q.people
}

pub fn (q PageRevokeQuestion) consequences(remove bool) !PageConsequences {
	if !q.current()! { return error(refused) }
	q.state.gate.lock()
	defer { q.state.gate.unlock() }
	if q.state.used { return error(refused) }
	if !remove { return PageConsequences{} }
	return PageConsequences{q.people.filter(!it.goes).map(it.name), q.people.filter(it.goes).map(it.name)}
}

pub fn (q PageRevokeQuestion) cancel() {
	mut state := q.state
	state.gate.lock()
	defer { state.gate.unlock() }
	state.used = true
}

// Commit must compare the supplied revision under its own writer lock.
// Changes to the question, even one extra person, require a fresh prompt.
pub fn (q PageRevokeQuestion) confirm(remove bool, commit fn (PageRevoke) !) ! {
	mut s := q.links.cmd.state
	s.start(3)!
	defer { s.finish(3) }
	mut state := q.state
	state.gate.lock()
	fresh := !state.used
	state.used = true
	state.gate.unlock()
	if !fresh { return error(refused) }
	same := q.current()!
	grant := q.links.cmd.may_manage()!
	mode := contracts.target_revoke(grant.share, q.row.id != '', q.revision > 0, same, fresh, q.people.len, remove)
	if mode == 0 { return error(refused) }
	commit(PageRevoke{q.links.cmd.subject, q.row.id, q.revision, mode == 2}) or { return error('Revoke failed') }
}
