module roomplugins

// Pi agent-to-agent rules and broker. See docs/vroom/PI-LICENSE.
// Only a trusted host constructs a broker. The model does not get to
// select its identity, the effective network or the delivery adapter.
import crypto.rand as secure
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import os

const mail_denied = 'Agent action unavailable'

pub struct MailCheck {
pub:
	sender string
	target string
	verb   string
}

pub struct MailGrant {
pub:
	agent          bool
	active         bool
	approved       bool
	network        string
	enabled        bool
	target_live    bool
	target_network string
	target_private bool
	admin          bool
	name           string
	target_name    string
}

pub struct MailMessage {
pub:
	sender   string
	target   string
	author   string
	text     string
	request  string
	busy     string
}

pub fn (_ MailMessage) str() string {
	return '[private agent message]'
}

pub struct MailHost {
pub:
	authorize fn (MailCheck) MailGrant @[required]
	// Return placed only on acknowledgement, refused only when nothing
	// ran. A thrown error or any other result leaves an unknown outcome.
	deliver fn (MailMessage) !string @[required]
	answer  ?fn (string, int) !string
	stop    ?fn (string) !bool
	// Ordered, exclusive-after candidates from the trusted directory.
	candidates ?fn (string, string, int) ![]string
}

pub struct MailInbox {
pub:
	inbox    string
	explicit bool
	hidden   bool
}

@[noinit]
pub struct AgentMail {
	root    string
	sender  string
	network string
	host    MailHost @[required]
	cursor_key []u8
}

pub fn (_ AgentMail) str() string {
	return '[private agent mail]'
}

fn mail_id(text string) bool {
	return text.len in 1 .. 129 && text.bytes().all(it.is_alnum() || it in [45,46,95])
}

fn mail_call(text string) bool {
	return text.len in 1 .. 151 && text.bytes().all(it.is_alnum() || it in [45, 46, 58, 95])
}

// Only a caller already approved for this target may receive a reason.
fn mail_refusal(decision int, target string) IError {
	return match decision {
		3 { error('agent-to-agent: that is your own session') }
		4 { error('agent-to-agent: no live session ' + target + ' (archived, removed or never made)') }
		5 { error('agent-to-agent: session ' + target + ' has no Agent to agent in effect, so it takes no messages') }
		6 { error('agent-to-agent: session ' + target + ' is in another Agent to agent network than yours') }
		7 { error('agent-to-agent: session ' + target + ' takes only replies: it may be written to once it wrote to you') }
		else { error(mail_denied) }
	}
}

pub fn agent_mail(root string, sender string, network string, host MailHost) !AgentMail {
	if !mail_id(sender) || !mail_id(network) || root == '' || !os.is_dir(root) || os.is_link(root) {
		return error(mail_denied)
	}
	return AgentMail{root, sender, network, host, secure.bytes(32)!}
}

fn (m AgentMail) require(target string, verb string) !MailGrant {
	if !mail_id(target) { return error(mail_denied) }
	g := m.host.authorize(MailCheck{m.sender,target,verb})
	if !contracts.mail_caller(g.agent,g.active,g.approved,g.network == m.network,g.enabled) {
		if g.agent && g.active && g.approved {
			if g.network != m.network { return error('agent-to-agent: the Agent to agent thing these tools came from is no longer in effect for your session') }
			if !g.enabled { return error('agent-to-agent: this tool is switched off here') }
		}
		return error(mail_denied)
	}
	if !g.target_live { return mail_refusal(4, target) }
	if g.target_network != '' && !mail_id(g.target_network) {
		return error(mail_denied)
	}
	return g
}

fn mail_inbox(saved string, previous bool, hidden bool) MailInbox {
	open := contracts.mail_open(saved != '', previous, saved == 'open', hidden)
	return MailInbox{if open { 'open' } else { 'replies' }, saved != '' && previous == hidden, hidden}
}

