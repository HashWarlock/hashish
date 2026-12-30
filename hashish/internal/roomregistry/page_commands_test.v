module roomregistry

import hashish.internal.roombridge
import json2
import os
import time

const command_principal = 'sha256:' + 'a'.repeat(64)
const command_room = '00000000-0000-0000-0000-000000000004'
const command_origin = 'https://pi.test'

struct CapturedMenu {
	target     PageTarget
	share      bool
	base_state string
	base       string
	frame      string
	copy       bool
	shared     bool
	invite     bool
	href       string
}

struct CapturedOffer {
	kind      string
	roles     []string
	workspace string
	role      string
	unlimited bool
	expires   i64
	thing     string
	path      string
}

struct CapturedGroup {
	name string
	role string
	href string
	kind string
	path string
	step string
}

struct CapturedTitle {
	id    string
	title string
}

struct CapturedList {
	now    i64
	thing  string
	group  string
	active []CapturedTitle
	used   []CapturedTitle
	next   i64
}

struct CapturedUp {
	kind    string
	from    string
	present bool
	app     string
	parent  string
	href    string
}

struct CapturedCommands {
	revision string
	checks   []string
	groups   []CapturedGroup
	menus    []CapturedMenu
	offers   []CapturedOffer
	lists    []CapturedList
	up       []CapturedUp
}

fn command_cases() !CapturedCommands {
	data := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-page-commands.json').to_string()
	pi := json2.decode[CapturedCommands](data)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && pi.checks.len == 17
	assert pi.menus.len == 60 && pi.offers.len == 8 && pi.lists.len == 16 && pi.groups.len == 3 && pi.up.len == 12
	return pi
}

@[heap]
struct CommandsFixture {
mut:
	visible    bool   = true
	share      bool   = true
	generation i64    = 1
	state      string = 'ready'
	base       string
	writes     []string
	calls      int
	grant_ms   i64 = 60000
	held       PageInviteSnapshot
}

fn (s &CommandsFixture) grant(a PageSubject) PageCommandGrant {
	assert a.principal == command_principal && a.product == 'operations' && a.room == command_room
	return PageCommandGrant{s.visible, s.share, s.generation, time.now().unix_milli() + s.grant_ms, s.state, s.base}
}

fn (mut s CommandsFixture) write(value string) ! {
	s.writes << value
}

fn (s &CommandsFixture) snapshot(_ PageSubject, _ string) !PageInviteSnapshot {
	return s.held
}

fn command_host() !(Registry, PageHost) {
	r := open(command_principal, 'operations', command_room, .page_apps, fn (_ Check) Grant {
		return Grant{true, true, true, 1, time.now().unix_milli() + 60000}
	})!
	r.register(Owner{ plugin: 'lab' }, [Item{ key: 'lab.app', reference: 'app' }])!
	return r, r.page_host(fn (t PageTarget) PageRead {
		mut path := [PageRow{ workspace: 'pi' }]
		if t.workspace != 'pi' { path << PageRow{ workspace: t.workspace } }
		return PageRead{ state: 'ready', version: 1, rows: path, views: PageViews{ own: [PageView{ id: 'lab.view', nests: true }] } }
	})!
}

fn command_bridge() !roombridge.Page {
	p := roombridge.new_page(roombridge.Binding{
		principal: command_principal
		product:   'operations'
		room:      command_room
		origin:    'https://shell.test'
		authorize: fn (_ string, _ string, _ string, _ string) i64 {
			return time.now().unix_milli() + 60000
		}
	})!
	p.arrive('system')!
	greet := '{"channel":"pi-host","message":{"version":1,"kind":"hello","sequence":1,"capabilities":["route"],"values":{"linkBase":"https://shell.test/project","insets":{"top":0,"bottom":0,"left":0,"right":0},"regions":[],"titlebarArea":{"x":0,"y":0,"width":0,"height":0}}}}'
	assert p.receive('https://shell.test', true, greet)!.answered
	p.frame(true)!
	p.frame(true)!
	return p
}

