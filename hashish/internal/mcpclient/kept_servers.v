module mcpclient

// Pi pi-file.ts, device placement and keeper updates (MIT, docs/vroom/PI-LICENSE).
// Files select immutable host registrations. No file can grant authority,
// supply an executable or set a worker's actual working directory.
import hashish.internal.contracts
import hashish.internal.durable

fn kept_device(folder string, windows bool, ready bool) int {
	local := folder != '' && (folder.starts_with('/') != windows)
	return contracts.mcp_keeper_device(folder != '', local, ready)
}

fn (s ServerSettings) keeper_current(rights SettingsRights, generation i64) bool {
	return contracts.mcp_keeper_current(s.writer(rights, 2), rights.generation > 0 && s.rights() == rights,
		generation, s.policy.file(s.target))
}

fn (s ServerSettings) kept_key(transport Transport) !string {
	for key, choice in s.choices {
		if choice.transport == transport { return key }
	}
	return error(refused)
}

// Supply the durable product entry's life. Use the empty life only for
// a new entry. A lost server document requires explicit host recovery.
pub fn (s ServerSettings) follow_kept(files KeptFiles, life string, device_ready bool) !KeptReport {
	rights := s.rights()
	generation := files.generation
	if !s.keeper_current(rights, generation) { return error(refused) }
	report := files.report(s.target.server)
	if report.kind in ['refused', 'hold'] { return KeptReport{...report, life: life} }
	_, entry := files.resolve_entry(s.target.server)
	remove := entry.kind in ['disabled', 'absent']
	mut key := ''
	if !remove {
		if entry.kind != 'server' { return error(refused) }
		windows := $if windows { true } $else { false }
		match kept_device(entry.transport.folder, windows, device_ready) {
			0 { return KeptReport{...report, kind: 'refused', reason: 'platform', life: life} }
			1 { return KeptReport{...report, kind: 'waiting', reason: 'device', life: life} }
			else {}
		}
		key = s.kept_key(entry.transport) or {
			return KeptReport{...report, kind: 'refused', reason: 'unregistered', life: life}
		}
	}
	row := s.store.inspect()!
	if row.source != '' { return error(refused) }
	retire := remove && s.policy.delegate(s.target, 'retire')
	action := contracts.mcp_keeper_action(row.phase, life != '', row.life == life, remove, rights.create, retire)
	match action {
		1 { return report }
		3 {
			if !s.admitted(key) || !s.keeper_current(rights, generation) { return error(refused) }
			outcome := s.change(RouteChange{life, row.revision, key, 'keeper', generation}, chan int{})!
			if outcome == 'gone' { return KeptReport{...report, kind: 'missing', life: life} }
			if outcome == 'unchanged' && !s.keeper_current(rights, generation) { return error(refused) }
			return KeptReport{...report, kind: outcome, life: life}
		}
		5 { return KeptReport{...report, kind: 'missing', life: life} }
		2, 4 {}
		else { return error(refused) }
	}
	id := s.line_key()
	s.policy.lines.enter(id, chan int{})!
	defer { s.policy.lines.leave(id) }
	if action == 2 {
		next := s.store.step(durable.McpSelection{}, .make, s.target.server, key, false,
			fn [s, rights, generation, key] () bool {
				return s.admitted(key) && s.keeper_current(rights, generation)
			}) or { return error(refused) }
		return KeptReport{...report, kind: 'created', life: next.life}
	}
	s.store.step(row, .retire, '', '', false, fn [s, rights, generation] () bool {
		return s.policy.delegate(s.target, 'retire') && s.keeper_current(rights, generation)
	}) or { return error(refused) }
	s.retire_account(row)
	return KeptReport{...report, kind: 'removed'}
}
