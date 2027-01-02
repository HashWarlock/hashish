module mcpclient

import hashish.internal.durable
import hashish.internal.model
import json2

fn test_mcp_oauth_challenge_reference_and_replacement_order() ! {
	f := model.parse_json($embed_file('@VMODROOT/hashish/internal/mcpclient/testdata/pi-mcp-oauth.json').to_string())!.as_map()
	assert f['revision']!.str() == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := f['challengeCases']!.as_array()
	assert cases.len == 6
	for sample in cases {
		row := sample.as_map()
		header := row['header']!.str()
		got := bearer_challenge(if header == '' { []string{} } else { [header] })!
		assert got == BearerChallenge{row['metadata']!.str(), row['scope']!.str()}
	}
	mut cache := &ChallengeList{}
	for i in 0 .. 65 { cache.remember(i.str(), BearerChallenge{'https://example.com/rm','read'}) }
	assert cache.order.len == 64 && cache.values.len == 64
	assert f['probes']!.as_array().len == 3
	for probe in f['probes']!.as_array() {
		row := probe.as_map()
		hint := cache.get(row['index']!.str()) or { BearerChallenge{} }
		assert hint.scope == row['scope']!.str()
	}
	cache.remember('1', BearerChallenge{'', 'changed'})
	cache.remember('65', BearerChallenge{})
	assert cache.order.len == 64 && cache.values.len == 64
	assert (cache.get('1') or { return error('missing replacement') }).scope == 'changed'
	if _ := cache.get('2') { assert false }
	cache.forget('1')
	if _ := cache.get('1') { assert false }
	println('PASS six pinned challenges, 65 servers, newest replacement, eviction and removal')
}

fn test_mcp_oauth_challenges_do_not_extend_approved_destinations() ! {
	for header in ['Basic', 'DPoP', 'Bearer scope="a", Scope="b"', 'Bearer scope=read',
		'Bearer scope="unclosed', 'Bearer scope="one",', 'Bearer scope="a"\r\nX: b',
		'Bearer scope="a"next="b"', 'Bearer ' + 'x'.repeat(4096)] {
		if _ := bearer_challenge([header]) { assert false }
	}
	if _ := bearer_challenge(['Bearer', 'Bearer']) { assert false }
	p := OAuthProvider{metadata:'https://example.org/rm', scope:'read'}
	assert !p.accepts(BearerChallenge{'https://example.org/elsewhere', 'read'})
	assert !p.accepts(BearerChallenge{p.metadata, 'read write'})
	assert p.accepts(BearerChallenge{p.metadata, 'read'})
	assert p.accepts(BearerChallenge{})
	println('PASS ambiguous challenge, unapproved discovery target and scope expansion refused')
}

fn test_mcp_oauth_provider_requires_exact_routes_and_same_cleartext_listener() ! {
	origin := 'http://127.0.0.1:8010'
	peer := Peer{id: 'sample', name: 'test', url: origin + '/mcp', allow_loopback: true}
	p := OAuthProvider{origin + '/meta',origin,origin + '/authorize',origin + '/register',origin + '/token','read'}
	p.check(peer)!
	assert p.issuer_document() == origin + '/.well-known/oauth-authorization-server'
	assert !p.allowed(peer.url, origin + '/other', true)
	assert !p.allowed(peer.url, p.registration, false)
	for route in ['http://127.0.0.1:9020/token', 'http://example.org/token','https://guest@example.org/token',
		'https://example.org/token?next=1', origin + '/a/../token', origin + '/register', peer.url] {
		next := OAuthProvider{...p, token: route}
		if _ := next.check(peer) { assert false }
	}
	for issuer in ['', 'x', 'https://', 'https://bad://authority', origin + '/', 'http://127.0.0.1:8080'] {
		if _ := (OAuthProvider{...p, issuer: issuer}).check(peer) { assert false }
	}
	cross := OAuthProvider{...p, issuer: 'https://accounts.example.org/main'}
	cross.check(peer)!
	assert cross.issuer_document() == 'https://accounts.example.org/.well-known/oauth-authorization-server/main'
	assert cross.scope_id() != p.scope_id()
	println('PASS exact destinations, issuer path, loopback consent and credential scope')
}

fn test_mcp_oauth_registration_binds_the_only_redirect() ! {
	redirect := 'https://vroom.example.org/callback'
	text := '{"client_id":"public","token_endpoint_auth_method":"none","redirect_uris":["' + redirect + '"]}'
	assert register_client(OAuthReply{201,durable.mcp_file_object(text)!},redirect)! == 'public'
	for bad in [text.replace('public','a|b'), text.replace('none','client_secret_basic'), text.replace('public',''),
		text.replace(redirect,'https://elsewhere.example.org/callback'), text.replace('"]','","more"]'),
		text.replace('{"client_id"','{"client_secret":"private","client_id"')] {
		if _ := register_client(OAuthReply{201,durable.mcp_file_object(bad)!},redirect) { assert false }
	}
	if _ := register_client(OAuthReply{400,durable.mcp_file_object(text)!},redirect) { assert false }
	if _ := durable.mcp_file_object('{"issuer":"active","issuer":"other"}') { assert false }
	println('PASS exact client registration, public-only credentials and duplicate member refusal')
}

fn test_mcp_oauth_token_validation_and_rotating_refresh() ! {
	text := '{"access_token":"synthetic","token_type":"Bearer","expires_in":60}'
	first := returned_tokens(durable.mcp_file_object(text)!, 'public', '', '', 500)!
	assert first.access == 'synthetic' && first.expires == 560 && first.refresh == ''
	keep := returned_tokens(durable.mcp_file_object(text)!, 'public', 'previous', '', 501)!
	assert keep.refresh == 'public|previous'
	change := text.replace('60}', '60,"refresh_token":"new|value"}')
	next := returned_tokens(durable.mcp_file_object(change)!, 'public', 'previous', '', 502)!
	assert next.refresh == 'public|new|value'
	for bad in [text.replace('Bearer','other'),text.replace('synthetic',''),text.replace('60','-1'),
		text.replace('60','true'),text.replace('60','"60"'),text.replace('60','0'),
		text.replace('60}', '60,"error":"invalid_grant"}'),text.replace('60}', '60,"scope":"additional"}'),
		text.replace('60}', '60,"refresh_token":false}')] {
		if _ := returned_tokens(durable.mcp_file_object(bad)!, 'public', 'previous', '', 501) { assert false }
	}
	assert !listed({'items':json2.Any([json2.Any('one'), json2.Any(false)])}, 'items','one')
	println('PASS token deadlines, omitted refresh, rotation and malformed credentials')
}