fn test_pinned_commands_and_defaults() ! {
	pi := command_cases()!
	r, h := command_host()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	p := command_bridge()!
	defer { p.stop() or {} }
	for row in pi.menus {
		mut s := &CommandsFixture{ share: row.share, state: row.base_state, base: row.base }
		frame := h.tab(row.target, '', [])!
		links := if row.frame == '' { h.links(frame)! } else { h.framed_links(frame, p)! }
		cmd := links.commands(command_origin, s.grant)!
		menu := cmd.menu()!
		assert menu.copy_link == row.copy && menu.share == row.shared && menu.invite == row.invite
		if menu.share {
			sheet := cmd.share(true)!
			assert sheet.target == row.target && sheet.read_only == !row.share && sheet.history == [
				'traverse',
				'push',
			]
			assert cmd.share(false)!.history == ['push']
		} else if _ := cmd.share(true) {
			assert false
		}
		if menu.copy_link {
			cmd.copy(s.write)!
			assert s.writes == [row.href]
		} else {
			mut refused_copy := false
			cmd.copy(s.write) or { refused_copy = true }
			assert refused_copy && s.writes.len == 0
		}
	}
	for offer in pi.offers {
		mut s := &CommandsFixture{}
		target := PageTarget{offer.kind, offer.workspace, offer.thing}
		cmd := h.links(h.tab(target, '', [])!)!.commands(command_origin, s.grant)!
		assert cmd.menu()!.roles == offer.roles
		cmd.invite(offer.role, fn [offer, target] (v PageInvite) !string {
			assert v.role == offer.role && v.unlimited == offer.unlimited && v.expires_ms == offer.expires
			assert v.subject.target == target && v.generation == 1
			return '/_pi-roam/invite#synthetic'
		}, s.write)!
		assert s.writes.len == 1 && s.writes[0].all_before('#') == offer.path
	}
	println('PASS 17 pinned Pi callbacks, 60 menus across five targets and six public base states, eight timed role offers')
}

fn command_rows() []PageInviteRow {
	return [
		PageInviteRow{ id: 'z', role: 'viewer', uses: 2, used: 1, expires: 300, target: 'plan', name: 'PLAN', group: 'kids' },
		PageInviteRow{ id: 'b', role: 'viewer', note: 'Open', used: 3, expires: 300, target: 'plan', name: 'PLAN' },
		PageInviteRow{ id: 'c', role: 'viewer', uses: 1, used: 1, expires: 400, group: 'kids' },
		PageInviteRow{ id: 'd', role: 'viewer', note: 'Late', uses: 2, used: 1, expires: 100, target: 'plan', name: 'PLAN', group: 'kids' },
		PageInviteRow{ id: 'e', role: 'viewer', uses: 1, expires: 200 },
		PageInviteRow{ id: 'a', role: 'viewer', expires: 300, target: 'other', name: 'OTHER', group: 'kids' },
	]
}

fn test_pinned_link_lists_and_settings() ! {
	pi := command_cases()!
	r, h := command_host()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	mut s := &CommandsFixture{}
	for row in pi.lists {
		s.held = PageInviteSnapshot{ revision: 1, now: row.now, rows: command_rows() }
		target := PageTarget{if row.thing == '' { 'workspace' } else { 'thing' }, 'child', row.thing}
		cmd := h.links(h.tab(target, '', [])!)!.commands(command_origin, s.grant)!
		links := cmd.invitations(row.group, s.snapshot)!
		list := links.list()!
		assert list.next_expiry == row.next
		assert list.open.map(CapturedTitle{it.id, it.title()}) == row.active
		assert list.used.map(CapturedTitle{it.id, it.title()}) == row.used
		for item in list.used {
			assert !links.detail(item.id)!.show_link
		}
	}
	for row in pi.up {
		path := '/w/pi/child' + if row.kind == 'thing' { '/t/plan' } else { '' }
		from := if row.from == '' { '' } else { '?from=' + row.from }
		frame := h.page(path + '/settings' + from, '', false)!
		cmd := h.links(frame)!.commands(command_origin, s.grant)!
		link := cmd.settings_up(row.present)!
		assert link.href == row.href && link.id == row.app + row.parent
	}
	println('PASS 16 scoped lists, titles, exact expiry and 12 Settings return links')
}

