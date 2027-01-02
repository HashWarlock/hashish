module mcpclient

import hashish.internal.model
import json2
import os
import rand

struct SourceMake {
	name string
	by string
	at string
	route string
	accepted bool
}

struct SourceMove {
	at string
	denied bool
	archived bool
	selected string
	changed bool
	blocked bool
}

struct SourceReference {
	revision string
	tests []string
	makers []SourceMake
	moves []SourceMove
	deletion []string
}

@[heap]
struct SourceProbe {
mut:
	source SourceState
	deny string
	allowed bool = true
	rights SettingsRights = SettingsRights{generation: 1, create: true, editor: true, source: 'Cloud'}
	ordered []string
	retry bool
	checks int
	revoke_at int
}

fn source_root() !string {
	root := os.join_path(os.temp_dir(), 'managed-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn source_options() []ServerChoice {
	mut choices := []ServerChoice{}
	for url in ['https://a.example/mcp','https://b.example/mcp'] {
		choices << ServerChoice{Peer{id: 'docs', name: 'Docs', url: url}, Transport{kind: 'http', url: url}}
	}
	peer := Peer{id: 'docs', name: 'Docs', worker: 'ext.docs', worker_digest: model.sha('worker')}
	choices << ServerChoice{peer, Transport{kind: 'stdio', command: 'worker'}}
	return choices
}

fn source_keys() !map[string]string {
	choices := source_options()
	return {'a': choices[0].key()!, 'b': choices[1].key()!, 'program': choices[2].key()!, 'off':'', 'missing':''}
}

fn source_settings(root string, mut host SourceProbe) !ServerSettings {
	target := SettingsTarget{model.sha('operator'), 'orders', '72451047-1223-4c22-9894-75245626b713', 'docs'}
	return server_settings(root, target, source_options(), SettingsPolicy{
		rights: fn [mut host] (_ SettingsTarget) SettingsRights { return host.rights }
		approve: fn [mut host] (_ SettingsTarget, key string) bool {
			host.checks++
			if host.checks == host.revoke_at { host.source = SourceState{...host.source, version: 90} }
			return key != host.deny
		}
		work: fn (_ SettingsTarget, _ string) bool { return true }
		delegate: fn [mut host] (_ SettingsTarget, _ string) bool { return host.allowed }
		provider: fn [mut host] (_ SettingsTarget) SourceState { return host.source }
		gone: fn [mut host] (_ SettingsTarget, _ string) ! {
			host.ordered << 'notify'
			if host.retry { return error('Try again') }
		}
	})!
}

fn test_pinned_source_handlers() ! {
	data := $embed_file('@VMODROOT/hashish/internal/mcpclient/testdata/pi-mcp-source.json').to_string()
	f := json2.decode[SourceReference](data)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.tests.len == 3 && f.makers.len == 7 && f.moves.len == 10
	keys := source_keys()!
	root := source_root()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &SourceProbe{}
	s := source_settings(root, mut probe)!
	mut life := ''
	for item in f.makers {
		probe.source = if item.at == 'missing' { SourceState{} } else {
			SourceState{'test','cloud.plugin',keys[item.at],1,true,false}
		}
		life = s.provision_source(item.by, 'files', keys[item.route]) or { '' }
		assert (life != '') == item.accepted, item.name
		assert (s.store.inspect()!.phase == 3) == item.accepted
	}
	assert model.valid_uuid(life)
	for i, change in f.moves {
		old := s.store.read()!
		probe.source = SourceState{'test','cloud.plugin',keys[change.at],i64(i+2),change.at != 'off',change.archived}
		probe.deny = if change.denied { keys[change.at] } else { '' }
		got := s.follow_source(life)!
		stored := s.store.read()!
		assert stored.route == keys[change.selected] && stored.life == life
		assert (old.revision != stored.revision) == change.changed
		assert (got == 'refused') == change.blocked
		assert (got == 'waiting') == change.archived
		if change.at == 'off' { assert got == 'signed-out' }
	}
	probe.retry = true
	mut removed := true
	s.retire(life) or { removed = false }
	assert !removed && s.store.inspect()!.phase == 4
	assert !s.recover()! && s.follow_source(life)! == 'gone'
	probe.retry = false
	source_settings(root, mut probe)!.retire(life)!
	assert s.store.inspect()!.phase == 0
	probe.ordered << 'clear'
	s.retire(life)!
	assert probe.ordered == f.deletion
	println('PASS 7 pinned source makers, 10 address and policy changes, notification retry and idempotent deletion')
}

fn test_source_authority_and_commit_fences() ! {
	root := source_root()!
	defer { os.rmdir_all(root) or {} }
	keys := source_keys()!
	mut host := &SourceProbe{source: SourceState{'test','cloud.plugin',keys['a'],1,true,false}}
	s := source_settings(root, mut host)!
	if _ := s.prepare('other', keys['a']) { assert false }
	host.allowed = false
	if _ := s.provision_source('cloud.plugin', '', keys['a']) { assert false }
	host.allowed = true
	life := s.provision_source('cloud.plugin','files',keys['a'])!
	base := s.snapshot()!
	req := s.selection()!
	assert s.save(base, 'changed', source_options()[1].transport.draft()).issue == 'conflict'
	assert !s.signable(base, req)
	assert !s.account_allowed(base, req, 'other', 1, false)
	assert !s.account_allowed(base, req, 'cloud.plugin', 2, false)
	assert s.account_allowed(base, req, 'cloud.plugin', 1, false)
	for writer in ['source','keeper','caller'] {
		if _ := s.change(RouteChange{life,req.revision,keys['b'],writer,1}, chan int{}) { assert false }
	}
	host.rights = SettingsRights{...host.rights, source: ''}
	if _ := s.selection() { assert false }
	if _ := s.change(RouteChange{life,req.revision,keys['b'],'caller',1}, chan int{}) { assert false }
	host.rights = SettingsRights{...host.rights, source: 'Cloud'}
	host.source = SourceState{...host.source, route: keys['b'], version: 2}
	host.revoke_at = host.checks + 4
	if _ := s.follow_source(life) { assert false }
	assert host.source.version == 90
	assert s.store.read()!.route == keys['a'] && s.store.read()!.epoch == base.row.epoch
	host.source = SourceState{...host.source, maker: 'replacement'}
	assert s.follow_source(life)! == 'unavailable'
	assert !s.source_session(base, 90)
	host.source = SourceState{...host.source, maker: 'cloud.plugin'}
	assert s.follow_source(life)! == 'written'
	assert s.follow_source(rand.uuid_v4())! == 'gone'
	println('PASS fixed address and sign-in, source removal, old version, commit-time change and foreign owner')
}

fn test_source_watch_reacts_to_restore_and_stops_on_replacement() ! {
	root := source_root()!
	defer { os.rmdir_all(root) or {} }
	keys := source_keys()!
	mut host := &SourceProbe{source: SourceState{'test','cloud.plugin',keys['a'],1,true,false}}
	s := source_settings(root, mut host)!
	life := s.provision_source('cloud.plugin','files',keys['a'])!
	events := chan int{cap: 5}
	for _ in 0 .. 5 { events <- 1 }
	events.close()
	s.watch_source(life, events, fn [mut host, keys, s, life] (state string) {
		host.ordered << state
		match host.ordered.len {
			1 { host.source = SourceState{...host.source, archived: true, route: keys['b'], version: 2} }
			2 { host.source = SourceState{...host.source, archived: false}; host.deny = keys['b'] }
			3 { host.deny = keys['a'] }
			4 { s.retire(life) or { assert false } }
			else {}
		}
	})!
	assert host.ordered == ['unchanged','waiting','refused','written','notify','gone']
	assert s.store.inspect()!.life == ''
	println('PASS source events, restoration, policy relaxation without a connection and terminal watch')
}
