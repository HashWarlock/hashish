module roomplugins

import hashish.internal.storage
import hashish.internal.model
import json2
import os
import rand
import time

fn net_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-network-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn test_mail_settings_are_separate_from_switches_and_escape_network_names() ! {
	settings := ToolSettings{present: true, disabled: ['send']}
	private := MailSettings{MailInbox{'replies', false, true}, false}
	panel := mail_panel('demo', settings, false, true, private)!
	assert panel.count('data-switch=') == 5 && panel.count(' disabled') == 5
	assert panel.contains('Its default while Private') && !panel.contains('data-a2a-inbox-pick')
	assert !mail_panel('demo', settings, true, false, none)!.contains('data-a2a-inbox')
	assert mail_panel('demo', settings, false, true, none)!.contains('data-things-not-available')
	open := mail_panel('demo', settings, false, true, MailSettings{...private, editable: true})!
	assert open.contains('data-a2a-inbox-pick') && open.contains('data-pick-option="replies"')
	if _ := mail_panel('bad"key', settings, false, true, private) { assert false }
	assert mail_share(true, true, true, 'Home') == '' && mail_share(true, false, false, '') == ''
	assert !mail_share(false, true, false, 'Secret').contains('Secret')
	assert mail_share(true, true, false, '<img>').contains('&lt;img&gt;')
	assert mail_share(true, false, false, 'Home').contains('through the agents of the sessions here')
}

struct StoreStep {
	op      string
	request string
	session string
	from    string
	to      string
	after   string
	limit   int
	inbox   string
	hidden  bool
	value   string
	known   string
	grant   string
	flag    bool
	senders []string
}

struct StoreRun {
	label      string
	operations []StoreStep
}

struct StoreCases {
	revision  string
	sequences []StoreRun
}

fn stored_mail(root string, statement string, id string) !string {
	if !os.exists(storage.private_sqlite_path(root, mail_file)!) { return '' }
	mut db := storage.private_sqlite_reader(root, mail_file)!
	defer { db.close() }
	rows := db.query(statement, [id])!
	if rows.len == 0 { return '' }
	assert rows.len == 1
	return rows[0][0]
}

fn replay_store(root string, steps []StoreStep) ! {
	host := directory([], [])
	mut replies := map[string]string{}
	for s in steps {
		match s.op {
			'setInbox' {
				write_mail_inbox(root, s.session, s.inbox, s.hidden, fn () bool { return true })!
			}
			'inboxOf' {
				row := stored_mail(root, "SELECT mode || hidden FROM mail_sessions WHERE session=? AND mode!='removed'",
					model.sha(s.session))!
				assert row == if s.value == '' { '' } else { s.value + int(s.flag).str() }
			}
			'started', 'replied' {
				mail := agent_mail(root, s.from, 'team', host)!
				// The store's caller has already decided message vs reply.
				// Force this pass through the corresponding grant branch.
				g := MailGrant{...net_grant(MailCheck{s.from, s.to, 'send'}), admin: s.op == 'started',
					target_network: 'outside'}
				held := mail.reserve(s.to, s.request, 'digest', g)!
				if s.op == 'started' {
					actual := if held.known { held.outcome } else { mail.finish_mail(s.request, false, 'placed')! }
					assert actual == s.value
				} else if held.known {
					assert s.value == 'known' && s.known == held.outcome
				} else if held.reply {
					assert s.value == 'spent'
					assert stored_mail(root, 'SELECT request FROM mail WHERE spent=?', s.request)! == s.grant
					replies[s.request] = s.from
				} else {
					assert s.value == 'none' && held.refusal == 6
				}
			}
			'placed', 'unreplied' {
				mail := agent_mail(root, replies[s.request], 'team', host)!
				if s.op == 'placed' {
					assert mail.finish_mail(s.request, true, 'placed')! == 'reply'
				} else {
					assert stored_mail(root, 'SELECT request FROM mail WHERE spent=?', s.request)! == s.grant
					assert mail.finish_mail(s.request, true, 'refused')! == 'refused'
				}
			}
			'sent' {
				assert stored_mail(root, 'SELECT outcome FROM mail WHERE request=?', s.request)! == s.value
			}
			'owes', 'owedTo' {
				mail := agent_mail(root, s.to, 'team', host)!
				if s.op == 'owes' {
					ids := mail.owed('', 51)!
					assert (s.from in ids) == s.flag
				} else {
					assert mail.owed(s.after, s.limit)! == s.senders
				}
			}
			'forget' { forget_agent_mail(root, s.session)! }
			else { assert false, s.op }
		}
	}
}

fn test_pinned_store_reopens_between_all_operations() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-agent-mail-store.json').to_string()
	oracle := json2.decode[StoreCases](raw, strict: true)!
	assert oracle.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert oracle.sequences.len == 6
	mut total := 0
	for run in oracle.sequences {
		root := net_root()!
		defer { os.rmdir_all(root) or {} }
		replay_store(root, run.operations)!
		total += run.operations.len
	}
	assert total == 47
}