fn group_create(_ PageSubject, name string) !string {
	assert name == 'Group'
	return 'kids'
}

fn test_pinned_group_steps() ! {
	r, h := command_host()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	s := &CommandsFixture{}
	target := PageTarget{ kind: 'workspace', workspace: 'pi' }
	cmd := h.links(h.tab(target, '', [])!)!.commands(command_origin, s.grant)!
	for row in command_cases()!.groups {
		sheet := cmd.group_sheet()!
		apply := fn [sheet, row] (sub PageSubject, id string, role string) ! {
			assert sub.target.workspace == 'pi' && id == 'kids' && role == row.role
			if row.kind == 'partial' { return error('denied') }
			if row.kind == 'dismissed' { sheet.dismiss() }
		}
		try_again := sheet.make('  ' + row.name + ' ', '', fn (_ PageSubject, _ string) !string {
			return error('refused')
		}, apply)!
		assert try_again.kind == 'retry'
		done := sheet.make('  ' + row.name + ' ', '', group_create, apply)!
		assert done.kind == row.kind && done.href == row.href && done.move.path == row.path && done.move.kind == row.step
		if _ := sheet.make(row.name, 'viewer', group_create, apply) {
			assert false
		}
	}
	println('PASS group role accepted, dismissed while pending, refused after creation, retry before creation only')
}

fn denied_invite(_ PageInvite) !string {
	return error('private detail')
}

fn test_role_loss_late_copy_and_pending_independence() ! {
	r, h := command_host()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	mut s := &CommandsFixture{}
	target := PageTarget{ kind: 'thing', workspace: 'child', id: 'plan' }
	bound := h.links(h.tab(target, '', [])!)!
	cmd := bound.commands(command_origin, s.grant)!
	mut refused_count := 0
	cmd.invite('owner', denied_invite, s.write) or { refused_count++ }
	cmd.invite('admin', denied_invite, s.write) or {
		assert err.msg() == 'Invite failed'
		refused_count++
	}
	cmd.copy(fn (_ string) ! { return error('private detail') }) or {
		assert err.msg() == 'Copy link failed'
		refused_count++
	}
	cmd.invite('viewer', fn [cmd, mut s] (_ PageInvite) !string {
		mut blocked := false
		cmd.invite('viewer', denied_invite, s.write) or {
			blocked = true
			assert err.msg() != 'Invite failed'
		}
		assert blocked
		cmd.copy(s.write)!
		return '/_pi-roam/invite/#sample'
	}, s.write)!
	assert s.writes == [command_origin + '/at/w/child/t/plan',
		command_origin + '/_pi-roam/invite/#sample']
	for raw in ['https://other.test/_pi-roam/invite#sample', '/wrong#value', '/_pi-roam/invite/#',
		'/_pi-roam/invite/#x?field=y'] {
		cmd.invite('viewer', fn [raw] (_ PageInvite) !string { return raw }, s.write) or { refused_count++ }
	}
	for unsafe_base in ['https://relay.test/path?leak=1', 'https://relay.test/%2e%2e',
		'http://relay.test', 'https://relay.test/#value'] {
		s.base = unsafe_base
		assert !cmd.menu()!.copy_link
	}
	s.base = ''
	cmd.invite('viewer', fn [mut s] (_ PageInvite) !string {
		s.share = false
		return '/_pi-roam/invite#late'
	}, s.write) or { refused_count++ }
	cmd.invite('viewer', denied_invite, s.write) or { refused_count++ }
	if _ := cmd.invitations('', s.snapshot) {
		assert false
	}
	assert cmd.share(true)!.read_only
	s.share = true
	cmd.invite('viewer', fn [mut s] (_ PageInvite) !string {
		s.generation++
		return '/_pi-roam/invite#late'
	}, s.write) or { refused_count++ }
	s.generation--
	if _ := cmd.menu() {
		assert false
	}
	fresh := bound.commands(command_origin, s.grant)!
	fresh.invite('viewer', fn [h, target] (_ PageInvite) !string {
		h.tab(target, '', [])!
		return '/_pi-roam/invite#late'
	}, s.write) or { refused_count++ }
	assert s.writes.len == 2 && refused_count == 11
	s.grant_ms = 0
	if _ := h.links(h.tab(target, '', [])!)!.commands(command_origin, s.grant) {
		assert false
	}
	println('PASS separate pending commands, refused clipboard and invitations, invalid hosts, expiry, withdrawn permission, stale role and navigation')
}

