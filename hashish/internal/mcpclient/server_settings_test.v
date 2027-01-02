module mcpclient

import hashish.internal.durable
import hashish.internal.model
import json2
import os
import rand

struct CommandExample {
	line      string
	valid     bool
	command   string
	args      []string
	formatted string
}

struct DraftExample {
	input     TransportDraft
	kind      string
	key       string
	transport Transport
}

struct NameExample {
	transport Transport
	name      string
}

struct MakeExample {
	draft TransportDraft
	kind  string
	name  string
	line  string
}

struct SaveExample {
	transport        Transport
	alias            string
	edited_alias     ?string @[json: 'editedAlias']
	edited_transport ?TransportDraft @[json: 'editedTransport']
	kept             ?string
	fail             bool
	actions          []string
	pending          bool
}

struct EditorFixture {
	revision string
	tests    []string
	parsed   []CommandExample
	checked  []DraftExample
	names    []NameExample
	made     []MakeExample
	saves    []SaveExample
}

fn editor_fixture() !EditorFixture {
	data := $embed_file('@VMODROOT/hashish/internal/mcpclient/testdata/pi-mcp-settings.json').to_string()
	f := json2.decode[EditorFixture](data)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.tests.len == 7 && f.saves.len == 10
	return f
}

fn test_commands_drafts_and_make_state() ! {
	f := editor_fixture()!
	assert f.parsed.len == 12 && f.checked.len == 19 && f.names.len == 12 && f.made.len == 4
	for row in f.parsed {
		t := TransportDraft{kind: 'stdio', command: row.line}.checked() or {
			assert !row.valid
			continue
		}
		assert row.valid && t.command == row.command && t.args == row.args
		assert t.draft().command == row.formatted
		assert t.draft().checked()! == t
	}
	for row in f.checked {
		t := row.input.checked() or {
			assert row.kind == 'missing' && row.key == err.msg()
			continue
		}
		assert row.kind == 'ready' && row.transport == t
	}
	for row in f.names { assert row.transport.draft().suggestion()! == row.name }
	for row in f.made {
		name := row.draft.suggestion() or {
			assert row.kind == 'missing' && err.msg() == row.line
			continue
		}
		assert row.kind == 'ready' && name == row.name
	}
	for line in ["''", 'run\x00', 'x'.repeat(4097), 'run' + ' a'.repeat(257)] {
		if _ := command_words(line) { assert false }
	}
	println('PASS 12 commands, 19 transport drafts, 12 names, 4 make states and bounded inputs')
}

@[heap]
struct EditGuard {
mut:
	generation i64 = 1
	work       bool = true
	approved   bool = true
	kept       bool
	checks     int
	deny_at    int
	uses       int
}

fn sample_choices() []ServerChoice {
	mut choices := []ServerChoice{}
	for url in ['https://mcp.acme.dev/mcp', 'https://second.example.org/mcp', 'https://third.example.org/mcp'] {
		choices << ServerChoice{Peer{id: 'docs', name: 'Docs', url: url}, Transport{kind: 'http', url: url}}
	}
	worker := Peer{id: 'docs', name: 'Docs', worker: 'ext.docs', worker_digest: model.sha('worker')}
	choices << ServerChoice{worker, Transport{kind: 'stdio', command: 'server', args: ['--local'], folder: '/work'}}
	choices << ServerChoice{worker, Transport{kind: 'stdio', command: 'npx', args: ['-y','x'], folder: 'C:\\Users\\anna'}}
	return choices
}

fn settings_sample(root string, user string, mut guard EditGuard) !ServerSettings {
	target := SettingsTarget{model.sha(user), 'orders', '72451047-1223-4c22-9894-75245626b713', 'docs'}
	return server_settings(root, target, sample_choices(), SettingsPolicy{
		rights: fn [mut guard] (_ SettingsTarget) SettingsRights {
			return SettingsRights{generation: guard.generation, editor: true, create: true, kept: guard.kept}
		}
		approve: fn [mut guard] (_ SettingsTarget, _ string) bool {
			guard.checks++
			return guard.approved && guard.deny_at != guard.checks
		}
		work: fn [mut guard] (_ SettingsTarget, _ string) bool { return guard.work }
	})!
}