fn net_grant(q MailCheck) MailGrant {
	return MailGrant{
		agent: true
		active: true
		approved: true
		enabled: true
		network: 'team'
		target_live: q.target != 'gone'
		target_network: if q.target.starts_with('cross') { 'other' } else { 'team' }
		target_private: q.target.starts_with('private')
		admin: q.target == 'cross'
		target_name: 'Name ' + q.target
		name: q.sender
	}
}

fn net_deliver(_ MailMessage) !string {
	return 'placed'
}

fn mail_tools(root string, role string, agent bool, main bool) !ToolFamily {
	scope := ToolScope{model.sha('worker'), 'billing', '38ab09a4-a3b4-4d2a-a345-2448f6884b40',
		mail_family, 'team', agent}
	return tool_family(root, scope, ToolHost{
		authorize: fn [role, main] (_ ToolCheck) ToolAccess {
			return ToolAccess{role: role, approved: true, live: true, main: main, nearest: 'team'}
		}
	})!
}

fn test_main_only_tools_require_admin_changes_and_recheck_switches() ! {
	root := net_root()!
	defer { os.rmdir_all(root) or {} }
	admin := mail_tools(root, 'admin', false, false)!
	editor := mail_tools(root, 'editor', false, false)!
	if _ := editor.make([], ToolLimits{}) { assert false }
	admin.make([], ToolLimits{})!
	if _ := editor.switch_tool('send', false) { assert false }
	if _ := admin.offer() { assert false }
	if _ := mail_tools(root, 'admin', true, false)!.offer() { assert false }
	worker := mail_tools(root, 'viewer', true, true)!
	held := worker.offer()!
	assert mail_send_tool in held.tools()
	if _ := held.mail_switch('send', false) { assert false }
	manager := mail_tools(root, 'admin', true, true)!.offer()!
	manager.mail_switch('send', false)!
	if _ := held.check(mail_send_tool) { assert false }
	admin.switch_tool('manage', false)!
	assert worker.offer()!.tools() == ['answer', 'stop', 'list'].map(mail_prefix + it)
	if _ := manager.mail_switch('send', true) { assert false }
	admin.remove()!
	admin.make([], ToolLimits{})!
	if _ := held.check(mail_send_tool) { assert false }
	assert worker.offer()!.check(mail_send_tool)!.present
}

fn test_network_watch_drops_stale_events_on_override_failure_move_and_close() ! {
	mut observer := MailWatch{}
	outer := MailNetwork{'first', 'top', false}
	inner := MailNetwork{'second', 'here', false}
	enabled := ToolSettings{present: true}
	first := observer.follow(true, true, [outer])!
	assert observer.follow(true, true, [outer])! == first
	assert observer.show(first, enabled)
	next := observer.follow(true, true, [outer, inner])!
	assert !observer.show(first, enabled) && observer.show(next, enabled)
	assert !observer.show(next, ToolSettings{present: true, disabled: ['send', 'answer', 'stop']})
	if _ := observer.follow(true, false, []) { assert false }
	assert !observer.show(next, enabled) && observer.current().network.thing == ''
	fresh := observer.follow(true, true, [outer, inner])!
	assert fresh != next && observer.show(fresh, enabled) && !observer.show(next, enabled)
	assert observer.follow(true, true, [outer, MailNetwork{...inner, hidden: true}])!.network == outer
	moved := observer.follow(true, true, [MailNetwork{...outer, place: 'moved'}])!
	assert !observer.show(first, enabled) && observer.show(moved, enabled)
	if _ := observer.follow(false, true, [outer]) { assert false }
	assert !observer.show(moved, enabled)
	observer.close()
	if _ := observer.follow(true, true, [outer]) { assert false }
}

fn test_network_follower_releases_subscriptions_and_recovers_after_failure() ! {
	mut f := MailFollower{}
	log := chan string{cap: 20}
	hold := fn [log] (ref MailReference) !fn () {
		name := ref.network.thing
		log <- 'start ' + name
		if name == 'broken' { return error('unreachable') }
		return fn [name, log] () { log <- 'stop ' + name }
	}
	outer := MailNetwork{'outer', 'top', false}
	inner := MailNetwork{'inner', 'below', false}
	first := f.update(true, true, [outer], hold)!
	assert f.update(true, true, [outer], hold)! == first && log.len == 1
	second := f.update(true, true, [outer, inner], hold)!
	assert !f.current(first) && f.current(second)
	if _ := f.update(true, false, [], hold) { assert false }
	assert !f.current(second)
	if _ := f.update(true, true, [MailNetwork{'broken', 'top', false}], hold) { assert false }
	fresh := f.update(true, true, [outer], hold)!
	assert f.current(fresh) && !f.current(first)
	f.close()
	f.close()
	assert !f.current(fresh)
	assert log.len == 7
	for expected in ['start outer', 'stop outer', 'start inner', 'stop inner',
		'start broken', 'start outer', 'stop outer'] {
		value := <-log
		assert value == expected
	}
}