fn test_confirm_sees_one_revision_and_refuses_replay() ! {
	r, h := command_host()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	mut s := &CommandsFixture{ held: PageInviteSnapshot{ revision: 1, now: 99, rows: command_rows() } }
	cmd := h.links(h.tab(PageTarget{ kind: 'workspace', workspace: 'child' }, '', [])!)!.commands(command_origin, s.grant)!
	links := cmd.invitations('kids', s.snapshot)!
	assert !links.detail('z')!.can_revoke
	if _ := links.ask('z') {
		assert false
	}
	if _ := links.detail('b') {
		assert false
	}
	s.held = PageInviteSnapshot{ ...s.held, loaded: true, people: [
		PageLinkPerson{'1', 'Kim', true, true},
		PageLinkPerson{'2', 'Lee', true, false},
	] }
	a := links.ask('z')!
	assert a.consequences(true)! == PageConsequences{['Lee'], ['Kim']}
	assert a.consequences(false)! == PageConsequences{}
	commit := fn [mut s] (q PageRevoke) ! {
		assert q.id == 'z' && q.remove_people && q.revision == 2
		s.calls++
	}
	mut n := 0
	a.cancel()
	a.confirm(true, commit) or { n++ }
	old := links.ask('z')!
	s.held = PageInviteSnapshot{ ...s.held, revision: 2 }
	old.confirm(true, commit) or { n++ }
	b := links.ask('z')!
	b.confirm(true, commit)!
	b.confirm(true, commit) or { n++ }
	links.copy('c', fn (_ PageSubject, _ string) !string {
		assert false
		return ''
	}, s.write) or { n++ }
	links.copy('z', fn [mut s] (_ PageSubject, _ string) !string {
		s.held = PageInviteSnapshot{ ...s.held, now: 300 }
		return '/_pi-roam/invite#late'
	}, s.write) or { n++ }
	c := links.ask('z')!
	s.visible = false
	c.confirm(true, commit) or { n++ }
	assert s.calls == 1 && n == 6 && s.writes.len == 0
	println('PASS delayed people, named removals, cancellation, revision change, replay, withdrawn access and expiry during copy')
}

fn test_menu_timings() ! {
	if os.getenv('HASHISH_COMMAND_BENCH') != '1' { return }
	r, h := command_host()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	mut rows := []PageInviteRow{}
	for i in 0 .. 50 {
		rows << PageInviteRow{ id: 'row-' + i.str(), role: 'editor', expires: 100 + i }
	}
	s := &CommandsFixture{ held: PageInviteSnapshot{ revision: 1, now: 125, rows: rows } }
	cmd := h.links(h.tab(PageTarget{ kind: 'workspace', workspace: 'child' }, '', [])!)!.commands(command_origin, s.grant)!
	links := cmd.invitations('', s.snapshot)!
	for i in 0 .. 110 {
		mut timer := time.new_stopwatch()
		menu := cmd.menu()!
		t1 := timer.elapsed().nanoseconds()
		timer.restart()
		list := links.list()!
		t2 := timer.elapsed().nanoseconds()
		assert menu.invite && list.open.len == 24 && list.used.len == 26
		if i >= 10 { println('TIMING ' + t1.str() + ' ' + t2.str()) }
	}
}
