module roomplugins

import hashish.internal.model
import json2
import os
import time

struct ResolutionRow {
	input        string
	host         string
	reply        string
	inaccessible bool
	status       string
	origin       string
	request      string
	artifact     string
	args         []string
}

struct ResolutionFixture {
	revision string
	cases    []ResolutionRow
}

fn resolution_scope(request string, host string) RemoteScope {
	return RemoteScope{
		principal:    'sha256:' + 'a'.repeat(64)
		product:      'inventory'
		room:         '00000000-0000-0000-0000-000000000001'
		request:      request
		roam_version: host
	}
}

fn resolution_authority(_ RemoteScope) RemoteGrant {
	return RemoteGrant{
		member:     true
		approved:   true
		active:     true
		generation: 2
		expires_ms: time.now().unix_milli() + 60000
		allow:      ['npm:billing', 'npm:@team/billing', 'git:forge.test/team/*']
	}
}

fn test_pinned_remote_candidates_enter_installed_planner() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-remote-sources.json').to_string()
	ref := json2.decode[ResolutionFixture](data, strict: true)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.cases.len == 51
	mut passed := 0
	for row in ref.cases {
		calls := chan bool{cap: 2}
		lookup := fn [row, calls] (q RemoteQuery) !string {
			assert q.origin == row.origin
			mut args := []string{}
			if q.npm_name != '' {
				args = ['npm', 'view', '--json', '--', q.npm_name + '@' + q.want, 'name', 'version',
					'peerDependencies']
			} else {
				args = ['git', 'ls-remote', '--', q.url]
				args << q.refs
			}
			assert args == row.args, row.input
			calls <- true
			if row.inaccessible { return error('secret credential cannot be read') }
			return row.reply
		}
		result := resolve_remote(resolution_scope(row.input, row.host), resolution_authority, lookup) or {
			status := match err.msg() {
				remote_invalid { 'invalid' }
				remote_ambiguous { 'ambiguous' }
				remote_missing { 'missing' }
				remote_incompatible { 'incompatible' }
				remote_unavailable { 'failed' }
				else { 'unexpected' }
			}
			assert status == row.status, row.input
			assert calls.len == int(row.args.len > 0)
			continue
		}
		assert row.status == 'ok', row.input
		assert calls.len == int(row.args.len > 0)
		assert result.origin == row.origin && result.request == row.request
		assert model.encode(result.artifact) == model.encode(model.parse_json(row.artifact)!), row.input
		declaration := model.encode({
			'app': json2.Any([result.declaration()])
		})
		sources := source_declarations(declaration)!
		picked := sources.effective(result.origin)
		assert picked.admitted && picked.layer == 1
		assert picked.pin.request == result.request
		assert picked.pin.artifact == model.render(result.artifact, .canonical)
		passed++
	}
	assert passed == 28
}

fn test_remote_approval_before_lookup_and_on_publication() ! {
	for fault in ['member', 'active', 'approved', 'expired', 'rules', 'malformed', 'generation'] {
		for before in [true, false] {
			if before && fault == 'generation' { continue }
			reads := chan bool{cap: 2}
			authorize := fn [reads, before, fault] (s RemoteScope) RemoteGrant {
				assert s.request == 'npm:billing'
				g := resolution_authority(s)
				if !before && reads.len == 0 { return g }
				return match fault {
					'member' { RemoteGrant{ ...g, member: false } }
					'active' { RemoteGrant{ ...g, active: false } }
					'approved' { RemoteGrant{ ...g, approved: false } }
					'expired' { RemoteGrant{ ...g, expires_ms: 1 } }
					'rules' { RemoteGrant{ ...g, allow: [] } }
					'malformed' { RemoteGrant{ ...g, allow: ['npm:billing', 'malformed'] } }
					else { RemoteGrant{ ...g, generation: 3 } }
				}
			}
			scope := resolution_scope('npm:billing@latest', '1.12.5')
			mut denied := false
			resolve_remote(scope, authorize, fn [reads] (_ RemoteQuery) !string {
				reads <- true
				return '{"name":"billing","version":"1.0.0"}'
			}) or {
				assert err.msg() == remote_denied
				denied = true
			}
			assert denied && reads.len == int(!before), fault
		}
	}
}

fn test_remote_untrusted_data_and_credential_isolation() ! {
	for source in ['git:https://token@forge.test/team/app',
		'git:https://user:password@forge.test/team/app', 'git:https://forge.test/team/app?auth=secret',
		'git:forge.test/team/app@../bad', 'git:forge.test/team/../../bin', 'npm:billing@--registry',
		'npm:billing@^1;echo', 'npm:other@1.2.3', 'git:other.test/team/a@' + 'f'.repeat(40)] {
		mut refused := false
		resolve_remote(resolution_scope(source, '1.12.5'), resolution_authority, fn (_ RemoteQuery) !string {
			panic('disallowed source reached the transport')
		}) or {
			assert err.msg() in [remote_denied, remote_invalid]
			refused = true
		}
		assert refused, source
	}
	for reply in ['{"name":"billing","name":"billing","version":"1.2.3"}',
		'{"name":"billing","version":"1.0.0","peerDependencies":"unsafe"}',
		'{"name":"billing","version":"1.2.3"} private details', 'x'.repeat(16777217)] {
		if _ := resolve_remote(resolution_scope('npm:billing', '1.12.5'), resolution_authority, fn [reply] (_ RemoteQuery) !string {
			return reply
		}) {
			assert false
		}
	}
	for reply in ['bad\tHEAD\n', 'a'.repeat(40) + '\tHEAD\n' + 'b'.repeat(40) + '\tHEAD\n'] {
		if _ := resolve_remote(resolution_scope('git:forge.test/team/app', '1.12.5'), resolution_authority,
			fn [reply] (_ RemoteQuery) !string { return reply }) {
			assert false
		}
	}
}

fn test_remote_choice_cost() ! {
	if os.getenv('HASHISH_REMOTE_SOURCE_BENCH') != '1' { return }
	mut offers := []string{}
	for i in 0 .. 64 { offers << '{"name":"billing","version":"1.0.${i}"}' }
	payload := '[' + offers.join(',') + ']'
	mut times := []i64{}
	for i in 0 .. 33 {
		now := time.new_stopwatch()
		candidate := resolve_remote(resolution_scope('npm:billing@^1.0.0', '1.12.5'), resolution_authority,
			fn [payload] (_ RemoteQuery) !string { return payload })!
		ns := now.elapsed().nanoseconds()
		assert candidate.version == '1.0.63'
		if i >= 3 { times << ns }
	}
	println(json2.encode(times))
}