fn directory(network []string, admin []string) MailHost {
	return MailHost{
		authorize: net_grant
		deliver: net_deliver
		candidates: fn [network, admin] (pass string, after string, limit int) ![]string {
			assert limit >= 2 && limit <= 51
			all := if pass == 'network' { network } else { admin }
			ids := all.filter(it > after)
			return ids[..if ids.len < limit { ids.len } else { limit }].clone()
		}
	}
}

fn test_pages_budget_includes_hidden_candidates_and_cursor_cannot_change_scope() ! {
	root := net_root()!
	defer { os.rmdir_all(root) or {} }
	mut ids := []string{}
	for i in 0 .. 50 { ids << 'private-${i:03}' }
	host := directory(ids, ['cross'])
	broker := agent_mail(root, 'caller', 'team', host)!
	one := broker.list('')!
	assert one.sessions.len == 0 && one.next.len == 316
	assert !one.next.contains(ids.last()) && !one.next.contains(ids.last().bytes().hex())
	two := broker.list(one.next)!
	assert two.sessions == [MailSession{'cross', 'Name cross', 'start', 'admin'}] && two.next == ''
	ids << 'visible'
	another := agent_mail(root, 'caller', 'team', directory(ids, ['cross']))!
	partial := another.list('')!
	assert partial.sessions.len == 0 && partial.next.len == one.next.len
	assert another.list(partial.next)!.sessions.map(it.session) == ['visible', 'cross']
	if _ := another.list(one.next) { assert false }
	replaced := if one.next[0] == `a` { 'b' } else { 'a' }
	for cursor in ['{}', 'invalid', one.next[1..], replaced + one.next[1..], 'f'.repeat(318)] {
		if _ := broker.list(cursor) { assert false }
	}
	for bad in [['z', 'a'], ['a', 'a'], ['../p'], ['a'.repeat(129)]] {
		unordered := agent_mail(root, 'caller', 'team', directory(bad, []))!
		if _ := unordered.list('') { assert false }
	}
}

fn test_network_reply_order_revocation_and_spend_across_pages() ! {
	root := net_root()!
	defer { os.rmdir_all(root) or {} }
	host := directory(['caller', 'cross', 'gone', 'private', 'public'], ['cross', 'cross-no', 'public'])
	broker := agent_mail(root, 'caller', 'team', host)!
	if _ := broker.send('private', 'denied', 'no grant', false) { assert false }
	assert broker.list('')!.sessions.map(it.session) == ['public', 'cross']
	for i in 0 .. 51 {
		sender := agent_mail(root, 'private-${i:03}', 'team', host)!
		sender.send('caller', 't1:c1', 'Please review', false)!
	}
	for name in ['private', 'public', 'private-000'] {
		source := agent_mail(root, name, 'team', host)!
		source.send('caller', 'two', 'Second', false)!
	}
	start := time.now()
	page := broker.list('')!
	assert page.sessions.len == 44
	assert page.sessions[..2].map(it.session) == ['public', 'cross']
	assert page.sessions[..2].map(it.by) == ['network', 'admin']
	assert page.sessions[2..].all(it.may == 'reply' && it.by == '')
	assert page.sessions.last().session == 'private-040'
	assert broker.send('private-041', 'one', 'Answer', false)! == 'reply'
	rest := broker.list(page.next)!
	assert rest.next == '' && rest.sessions.len == 9 && rest.sessions[0].session == 'private-042'
	println('Discovery, two pages and one receipted send in ${time.since(start).microseconds()} us')
	no_send := agent_mail(root, 'caller', 'team', MailHost{
		...host
		authorize: fn (q MailCheck) MailGrant {
			return MailGrant{...net_grant(q), enabled: q.verb != 'send'}
		}
	})!
	assert no_send.list('')!.sessions == page.sessions[..2]
	forget_agent_mail(root, 'caller')!
	if _ := broker.list('') { assert false }
}

struct MailChanges {
mut:
	checks int
}

fn test_page_identity_roles_and_target_access_are_live() ! {
	root := net_root()!
	defer { os.rmdir_all(root) or {} }
	for subject in ['caller', 'public'] {
		mut state := &MailChanges{}
		broker := agent_mail(root, 'caller', 'team', MailHost{
			...directory(['public'], [])
			authorize: fn [mut state, subject] (q MailCheck) MailGrant {
				if q.verb == 'list' && q.target == subject {
					state.checks++
					if state.checks > 1 { return MailGrant{} }
				}
				return net_grant(q)
			}
		})!
		if _ := broker.list('') { assert false }
	}
}

