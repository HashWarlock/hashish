module testing

import context
import hashish.internal.model { str_field }

const mcp_ask_by = '{"kind":"plugin","plugin":"test.request-session"}'

struct SignInRoom {
	t TestThings
	worker HeldSessionRequests
	person string
	participant string
	area string
	session string
	editor string
	other string
}

fn mcp_ask_host() !Host {
	return test_server(Options{plugins:[people_plugin(PeopleConfig{
		user:'owner'
		request_forms:{mcp_sign_in_type: mcp_sign_in_form()}
	})!]})!
}

fn mcp_role(t TestThings, area string, person string, role string, ctx context.Context) ! {
	t.call('setRole', '{"workspace":' + area + ',"party":{"kind":"person","person":' + person
		+ '},"role":"' + role + '","source":' + mcp_ask_by + ',"by":' + mcp_ask_by + '}', ctx)!
}

fn mcp_room(h Host, ctx context.Context) !SignInRoom {
	t := h.things_store(ctx)!
	a := t.call('makeWorkspace', '{"workspace":"pi","kind":"test.area","name":"Release","input":{},"by":' + mcp_ask_by + '}', ctx)!
	s := t.call('makeWorkspace', '{"workspace":' + a + ',"kind":"test.session","name":"Room","input":{"shared":true},"by":' + mcp_ask_by + '}', ctx)!
	session := thing_json(s)!.str()
	p := t.call('createPerson', '{"name":"Reviewer","madeBy":' + mcp_ask_by + '}', ctx)!
	q := t.call('createPerson', '{"name":"Reader","madeBy":' + mcp_ask_by + '}', ctx)!
	mcp_role(t, a, p, 'editor', ctx)!
	mcp_role(t, a, q, 'participant', ctx)!
	worker := h.hold_session_requests('Bearer ' + h.token('worker',session)!, session, ctx)!
	return SignInRoom{t,worker,p,q,a,session,'Bearer ' + h.token('person',thing_json(p)!.str())!,
		'Bearer ' + h.token('person',thing_json(q)!.str())!}
}

@[heap]
struct SignInResolver {
	scenario string
	session string
mut:
	reads int
}

fn (mut r SignInResolver) read(session string, server string, _ context.Context) !McpServerRead {
	assert r.session == session && server == 'review'
	r.reads++
	if r.scenario == 'denied' { return error('private connection details') }
	state := match r.scenario {
		'first' { if r.reads == 1 { 'connecting' } else { 'signIn' } }
		'connected','failed' { r.scenario }
		'retry' { 'connecting' }
		else { 'signIn' }
	}
	place := if r.scenario == 'place' { 'owner' } else { session }
	return McpServerRead{place,state,r.scenario == 'sourced',r.scenario == 'retry'}
}

fn test_mcp_worker_matches_pinned_ask_and_empty_answer() ! {
	ctx := context.background()
	h := mcp_ask_host()!
	defer { h.close() or {} }
	f := mcp_room(h, ctx)!
	trace := thing_args($embed_file('@VMODROOT/hashish/internal/mcpclient/testdata/pi-mcp-sign-in.json').to_string())!
	assert str_field(trace,'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	asks := trace['asks']!.as_array()
	assert asks.len == 8
	for i, sample in asks {
		row := sample.as_map()
		mode := str_field(row,'scenario')
		mut probe := &SignInResolver{scenario:mode,session:f.session}
		ask := McpSignInAsk{'review','Check the release.',(i+1).str(),'2','review'}
		raw := f.worker.ask_mcp_sign_in(ask, probe.read, ctx) or {
			assert row['raised']!.int() == 0 && !err.msg().contains('private'), mode
			continue
		}
		assert row['raised']!.int() == 1 && probe.reads == row['waited']!.int() + 1, mode
		receipt := thing_args(raw)!
		assert receipt.len == 2 && str_field(receipt,'status') == 'open'
		id := str_field(receipt,'request')
		held := h.hold_request(f.editor,id,ctx)!
		place := if str_field(row,'held') == 'session' { f.session } else { 'owner' }
		assert held.may_sign_in(id, 'review', place, ctx)!
		assert !held.may_sign_in(id, 'review', 'elsewhere', ctx)!
		assert !held.may_sign_in(id, 'other', place, ctx)!
		page := thing_args(held.call('read','{}',ctx)!)!
		assert str_field(page,'workspace') == f.session
		assert str_field(page,'atLeast') == 'editor' && page['eligible']!.int() == 1
		assert str_field(page,'description') == 'Sign in to MCP server review'
		assert f.t.request_inbox(f.other,'count','{}',ctx)! == '0'
		assert f.t.request_inbox(f.editor,'count','{}',ctx)! == '1'
		if _ := held.call('answer','{"answer":{"code":"no"}}',ctx) { assert false }
		held.reply_sign_in(id,'review',place,true,ctx)!
		assert !held.may_sign_in(id,'review',place,ctx)!
		if _ := held.reply_sign_in(id,'review',place,true,ctx) { assert false }
		status := thing_args(f.worker.call('read','{"request":"' + id + '"}',ctx)!)!
		assert str_field(status,'status') == 'resolved' && 'why' !in status && 'input' !in status
		assert probe.read(f.session,'review',ctx)!.status == 'signIn'
	}
	println('PASS eight Pi agent asks, first connection, empty answers, independent status and inbox privacy')
}

fn test_mcp_editor_demotion_and_recovery() ! {
	ctx := context.background()
	h := mcp_ask_host()!
	defer { h.close() or {} }
	f := mcp_room(h,ctx)!
	mut probe := &SignInResolver{session:f.session}
	ask := McpSignInAsk{'review','Check the release.','1','2','review'}
	for reason in ['', 'a'.repeat(4001)] {
		if _ := f.worker.ask_mcp_sign_in(McpSignInAsk{...ask,why:reason},probe.read,ctx) { assert false }
	}
	assert probe.reads == 0
	mut retry := &SignInResolver{session:f.session,scenario:'retry'}
	if _ := f.worker.ask_mcp_sign_in(ask,retry.read,ctx) { assert false }
	assert retry.reads == 1
	if _ := f.worker.call('raise','{"type":"pi.mcp.sign-in","input":{"server":"other","workspace":"pi"},"why":"any","invocation":"1","origin":{"conversation":"2","toolCall":"review"}}',ctx) {
		assert false
	}
	raw := f.worker.ask_mcp_sign_in(ask,probe.read,ctx)!
	id := str_field(thing_args(raw)!,'request')
	assert f.worker.ask_mcp_sign_in(ask,probe.read,ctx)! == raw
	held := h.hold_request(f.editor,id,ctx)!
	assert held.may_sign_in(id,'review',f.session,ctx)!
	mcp_role(f.t,f.area,f.person,'participant',ctx)!
	assert !held.may_sign_in(id,'review',f.session,ctx)!
	if _ := held.call('answer','{"answer":{}}',ctx) { assert false }
	if _ := held.call('decline','{}',ctx) { assert false }
	mcp_role(f.t,f.area,f.participant,'editor',ctx)!
	if _ := h.hold_request(f.other,id,ctx) { assert false }
	mcp_role(f.t,f.area,f.person,'editor',ctx)!
	held.reply_sign_in(id,'review',f.session,false,ctx)!
	status := thing_args(f.worker.call('read','{"request":"' + id + '"}',ctx)!)!
	assert str_field(status,'status') == 'declined'
	println('PASS editor removal, frozen audience, regrant, duplicate receipt, decline and raw raise refusal')
}
