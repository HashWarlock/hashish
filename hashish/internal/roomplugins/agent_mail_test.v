module roomplugins

import hashish.internal.storage
import json2
import os
import rand
import time

struct MailReplay {
	revision string
	tests []string
	decisions []MailCase
	inboxes []InboxCase
	steps []MailStep
}

struct MailCase {
	verb string
	self bool
	live bool
	network string
	open bool
	admin bool
	grant bool
	result string
}

struct InboxCase {
	saved string
	previous bool
	hidden bool
	inbox string
	explicit bool
}

struct MailStep {
	sender string
	target string
	call string
	phase string
	steer bool
	off bool
	result string
	attempts []string
	grants []string
	receipts map[string]string
}

fn mail_root() !string {
	root := os.join_path(os.temp_dir(),'mail-test-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn mail_fixture() !MailReplay {
	f := json2.decode[MailReplay]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-agent-mail.json').to_string(),strict:true)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return f
}

fn test_decisions_and_inboxes_match_the_broker() ! {
	pin := mail_fixture()!
	for f in pin.decisions {
		g := MailGrant{network:'org',target_live:f.live,target_network:f.network,admin:f.admin}
		id := mail_choice(f.verb, f.self, g, mail_inbox('',false,!f.open), f.grant)
		assert ['','start','reply','self','gone','no-thing','other-network','replies-only'][id] == f.result
	}
	for row in pin.inboxes {
		assert mail_inbox(row.saved,row.previous,row.hidden) == MailInbox{row.inbox,row.explicit,row.hidden}
	}
	assert pin.tests.len == 18 && pin.decisions.len == 288 && pin.inboxes.len == 12
}

fn mail_access(q MailCheck) MailGrant {
	return MailGrant{
		agent:true
		active:true
		approved:true
		network:'org'
		enabled:true
		target_live:true
		target_network:'org'
		target_private:q.target == 'source'
		admin:q.verb == 'set_inbox'
		name:q.sender
	}
}

fn check_mail(root string, expected MailStep) ! {
	path := storage.private_sqlite_path(root,mail_file)!
	if !os.exists(path) {
		assert expected.grants.len == 0 && expected.receipts.len == 0
		return
	}
	mut db := storage.private_sqlite_reader(root,mail_file)!
	defer { db.close() }
	// A refused first transaction leaves an empty SQLite file. It must
	// have neither the grant table nor a committed send.
	if !mail_schema(db,false)! {
		assert expected.grants.len == 0 && expected.receipts.len == 0
		return
	}
	available := db.query("SELECT request FROM mail WHERE outcome='message' AND spent='' ORDER BY seq",[])!
	assert available.map(it[0]) == expected.grants
	mut receipts := map[string]string{}
	for row in db.query('SELECT request,outcome FROM mail',[])! { receipts[row[0]] = row[1] }
	assert receipts == expected.receipts
}

fn test_transactions_match_pi_with_a_fresh_broker_per_call() ! {
	root := mail_root()!
	defer { os.rmdir_all(root) or {} }
	pin := mail_fixture()!
	for row in pin.steps {
		attempts := chan string{cap:2}
		handler := MailHost{
			authorize:fn [row] (q MailCheck) MailGrant {
				return MailGrant{...mail_access(q), enabled: !row.off}
			}
			deliver:fn [row,attempts,root] (msg MailMessage) !string {
				if row.phase == 'before' { return 'refused' }
				assert msg.author == row.sender && msg.text == 'Synthetic review'
				assert !msg.str().contains(msg.text)
				attempts <- msg.request + ' ' + msg.busy
				if row.phase == 'remove' { forget_agent_mail(root,row.target)! }
				if row.phase == 'lost' { return error('private delivery sentinel') }
				return if row.phase == 'refuse' { 'refused' } else { 'placed' }
			}
		}
		mail := agent_mail(root,row.sender,'org',handler)!
		result := mail.send(row.target,row.call,'Synthetic review',row.steer) or { 'refused' }
		assert result == row.result, row.call
		attempts.close()
		mut actual := []string{}
		for {
			call := <-attempts or { break }
			actual << call
		}
		assert actual == row.attempts, row.call
		check_mail(root,row)!
	}
	assert pin.steps.len == 15
	mail := agent_mail(root,'source','org',MailHost{authorize:mail_access,deliver:place_mail})!
	if _ := mail.send('target','resurrect','message',false) { assert false }
	assert !os.read_file(storage.private_sqlite_path(root,mail_file)!)!.contains('Synthetic review')
	println('Matched 288 permission decisions, 12 privacy states and 15 Pi broker transitions with reopened SQLite.')
}

fn place_mail(_ MailMessage) !string { return 'placed' }

fn concurrent_reply(m AgentMail, call string) string {
	return m.send('source',call,'answer',false) or { 'refused' }
}

fn test_racing_replies_and_retired_grants() ! {
	root := mail_root()!
	defer { os.rmdir_all(root) or {} }
	host := MailHost{authorize:mail_access,deliver:place_mail}
	source := agent_mail(root,'source','org',host)!
	peer := agent_mail(root,'target','org',host)!
	assert source.send('target','one','request',false)! == 'message'
	if _ := source.send('target','one','changed',false) { assert false }
	if _ := source.send('target','one','request',true) { assert false }
	if _ := source.send('other','one','request',false) { assert false }
	mut calls := []thread string{}
	for i in 0..8 { calls << spawn concurrent_reply(peer, 'call' + i.str()) }
	results := calls.wait()
	assert results.filter(it == 'reply').len == 1
	assert results.filter(it == 'refused').len == 7
	assert source.inbox()!.inbox == 'replies'
	assert source.set_inbox('open')!.explicit
	assert peer.send('source','open','request',false)! == 'message'
	assert source.set_inbox('replies')!.explicit
	if _ := peer.send('source','closed','request',false) { assert false }
	forget_agent_mail(root,'target')!
	assert source.inbox()!.explicit
	if _ := peer.inbox() { assert false }
}

fn test_unresolved_reply_is_not_resubmitted_or_spent_again() ! {
	root := mail_root()!
	defer { os.rmdir_all(root) or {} }
	base := MailHost{authorize:mail_access,deliver:place_mail}
	source := agent_mail(root,'source','org',base)!
	source.send('target','one','request',false)!
	entered := chan int{cap:1}
	resume := chan int{cap:1}
	slow := agent_mail(root,'target','org',MailHost{
		...base
		deliver:fn [entered,resume] (_ MailMessage) !string {
			entered <- 1
			_ := <-resume
			return 'placed'
		}
	})!
	call := spawn concurrent_reply(slow,'hold')
	select {
		_ := <-entered {}
		3 * time.second { resume <- 1; assert false }
	}
	reopened := agent_mail(root,'target','org',base)!
	repeated := concurrent_reply(reopened,'hold')
	other := concurrent_reply(reopened,'other')
	resume <- 1
	completed := call.wait()
	assert repeated == 'unknown' && other == 'refused' && completed == 'reply'
	assert concurrent_reply(reopened,'hold') == 'reply'
}

fn test_send_grant_never_reads_or_stops_and_revocation_prevents_dispatch() ! {
	root := mail_root()!
	defer { os.rmdir_all(root) or {} }
	host := MailHost{
		authorize:mail_access
		deliver:place_mail
		answer:fn (target string, _ int) !string { return target }
		stop:fn (_ string) !bool { return true }
	}
	source := agent_mail(root,'source','org',host)!
	source.send('target','one','request',false)!
	assert source.answer('target',1)! == 'target'
	assert source.stop('target')!
	peer := agent_mail(root,'target','org',host)!
	if _ := peer.answer('source',1) { assert false }
	if _ := peer.stop('source') { assert false }
	mut grant := &MailLease{}
	revoked := agent_mail(root,'target','org',MailHost{
		...host
		authorize:fn [mut grant] (q MailCheck) MailGrant {
			grant.calls++
			return MailGrant{...mail_access(q),approved:grant.calls < 2}
		}
		deliver:fn (_ MailMessage) !string { return error('must not reach delivery') }
	})!
	assert concurrent_reply(revoked,'revoked') == 'refused'
	assert concurrent_reply(peer,'restored') == 'reply'
}

struct MailLease {
mut:
	calls int
}