fn test_reply_does_not_grant_discovery_or_disclose_revoked_names() ! {
	root := net_root()!
	defer { os.rmdir_all(root) or {} }
	directory_host := directory(['private'], [])
	private := agent_mail(root, 'private', 'team', directory_host)!
	private.send('caller', 'first', 'Please check', false)!
	for denied in ['send', 'list'] {
		scoped := agent_mail(root, 'caller', 'team', MailHost{
			...directory_host
			authorize: fn [denied] (q MailCheck) MailGrant {
				return MailGrant{...net_grant(q), approved: q.verb != denied || q.target != 'private'}
			}
		})!
		assert scoped.list('')!.sessions.len == 0
	}
	allowed := agent_mail(root, 'caller', 'team', directory_host)!
	assert allowed.list('')!.sessions == [MailSession{'private', 'Name private', 'reply', ''}]
	assert allowed.send('private', 'one', 'Acknowledged', false)! == 'reply'
	assert allowed.list('')!.sessions.len == 0
}

fn test_mail_card_keeps_message_text_out_of_logs_and_unapproved_previews() ! {
	body := json2.Any({'message': json2.Any('  Review this change\nRestricted details')})
	current := mail_card(mail_send_tool, false, body, true)!
	assert current.description == 'Review this change'
	assert !current.str().contains('Review')
	assert mail_card(mail_send_tool, false, body, false)!.description == ''
	if _ := mail_card('unknown', false, body, true) { assert false }
}

fn test_settings_roles_privacy_and_failed_commit() ! {
	root := net_root()!
	defer { os.rmdir_all(root) or {} }
	for party in ['person', 'worker', 'server', 'unknown'] {
		for role in ['admin', 'editor', 'participant', 'viewer', 'unknown'] {
			bind := fn [party, role] (_ string) MailAccess {
				return MailAccess{party, role, true, true, false}
			}
			read := party in ['person', 'worker'] && role != 'unknown'
			write := read && (role == 'admin' || (role == 'editor' && party == 'person'))
			if state := mail_settings(root, 'billing', '', bind) {
				assert read && state.editable == write
			} else { assert !read }
			if got := mail_settings(root, 'billing', 'open', bind) {
				assert write || party == 'server'
				assert got.value.inbox == 'open'
			} else { assert !write && party != 'server' }
		}
	}
	mut count := &MailChanges{}
	change := fn [mut count] (_ string) MailAccess {
		count.checks++
		return MailAccess{'person', if count.checks == 1 { 'editor' } else { 'viewer' }, true, true, false}
	}
	if _ := mail_settings(root, 'billing', 'replies', change) { assert false }
	assert mail_settings(root, 'billing', '', change)!.value == MailInbox{'open', true, false}
	worker := agent_mail(root, 'billing', 'team', directory([], []))!
	assert worker.inbox()! == MailInbox{'open', true, false}
	hidden := fn (_ string) MailAccess { return MailAccess{'worker', 'editor', true, true, true} }
	assert mail_settings(root, 'billing', '', hidden)!.value == MailInbox{'replies', false, true}
	forget_agent_mail(root, 'billing')!
	if _ := mail_settings(root, 'billing', '', change) { assert false }
}

fn test_message_limits_receivers_and_sql_plans() ! {
	root := net_root()!
	defer { os.rmdir_all(root) or {} }
	broker := agent_mail(root, 'caller', 'team', MailHost{
		...directory([], [])
		answer: fn (_ string, n int) !string { return n.str() }
	})!
	assert broker.answer('public', 100)! == '100'
	if _ := broker.answer('public', 101) { assert false }
	assert broker.send('public', 't1:c1', '🎵'.repeat(500000), true)! == 'message'
	if _ := broker.send('public', 'two', '🎵'.repeat(500001), false) { assert false }
	if _ := broker.send('public', 'bad\x00', 'message', false) { assert false }
	if _ := broker.send('public', 'a'.repeat(151), 'message', false) { assert false }
	assert mail_receiver(true, 'm', 's', [mail_send_tool]) == ''
	assert mail_receiver(false, 'm', 'm', [mail_send_tool]) == ''
	assert mail_receiver(true, 'm', 'm', [mail_send_tool]).contains(mail_send_tool)
	mut db := storage.private_sqlite_reader(root, mail_file)!
	defer { db.close() }
	for sql in [mail_owed_sql, mail_grant_sql] {
		plan := db.query('EXPLAIN QUERY PLAN ' + sql, if sql == mail_owed_sql {
			['public', '', '51']
		} else { ['public', 'caller'] })!
		assert plan.str().contains('mail_pair') && !plan.str().contains('TEMP B-TREE')
	}
}
