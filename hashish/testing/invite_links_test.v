module testing

import context
import sync
import hashish.internal.chord
import hashish.internal.roomregistry
import hashish.internal.model { encode, field, render, sha, str_field }
import json2
import os
import time

@[heap]
struct InviteClock {
mut:
	now         i64 = 100
	step        i64
	unavailable bool
	rotation    u8 = 17
}

fn link_server(mut clock InviteClock) !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:       'Ann'
			workspaces: ['family', 'club', 'other', 'shop', 'room', 'home', 'notes', 'team']
			parents:    {
				'shop':  'family'
				'room':  'family'
				'notes': 'family'
			}
			now:        fn [mut clock] () i64 {
				start := clock.now
				clock.now += clock.step
				return start
			}
			invite_key: fn [clock] () ![]u8 {
				if clock.unavailable { return error('Fake keyring unavailable') }
				return []u8{len: 32, init: clock.rotation}
			}
		})!]
	})!
}

fn link_identity(host Host, person string) !string {
	return 'Bearer ' + host.token('person', person)!
}

fn link_state(host Host) !chord.Snapshot {
	return chord.read(host.instance.tree.dirs.state, record_scope, directory_object)!
}

fn link_request(t TestThings, method string, args map[string]json2.Any) !map[string]json2.Any {
	return thing_args(t.call(method, encode(args), context.background())!)!
}

fn test_invite_recovery_requires_a_current_manager_and_preserves_pending_person() ! {
	mut clock := &InviteClock{}
	first := link_server(mut clock)!
	defer { first.close() or {} }
	ctx := context.background()
	t := first.things_store(ctx)!
	owner := t.owner(ctx)!.person
	admin := link_identity(first, owner)!
	offer := t.invite(admin, 'family', InviteOffer{ role: 'editor', note: 'Reviewer' }, ctx)!
	link := offer.url.all_after('#')
	assert offer.url.starts_with(invite_path + offer.invite + '.')
	old := link_state(first)!
	assert !encode(json2.Any(old.docs)).contains(link.all_after('.'))
	assert t.invite_link(admin, 'family', offer.invite, ctx)! == offer.url
	clock.unavailable = true
	if _ := t.invite_link(admin, 'family', offer.invite, ctx) {
		assert false
	}
	if _ := t.invite(admin, 'family', InviteOffer{ role: 'viewer' }, ctx) {
		assert false
	}
	clock.unavailable = false
	clock.rotation++
	if _ := t.invite_link(admin, 'family', offer.invite, ctx) {
		assert false
	}
	clock.rotation--
	assert link_state(first)!.revision == old.revision
	asked := link_request(t, 'redeemInvite', {
		'link': json2.Any(link)
	})!
	assert str_field(asked, 'kind') == 'asks' && str_field(asked, 'note') == 'Reviewer'
	assert link_state(first)!.revision == old.revision
	person := link_request(t, 'redeemInvite', {
		'link': json2.Any(link)
		'name': 'Kim'
	})!
	assert str_field(person, 'kind') == 'made'
	kim := str_field(person, 'person')
	assert t.invite_link(admin, 'family', offer.invite, ctx)! == ''
	first.crash()!
	next := first.restart()!
	defer { next.close() or {} }
	reopened := next.things_store(ctx)!
	if _ := reopened.invite_link(admin, 'family', offer.invite, ctx) {
		assert false
	}
	retry := link_request(reopened, 'redeemInvite', {
		'link': json2.Any(link)
		'name': 'Different'
	})!
	assert retry == person
	assert str_field(link_request(reopened, 'spendInvite', {
		'link':   json2.Any(link)
		'person': kim
	})!, 'kind') == 'spent'
	assert str_field(link_request(reopened, 'spendInvite', {
		'link':   json2.Any(link)
		'person': kim
	})!, 'kind') == 'lost'
	reader := link_identity(next, kim)!
	assert reopened.role_at(reader, 'notes', ctx)!.role == 'editor'
	reopened.revoke_invite(link_identity(next, owner)!, 'family', offer.invite, true, ctx)!
	if _ := next.authenticate(reader) {
		assert false
	}
	assert reopened.read('persons', '{}', ctx)!.len == 1
	println('Invites | key loss and rotation, hash-only storage, pending sign-in recovery, single spend and token withdrawal passed')
}