fn mail_choice(verb string, own bool, g MailGrant, inbox MailInbox, grant bool) int {
	return contracts.mail_decision(verb == 'send', own, g.target_live, g.target_network != '',
		g.target_network == g.network, inbox.inbox == 'open', g.admin, grant)
}

pub fn (m AgentMail) inbox() !MailInbox {
	g := m.require(m.sender,'inbox')!
	current := m.read_inbox(m.sender, g.target_private) or { return error(mail_denied) }
	if m.require(m.sender,'inbox')! != g { return error(mail_denied) }
	return current
}

pub fn (m AgentMail) set_inbox(mode string) !MailInbox {
	if mode !in ['open','replies'] { return error(mail_denied) }
	g := m.require(m.sender,'set_inbox')!
	if !g.admin { return error(mail_denied) }
	write_mail_inbox(m.root, m.sender, mode, g.target_private, fn [m, g] () bool {
		check := m.require(m.sender, 'set_inbox') or { return false }
		return check == g
	}) or { return error(mail_denied) }
	return mail_inbox(mode,g.target_private,g.target_private)
}

// Reads and stops never spend a reply grant. Authorization at both
// ends of a read prevents a stale answer being released on revocation.
fn (m AgentMail) control(target string, verb string) !MailGrant {
	g := m.require(target,verb)!
	inbox := m.read_inbox(target,g.target_private) or { return error(mail_denied) }
	if m.require(target,verb)! != g { return error(mail_denied) }
	decision := mail_choice(verb, m.sender == target, g, inbox, false)
	if decision != 1 { return mail_refusal(decision, target) }
	return g
}

pub fn (m AgentMail) answer(target string, entries int) !string {
	if entries < 1 || entries > 100 { return error(mail_denied) }
	read := m.host.answer or { return error(mail_denied) }
	before := m.control(target,'answer')!
	value := read(target,entries) or { return error(mail_denied) }
	if m.control(target,'answer')! != before { return error(mail_denied) }
	return value
}

pub fn (m AgentMail) stop(target string) !bool {
	stop := m.host.stop or { return error(mail_denied) }
	m.control(target,'stop')!
	return stop(target) or { return error(mail_denied) }
}

// A matching receipt is side-effect free. A pending request is never
// resubmitted automatically. The host owns any external reconciliation.
pub fn (m AgentMail) send(target string, call string, text string, steer bool) !string {
	if !mail_call(call) || text.len > 3000000 || text.trim_space() == ''
		|| text.contains('\x00') || !utf8.validate_str(text)
		|| (text.len > 1000000 && prompt_units(text) > 1000000) { return error(mail_denied) }
	g := m.require(target,'send')!
	if target == m.sender { return mail_refusal(3, target) }
	request := 'a2a:' + m.sender + ':' + call
	if request.len > 200 { return error(mail_denied) }
	mode := if steer { 'steer' } else { 'followUp' }
	digest := model.sha([m.network,target,mode,text].join('\x00'))
	held := m.reserve(target,request,digest,g) or { return error(mail_denied) }
	if held.refusal != 0 {
		if m.require(target, 'send')! != g { return error(mail_denied) }
		return mail_refusal(held.refusal, target)
	}
	if held.known {
		m.require(target,'send')!
		return if held.outcome == 'pending' { 'unknown' } else { held.outcome }
	}
	// Never hold a database transaction across delivery. Recheck the
	// effective authority and the reserved row immediately beforehand.
	check := m.require(target,'send') or { MailGrant{} }
	if check != g || !(m.ready(target,request,g,held.reply) or { false }) {
		m.finish_mail(request,held.reply,'refused') or { return 'unknown' }
		return error(mail_denied)
	}
	result := m.host.deliver(MailMessage{m.sender,target,g.name,text,request,mode}) or { 'unknown' }
	return m.finish_mail(request,held.reply,result) or { 'unknown' }
}