fn test_pinned_save_sequences() ! {
	f := editor_fixture()!
	root := os.join_path(os.temp_dir(), 'vroom-editor-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	for i, row in f.saves {
		path := os.join_path(root, i.str())
		os.mkdir(path, mode: 0o700)!
		mut guard := &EditGuard{kept: row.kept != none}
		s := settings_sample(path, 'owner', mut guard)!
		s.provision(row.alias, s.registered(row.transport)!)!
		before := s.snapshot()!
		guard.work = !row.fail
		raw := row.edited_alias or { row.alias }
		draft := row.edited_transport or { row.transport.draft() }
		change := s.save(before, raw, draft)
		mut actions := []string{}
		if change.alias { actions << 'alias' }
		if change.route { actions << 'route' }
		if change.issue == 'retry' { actions << 'refused' }
		if change.issue == 'missingUrl' { actions << 'invalid' }
		assert actions == row.actions
		assert row.pending == (row.edited_transport != none && !change.route)
		assert (change.issue != '') == (row.fail || 'invalid' in row.actions)
		after := s.snapshot()!
		assert after.row.life == before.row.life
		assert (before.row.revision != after.row.revision) == (change.alias || change.route)
		assert after.row.alias == if change.alias { draft_trim(raw) } else { row.alias }
		if change.route { assert after.choice.transport == draft.checked()! }
		else { assert after.row.route == before.row.route }
	}
	println('PASS 10 pinned save sequences including refused transport after alias and transport-only retry')
}