fn test_sign_in_bound_and_expiring_link() ! {
	mut clock := &InviteClock{}
	host := link_server(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	admin := link_identity(host, t.owner(ctx)!.person)!
	user := t.person('Kim', ['other'], 'viewer', ctx)!.person
	token := link_identity(host, user)!
	issued := t.invite(admin, 'family', InviteOffer{ role: 'viewer', expires: 100 }, ctx)!
	link := issued.url.all_after('#')
	if _ := t.invite_link(token, 'family', issued.invite, ctx) {
		assert false
	}
	if _ := t.revoke_invite(token, 'family', issued.invite, true, ctx) {
		assert false
	}
	version := link_state(host)!.revision
	clock.now = 199
	clock.step = 1
	if _ := t.join_invite(token, link, ctx) {
		assert false
	}
	assert link_state(host)!.revision == version
	clock.step = 0
	assert str_field(thing_args(t.join_invite(token, link, ctx)!)!, 'reason') == 'expired'
	assert t.role_at(token, 'family', ctx)!.role == 'none'
	assert link_state(host)!.revision == version
	forever := t.invite(admin, 'family', InviteOffer{ role: 'viewer', unlimited: true }, ctx)!
	link2 := forever.url.all_after('#')
	assert str_field(thing_args(t.join_invite(token, link2, ctx)!)!, 'kind') == 'joined'
	assert t.role_at(token, 'family', ctx)!.role == 'viewer'
	t.revoke_invite(admin, 'family', forever.invite, true, ctx)!
	assert t.role_at(token, 'family', ctx)!.role == 'none'
	assert t.role_at(token, 'other', ctx)!.role == 'viewer'
	println('Invites | signed-in identity, expiry under the writer lock and preservation of existing users passed')
}

struct LinkCases {
	revision string
	traces   []LinkTrace
}

struct LinkTrace {
	title  string
	minted []string
	steps  []LinkStep
	facts  []string
	ended  []string
}

struct LinkStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

struct LinkReplay {
	host Host
mut:
	store TestThings
	held  ?HeldWorkspace
	ids   map[string]string
	links map[string]string
}

fn (r &LinkReplay) map_ids(raw string) string {
	mut value := raw
	for k, id in r.ids {
		value = value.replace(k, id)
	}
	return value
}

fn (mut r LinkReplay) execute_link(step LinkStep, ctx context.Context) !string {
	method := step.method
	mut args := thing_args(r.map_ids(step.args))!
	if method in ['editedGroup', 'forgetSecret'] {
		// Inject the same structural change directly into the private
		// Chord store. The next API call has to validate it from disk.
		snap := link_state(r.host)!
		mut put := map[string]json2.Any{}
		mut remove := []string{}
		if method == 'editedGroup' {
			key := 'group/' + str_field(args, 'group')
			mut row := snap.docs[key]!.as_map().clone()
			at := str_field(args, 'workspace')
			if at == '' {
				remove << key
			} else {
				row['managedBy'] = json2.Any({
					'kind':      json2.Any('workspace')
					'workspace': at
				})
				put[key] = json2.Any(row)
			}
		} else {
			key := 'invite/' + str_field(args, 'invite')
			mut row := snap.docs[key]!.as_map().clone()
			row['copyable'] = false
			put[key] = json2.Any(row)
		}
		chord.commit(r.host.instance.tree.dirs.state, record_scope, directory_object,
			snap.revision, 'fixture-edit-' + snap.revision.str(), sha(step.args), put, remove)!
		return 'null'
	}
	actor := str_field(args, 'actor')
	args.delete('actor')
	if method == 'hold' {
		r.held = r.host.hold_workspace(link_identity(r.host, actor)!, str_field(args, 'workspace'), ctx)!
		return 'null'
	}
	if method == 'reload' {
		r.host.reload_people(ctx)!
		if _ := r.store.owner(ctx) { return error('Stale store survived reload') }
		r.store = r.host.things_store(ctx)!
		return 'null'
	}
	if held := r.held {
		if method in ['createInvite', 'offerRole'] {
			assert held.actor.id == actor && held.at == str_field(args, 'workspace')
			if method == 'offerRole' {
				held.set_role(str_field(args, 'person'), str_field(args, 'role'), '', ctx)!
				return 'null'
			}
			issued := held.invite(InviteOffer{ role: str_field(args, 'role'), note: str_field(args, 'note') }, ctx)!
			r.links[issued.invite] = issued.url.all_after('#')
			return json2.encode(issued.invite)
		}
	}
	if method == 'syncPluginPeople' {
		source := json2.decode[RosterScope](encode(field(args, 'source')), strict: true)!
		roster := r.store.connect_roster(source, ctx)!
		members := json2.decode[[]RosterPerson](encode(field(args, 'members')), strict: true)!
		return json2.encode(roster.sync_people(members, '', ctx)!)
	}
	if method == 'removePerson' {
		r.store.remove_person(link_identity(r.host, actor)!, str_field(args, 'person'), ctx)!
		return 'null'
	}
	if 'worker' in args {
		assert method == 'revokeInvite' && actor == ''
		token := 'Bearer ' + r.host.token('worker', str_field(args, 'worker'))!
		r.store.revoke_invite(token, str_field(args, 'workspace'), str_field(args, 'invite'),
			field(args, 'removePeople') == json2.Any(true), ctx)!
		return 'null'
	}
	if 'link' in args {
		id := str_field(args, 'link')
		args['link'] = if id == 'invalid' {
			'invalid'
		} else {
			r.links[id] or { return error('Reference to unissued link') }
		}
	}
	raw := if actor == '' {
		if method == 'machineOwner' { return json2.encode(r.store.owner(ctx)!) }
		r.store.call(method, encode(args), ctx)!
	} else {
		r.store.people_call(link_identity(r.host, actor)!, method, encode(args), ctx)!
	}
	if method == 'createInvite' {
		row := thing_args(raw)!
		id := str_field(row, 'invite')
		secret := str_field(row, 'link')
		if !secret.starts_with(id + '.') || secret.len != 101 {
			return error('Invalid invitation shape')
		}
		r.links[id] = secret
		return json2.encode(id)
	}
	if method == 'inviteLink' && raw != 'null' {
		id := str_field(args, 'invite')
		if thing_json(raw)!.str() != r.links[id] { return error('Different link returned') }
		return json2.encode(id)
	}
	return raw
}

fn link_facts(host Host) ![]string {
	mut facts := []string{}
	for key, data in link_state(host)!.docs {
		row := data.as_map()
		mut items := [key.all_before('/')]
		match items[0] {
			'person' {
				items << [str_field(row, 'person'), str_field(row, 'name'),
					thing_key(field(row, 'madeBy'), false)!]
			}
			'enrollment' {
				items << [str_field(row, 'plugin'), str_field(row, 'provider'),
					str_field(row, 'scope'), str_field(row, 'subject'), str_field(row, 'person')]
			}
			'thing' {
				items << [str_field(row, 'thing'), str_field(row, 'workspace'), str_field(row, 'kind'),
					str_field(row, 'name')]
			}
			'archive', 'removed' { items << str_field(row, 'workspace') }
			'group' {
				by := field(row, 'managedBy').as_map()
				kind := str_field(by, 'kind')
				mgr := if kind == 'people' {
					'people'
				} else if kind == 'workspace' {
					'workspace/' + str_field(by, 'workspace')
				} else {
					thing_key(field(row, 'managedBy'), false)!
				}
				items << [str_field(row, 'group'), str_field(row, 'name'), mgr]
			}
			'role' {
				items << [str_field(row, 'at'), thing_key(field(row, 'party'), true)!,
					str_field(row, 'role'), thing_key(field(row, 'source'), false)!,
					thing_key(field(row, 'by'), false)!]
			}
			'member' {
				items << [str_field(row, 'group'), str_field(row, 'person'),
					thing_key(field(row, 'source'), false)!]
			}
			'invite' {
				items << [str_field(row, 'invite'), str_field(row, 'workspace'),
					str_field(row, 'role'), str_field(row, 'group'), str_field(row, 'note'),
					thing_key(field(row, 'by'), false)!, people_time(field(row, 'used'))!.str(),
					str_field(row, 'pending'), str_field(row, 'target')]
			}
			'machine', 'archiveClock' { continue }
			else { return error('Unexpected record in invitation replay') }
		}
		facts << json2.encode(items)
	}
	facts.sort()
	return facts
}

@[heap]
struct LinkSignOuts {
mut:
	people []string
}

fn run_link_trace(trace LinkTrace) ! {
	mut clock := &InviteClock{}
	host := link_server(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	mut r := LinkReplay{ host: host, store: t }
	r.ids[trace.minted[0]] = t.owner(ctx)!.person
	mut signins := map[string]string{}
	for n, step in trace.steps {
		label := '${trace.title} / ${n} / ${step.method}'
		if step.method == 'clock' {
			clock.now = people_time(field(thing_args(step.args)!, 'now'))!
			continue
		}
		version := link_state(host)!.revision
		answer := r.execute_link(step, ctx) or {
			if !step.refused { return error(label + ' unexpected refusal') }
			assert link_state(host)!.revision == version
			continue
		}
		assert !step.refused, label
		if r.ids.len < step.minted {
			id := if step.method == 'syncPluginPeople' {
				enrolled := json2.decode[[]Enrolled](answer, strict: true)!
				enrolled.last().person
			} else if step.method == 'redeemInvite' {
				str_field(thing_args(answer)!, 'person')
			} else {
				thing_json(answer)!.str()
			}
			assert directory_id(id) && id !in r.ids.values(), label
			r.ids[trace.minted[r.ids.len]] = id
			if step.method in ['createPerson', 'redeemInvite', 'syncPluginPeople'] {
				signins[id] = link_identity(host, id)!
			}
		}
		assert r.ids.len == step.minted, label
		expected := r.map_ids(step.answer)
		assert render(thing_json(answer)!, .canonical) == render(thing_json(expected)!, .canonical), label
		if step.method == 'redeemInvite' && str_field(thing_args(answer)!, 'kind') in [
			'asks',
			'refused',
		] {
			// Only a still-usable link into an archived workspace is cleared.
			gone := str_field(thing_args(answer)!, 'reason') == 'gone'
			assert link_state(host)!.revision == version + int(gone), label
		}
	}
	assert r.ids.len == trace.minted.len
	// Pi collects every committed sign-out in a separate outbox. Drain
	// the corresponding V jobs before comparing the remaining facts.
	mut observed := &LinkSignOuts{}
	jobs := r.store.removed_jobs()!
	step := removed_step('sessions', fn [mut observed] (people []string, _ context.Context) ! {
		observed.people << people
	})!
	jobs.reload('pi.things', 0, [step])!
	pending := jobs.runs(ctx)!
	for _ in 0 .. pending {
		delivered := jobs.step(ctx)!
		assert delivered, trace.title
	}
	assert jobs.runs(ctx)! == 0
	mut expected := trace.facts.map(r.map_ids(it))
	expected.sort()
	assert link_facts(host)! == expected, trace.title
	mut ended := []string{}
	for id, header in signins {
		if _ := host.authenticate(header) { continue }
		ended << id
	}
	mut wanted := trace.ended.map(r.ids[it])
	ended.sort()
	wanted.sort()
	observed.people.sort()
	assert observed.people == wanted, trace.title
	assert ended == wanted, trace.title
}

fn test_original_link_traces() ! {
	ref := json2.decode[LinkCases]($embed_file('testdata/pi-invite-links.json').to_string(),
		strict: true
	)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut actions := 0
	mut facts := 0
	for trace in ref.traces {
		run_link_trace(trace) or { return error(trace.title + ' / ' + err.msg()) }
		actions += trace.steps.len
		facts += trace.facts.len
	}
	assert ref.traces.len == 43 && actions == 419 && facts == 286
	println('Invites | 43 original tests, 419 steps and 286 final records matched')
}

fn spend_once(t TestThings, raw string, mut gate sync.WaitGroup) string {
	gate.wait()
	reply := t.call('spendInvite', raw, context.background()) or { return 'error' }
	row := thing_args(reply) or { return 'error' }
	return str_field(row, 'kind')
}

fn test_concurrent_completion_crash_rollback_and_one_way_links() ! {
	h := test_server(Options{ plugins: [people_plugin(PeopleConfig{ user: 'Ann' })!] })!
	defer { h.close() or {} }
	ctx := context.background()
	t := h.things_store(ctx)!
	admin := link_identity(h, t.owner(ctx)!.person)!
	path := t.invite(admin, 'pi', InviteOffer{ role: 'viewer' }, ctx)!
	assert t.invite_link(admin, 'pi', path.invite, ctx)! == ''
	link := path.url.all_after('#')
	made := link_request(t, 'redeemInvite', {
		'link': json2.Any(link)
		'name': 'Sam'
	})!
	who := str_field(made, 'person')
	raw := encode({
		'link':   json2.Any(link)
		'person': who
	})
	mut gate := sync.new_waitgroup()
	gate.add(1)
	mut contenders := []thread string{}
	version := link_state(h)!.revision
	for _ in 0 .. 8 { contenders << spawn spend_once(t, raw, mut gate) }
	gate.done()
	outcomes := contenders.wait()
	assert outcomes.filter(it == 'spent').len == 1 && outcomes.filter(it == 'lost').len == 7
	assert link_state(h)!.revision == version + 1
	assert str_field(link_request(t, 'redeemInvite', {
		'link': json2.Any(link)
	})!, 'reason') == 'invalid'
	println('Invites | eight concurrent completions, one spend, seven losses and one durable revision')
}

fn test_removed_source_retracts_leftover_members_but_keeps_unrelated_roles() ! {
	mut clock := &InviteClock{}
	host := link_server(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	admin := link_identity(host, t.owner(ctx)!.person)!
	group := t.call('makeWorkspaceGroup', '{"workspace":"family","name":"Team"}', ctx)!
	group_id := thing_json(group)!.str()
	source := json2.Any({
		'kind':   json2.Any('plugin')
		'plugin': 'test.staff'
	})
	issued := link_request(t, 'createInvite', {
		'workspace': json2.Any('family')
		'role':      'viewer'
		'by':        source
		'group':     group_id
	})!
	claim := link_request(t, 'redeemInvite', {
		'link': field(issued, 'link')
		'name': 'Kim'
	})!
	kim := str_field(claim, 'person')
	key := link_identity(host, kim)!
	t.revoke_invite(admin, 'family', str_field(issued, 'invite'), false, ctx)!
	assert t.role_at(key, 'family', ctx)!.role == 'viewer'
	by := json2.Any({
		'kind': json2.Any('manual')
	})
	t.call('setRole', encode({
		'workspace': json2.Any('family')
		'party':     directory_party(kim)
		'role':      'editor'
		'source':    by
		'by':        by
	}), ctx)!
	assert t.read('groupsOf', encode({
		'person': json2.Any(kim)
	}), ctx)!.len == 1
	t.call('deleteEverythingFrom', encode({
		'source': source
	}), ctx)!
	assert t.role_at(key, 'family', ctx)!.role == 'editor'
	assert t.read('groupsOf', encode({
		'person': json2.Any(kim)
	}), ctx)!.len == 0
	if _ := t.call('deleteEverythingFrom', '{"source":{"kind":"manual"}}', ctx) {
		assert false
	}
	println('Invites | provider cleanup retracted a retained membership and preserved a later manual grant')
}

fn test_link_timings() ! {
	if os.getenv('HASHISH_LINK_BENCH') != '1' { return }
	mut clock := &InviteClock{}
	host := link_server(mut clock)!
	defer { host.close() or {} }
	ctx := context.background()
	t := host.things_store(ctx)!
	admin := link_identity(host, t.owner(ctx)!.person)!
	link := t.invite(admin, 'family', InviteOffer{ role: 'viewer', unlimited: true }, ctx)!.url.all_after('#')
	for i in 0 .. 50 {
		link_request(t, 'redeemInvite', {
			'link': json2.Any(link)
			'name': 'Reader ' + i.str()
		})!
	}
	mut checks := []i64{}
	mut cycles := []i64{}
	for i in 0 .. 35 {
		mut watch := time.new_stopwatch()
		response := link_request(t, 'redeemInvite', {
			'link': json2.Any(link)
		})!
		read_us := watch.elapsed().microseconds()
		assert str_field(response, 'kind') == 'asks'
		watch.restart()
		ticket := t.invite(admin, 'family', InviteOffer{ role: 'viewer' }, ctx)!
		fragment := ticket.url.all_after('#')
		join := link_request(t, 'redeemInvite', {
			'link': json2.Any(fragment)
			'name': 'One use'
		})!
		reply := link_request(t, 'spendInvite', {
			'link':   json2.Any(fragment)
			'person': field(join, 'person')
		})!
		t.revoke_invite(admin, 'family', ticket.invite, true, ctx)!
		total_us := watch.elapsed().microseconds()
		assert str_field(reply, 'kind') == 'spent'
		assert t.read('persons', '{}', ctx)!.len == 51
		if i >= 5 {
			checks << read_us
			cycles << total_us
		}
	}
	println('51 people | check us ' + checks.str())
	println('51 people | cycle us ' + cycles.str())
}

@[heap]
struct PageTestClipboard {
mut:
	written []string
}

// Drive actual subject-bound clipboard callbacks against the signed
// directory, including a new redemption after the last UI read.
fn test_signed_page_invitations_and_revision_fence() ! {
	mut clock := &InviteClock{}
	h := link_server(mut clock)!
	defer { h.close() or {} }
	ctx := context.background()
	t := h.things_store(ctx)!
	owner := link_identity(h, t.owner(ctx)!.person)!
	w := h.hold_workspace(owner, 'family', ctx)!
	a := w.page_invites(ctx)!
	s := a.subject('')
	r := roomregistry.open(s.principal, s.product, s.room, .page_apps, fn (_ roomregistry.Check) roomregistry.Grant {
		return roomregistry.Grant{true, true, true, 1, time.now().unix_milli() + 60000}
	})!
	defer { r.close() or {} }
	r.register(roomregistry.Owner{ plugin: 'lab' }, [roomregistry.Item{ key: 'lab.app', reference: 'local' }])!
	host := r.page_host(fn (_ roomregistry.PageTarget) roomregistry.PageRead {
		return roomregistry.PageRead{ state: 'ready', version: 1, rows: [roomregistry.PageRow{ workspace: 'family', app: 'lab.app' }] }
	})!
	defer { host.close() or {} }
	frame := host.page('/w/family?app=lab.app', '', false)!
	ceiling := roomregistry.PageCommandGrant{ visible: true, share: true, generation: 1, expires_ms: time.now().unix_milli() + 60000, public_state: 'ready' }
	cmd := host.links(frame)!.commands('https://pi.test', fn [a, ceiling] (sub roomregistry.PageSubject) roomregistry.PageCommandGrant {
		return a.authorize(sub, ceiling)
	})!
	invites := cmd.invitations('', a.read)!
	assert invites.list()!.open.len == 0
	mut clip := &PageTestClipboard{}
	write := fn [mut clip] (value string) ! { clip.written << value }
	cmd.invite('participant', a.issue, write)!
	first := invites.list()!
	assert first.open.len == 1 && first.open[0].role == 'participant'
	row := first.open[0]
	assert row.expires == clock.now + 86400000 && row.uses == 0
	assert row.creator == 'Ann'
	id := row.id
	invites.copy(id, a.fetch, write)!
	assert clip.written.len == 2 && clip.written[0] == clip.written[1] && clip.written[0].starts_with('https://pi.test' + invite_path)
	fragment := clip.written[0].all_after('#')
	assert !encode(json2.Any(link_state(h)!.docs)).contains(fragment.all_after('.'))
	other := h.hold_workspace(link_identity(h, t.owner(ctx)!.person)!, 'family', ctx)!.page_invites(ctx)!
	if _ := other.fetch(s, id) {
		assert false
	}
	if _ := a.fetch(a.subject('wrong'), id) {
		assert false
	}
	// Simulate a join between user confirmation and acquisition of the
	// write lock. Exercise the write fence even without the adapter's check.
	before := invites.ask(id)!
	mut denied := false
	before.confirm(true, fn [t, w, ctx, fragment] (q roomregistry.PageRevoke) ! {
		assert !q.remove_people
		linked := link_request(t, 'redeemInvite', {
			'link': json2.Any(fragment)
			'name': 'Kim'
		})!
		assert str_field(linked, 'kind') == 'made'
		t.people_as(w.actor, 'revokeInvite', encode({
			'workspace':    json2.Any(w.at)
			'invite':       q.id
			'removePeople': q.remove_people
			'revision':     q.revision
		}), ctx)!
	}) or { denied = true }
	assert denied
	people := invites.detail(id)!.people
	assert people.len == 1 && people[0].name == 'Kim' && people[0].goes
	reader := link_identity(h, people[0].id)!
	k := h.hold_workspace(reader, 'family', ctx)!.page_invites(ctx)!
	restricted := k.authorize(k.subject(''), ceiling)
	assert restricted.visible && !restricted.share
	assert !k.authorize(s, ceiling).visible
	assert !a.authorize(s, roomregistry.PageCommandGrant{ ...ceiling, share: false }).share
	if _ := k.read(k.subject(''), id) {
		assert false
	}
	if _ := k.issue(roomregistry.PageInvite{ subject: k.subject(''), role: 'viewer', expires_ms: 86400000 }) {
		assert false
	}
	h.reload_people(ctx)!
	assert invites.ask(id)!.consequences(true)!.leave == ['Kim']
	invites.ask(id)!.confirm(true, a.revoke)!
	assert invites.list()!.open.len == 0
	assert h.authenticate(reader) == none
	assert !k.authorize(k.subject(''), ceiling).visible
	if _ := a.fetch(s, id) {
		assert false
	}
	cmd.invite('admin', a.issue, write)!
	once := invites.list()!.open[0]
	assert once.role == 'admin' && once.uses == 1
	invites.ask(once.id)!.confirm(false, a.revoke)!
	assert invites.list()!.open.len == 0
	println('PASS signed workspace issue, copy, actor isolation, concurrent join, fresh consent, reload, retirement and Admin limit')
}