fn test_server_concurrency_life_rollback_and_revocation() ! {
	root := os.join_path(os.temp_dir(), 'vroom-guard-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut guard := &EditGuard{}
	one := settings_sample(root, 'owner', mut guard)!
	two := settings_sample(root, 'editor', mut guard)!
	if _ := one.snapshot() { assert false }
	choices := sample_choices()
	first := choices[0].transport.draft()
	second := choices[1].transport.draft()
	third := choices[2].transport.draft()
	local := choices[3].transport.draft()
	one.provision('reports', choices[0].key()!)!
	mut duplicate := true
	two.provision('other', choices[1].key()!) or { duplicate = false }
	assert !duplicate
	base := one.snapshot()!
	assert base.row.life != 'legacy' && base.row == two.snapshot()!.row
	// A synthetic selection opens a lease, without using the system vault.
	if _ := one.connect(fn (_ string, _ string, _ string, _ string, _ string) i64 { return 0 }) { assert false }
	one.store.select_account(one.target.principal, base.row, '', rand.uuid_v4(), fn () bool { return true })!
	lease := one.connect(fn [mut guard] (_ string, _ string, _ string, _ string, _ string) i64 {
		guard.uses++
		return 0
	})!
	defer { lease.close() }
	assert two.save(two.snapshot()!, 'reports', second) == SettingsChange{route: true}
	assert one.save(base, 'changed', third).issue == 'conflict'
	assert one.save(base, 'reports', second) == SettingsChange{}
	assert one.save(base, 'changed', first) == SettingsChange{alias: true}
	assert one.snapshot()!.choice.transport.draft() == second
	assert two.save(two.snapshot()!, 'reports', first) == SettingsChange{true, true, ''}
	assert !one.active(base)
	assert lease.refresh()!.as_map()['tools']!.as_array().len == 0
	assert guard.uses == 0
	now := one.snapshot()!
	for bad in [TransportDraft{url: 'https://other.example.org/mcp'},
		TransportDraft{...local, command: 'server --local --extra'},
		TransportDraft{...local, folder: '/elsewhere'}] {
		assert one.save(now, 'never', bad).issue == 'registration'
		assert two.snapshot()!.row == now.row
	}
	assert one.save(now, 'x'.repeat(101), second).issue == 'badAlias'
	guard.deny_at = guard.checks + 4
	assert one.save(now, 'reports', second).issue == 'retry'
	restored := one.snapshot()!
	assert restored.row.route == now.row.route && restored.row.epoch == now.row.epoch
	assert restored.row.revision != now.row.revision && restored.row.alias == now.row.alias
	guard.work = false
	assert one.save(restored, 'local', local) == SettingsChange{true, false, 'retry'}
	stored := two.snapshot()!
	assert stored.row.alias == 'local' && stored.row.route == now.row.route
	guard.work = true
	assert two.save(stored, 'local', local) == SettingsChange{route: true}
	saved := one.snapshot()!
	guard.work = false
	assert !two.active(saved)
	guard.work = true
	guard.generation++
	assert !one.active(saved) && two.save(saved, 'never', first).issue == 'conflict'
	guard.kept = true
	assert one.save(one.snapshot()!, 'never', first).issue == 'conflict'
	assert one.save(one.snapshot()!, 'new', local) == SettingsChange{alias: true}
	guard.kept = false
	assert two.save(two.snapshot()!, 'new', choices[4].transport.draft()) == SettingsChange{route: true}
	reopened := settings_sample(root, 'owner', mut guard)!
	assert reopened.snapshot()!.choice.transport.folder == 'C:\\Users\\anna'
	assert reopened.snapshot()!.row.life == base.row.life
	other := durable.McpSettingsStore{...one.store, product: 'other'}
	if _ := other.read() { assert false }
	stale := durable.McpSettingsStore{...one.store, workspace: rand.uuid_v4()}
	if _ := stale.read() { assert false }
	bytes := os.read_file(os.join_path(root, '.hashstack', 'vroom-mcp-settings.sqlite'))!
	assert !bytes.contains('acme.dev') && !bytes.contains('Users') && !bytes.contains('--local')
	println('PASS competing edits, convergence, distinct lives, A-B-A, Work, rollback, restart and private storage')
}

fn test_private_settings_tickets_registration_and_access_loss() ! {
	root := os.join_path(os.temp_dir(), 'vroom-post-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut guard := &EditGuard{}
	s := settings_sample(root, 'owner', mut guard)!
	choices := sample_choices()
	s.provision('files', choices[0].key()!)!
	duplicate := ServerChoice{Peer{...choices[3].peer, worker_digest: model.sha('different')}, choices[3].transport}
	if _ := server_settings(root, s.target, [choices[3], duplicate], s.policy) { assert false }
	host := SettingsActions{
		observe: fn (_ SettingsRequest) !ServerObservation {
			return ServerObservation{status: 'connected'}
		}
		perform: fn [mut guard] (_ SettingsRequest, _ string, current fn () bool) ! {
			assert current()
			guard.uses++
		}
	}
	if _ := s.panel('https://example.org/bad', host) { assert false }
	site := 'https://example.org'
	media := 'application/x-www-form-urlencoded'
	p := s.panel(site, host)!
	who := s.target.principal
	assert p.serve('other', 'GET', '', '', '').status == 403
	assert p.serve(who, 'GET', '', '', '').status == 200
	body := 'ticket=' + p.form.ticket + '&action=reconnect'
	for extra in ['&action=reconnect','&a%63tion=save','&principal=other','&alias=%','&alias=%00','&alias=%ff'] {
		assert p.serve(who, 'POST', site, media, body + extra).status == 403
	}
	assert p.serve(who, 'POST', site, 'text/plain', body).status == 403
	assert p.serve(who, 'POST', 'null', media, body).status == 403
	assert p.serve(who, 'POST', site, media, body).status == 200
	assert p.serve(who, 'POST', site, media, body).status == 403
	assert guard.uses == 1
	old := 'ticket=' + p.form.ticket + '&action=reconnect'
	guard.generation++
	assert p.serve(who, 'POST', site, media, old).status == 403
	assert p.serve(who, 'GET', '', '', '').status == 200
	expired := 'ticket=' + p.form.ticket + '&action=reconnect'
	mut form := p.form
	form.expires = 0
	assert p.serve(who, 'POST', site, media, expired).status == 403
	guard.generation = 0
	assert p.serve(who, 'GET', '', '', '').status == 403
	assert guard.uses == 1
	println('PASS duplicate registrations, exact origin, malformed input, ticket replay, expiry and loss of access')
}
