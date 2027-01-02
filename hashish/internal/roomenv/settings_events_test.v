module roomenv

import json2

struct WatchSuite {
	revision string
	watches  []WatchReplay
	stamps   []StampReplay
	signals  []SignalReplay
}

struct StampReplay {
	a    SampleStamp
	b    SampleStamp
	same bool
}

struct SampleStamp {
	kind    string
	size    i64
	mtime_ms i64 @[json: 'mtimeMs']
	hash    string
	entries []string
}

struct SignalReplay {
	steps []SignalStep
	lines int
	ends  []string
}

struct SignalStep {
	kind  string
	chunk string
	lines int
	ends  int
}

struct WatchReplay {
	index   int
	steps   []WatchInput
	events  []WatchResult
	reads   int
	timers  int
	helpers int
	stopped []string
}

struct WatchInput {
	op         string
	kind       string
	path       string
	name       string
	names      []string
	index      int
	values     map[string]string
	stamps     map[string]string
	files      []string
	folders    []string
	links      map[string]string
	missing    []string
	failing    []string
	individual bool
}

struct WatchResult {
	kind    string
	name    string
	present bool
	text    string
}

fn watch_suite() !WatchSuite {
	raw := $embed_file('@VMODROOT/hashish/internal/roomenv/testdata/pi-settings-events.json').to_string()
	data := json2.decode[WatchSuite](raw, strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return data
}

fn (s SampleStamp) stamp() SettingsStamp {
	return SettingsStamp{s.kind, s.size, s.mtime_ms, s.hash, s.entries}
}

fn (r WatchInput) scan() SettingsScan {
	mut stamps := map[string]SettingsStamp{}
	for path, text in r.stamps {
		if text != '' { stamps[path] = SettingsStamp{kind: 'file', hash: text} }
	}
	return SettingsScan{r.files, r.folders, r.links, r.missing, r.failing, stamps, r.individual}
}

fn test_pinned_registry_lifecycle_and_stamps() ! {
	data := watch_suite()!
	assert data.stamps.len == 5 && data.signals.len == 6
	for row in data.stamps {
		assert (row.a.stamp() == row.b.stamp()) == row.same
	}
	for replay in data.signals {
		mut signal := registry_signals(25)!
		mut lines, ends := 0, 0
		for step in replay.steps {
			match step.kind {
				'output' { lines += signal.output(step.chunk) }
				'stop' { signal.stop() }
				'timeout' {
					assert !signal.timeout(60024)
					if signal.timeout(60025) { ends++ }
				}
				'end' { if signal.finish() { ends++ } }
				else { assert false }
			}
			assert step.lines == lines && step.ends == ends
		}
		assert lines == replay.lines && ends == replay.ends.len
	}
	mut s := registry_signals(0)!
	assert s.output(' \r\n\t\n') == 0
	assert s.output('rea') == 0 && s.output('dy\n') == 1
	assert !s.timeout(60000) && s.finish() && !s.finish()
	assert s.output('changed\n') == 0
	assert registry_signals(-1) == none
}

fn trace_allowed(_ string, name string) bool {
	return name.starts_with('ROOM_')
}

fn replay_settings(row WatchReplay) ! {
	mut f := settings_followers(trace_allowed)
	serial, _ := f.register('test.reader', [])!
	mut events := []WatchResult{}
	mut ends := []string{}
	mut helpers := []i64{}
	mut request := SettingsRequest{}
	mut before := map[string]SettingsStamp{}
	mut reads, timers := 0, 0
	mut clock := i64(0)
	for n, step in row.steps {
		context := 'case ${row.index}, step ${n}, ${step.op}'
		mut notices := []SettingsNotice{}
		mut reason := ''
		stopped := f.stopped
		unread := f.unread
		match step.op {
			'follow' {
				if !f.closed {
					notices << f.follow('test.reader', serial, step.names)!
				}
			}
			'start' {
				request = f.request()
				assert request.token > 0 && request.names == step.names, context
				before = step.scan().stamps.clone()
				reads++
			}
			'result' {
				match step.kind {
					'shell' {
						reason = 'folder'
						notices << f.complete_files(request.token, step.values, before, step.scan())!
					}
					'registry' {
						if request.watch !in helpers { helpers << request.watch }
						notices << f.complete(request.token, step.values)!
					}
					'unread', 'skipped' {
						reason = step.kind
						notices << f.failed(request.token, step.kind == 'skipped')
					}
					else { assert false }
				}
			}
			'line' { f.changed(helpers[step.index]) }
			'end' {
				reason = 'registry'
				notices << f.broken(helpers[step.index])
			}
			'file', 'folder' {
				clock++
				if step.kind == 'failed' {
					reason = 'folder'
					notices << f.broken(request.watch)
				} else {
					kind := if step.op == 'file' { 'file' } else { step.kind }
					if f.file_event(request.watch, step.path, kind, step.name, clock) {
						timers++
						assert !f.settle_due(request.watch, clock + 499)
					}
				}
			}
			'settle' {
				clock += 500
				assert f.settle_due(request.watch, clock), context
				notices << f.settle(request.watch, clock, step.scan())
				assert !f.settle_due(request.watch, clock)
			}
			'close' {
				assert !f.dirty, context
				f.close()
				assert f.paths().folders.len == 0 && !f.settle_due(request.watch, clock + 1000)
			}
			else { assert false }
		}
		for notice in notices {
			if notice.kind == 'changed' {
				item := f.resolve(notice)!
				events << WatchResult{'value', notice.name, item.present, item.text}
			}
		}
		if f.stopped && !stopped {
			ends << reason
			events << WatchResult{kind: 'stopped'}
		} else if f.unread != unread && !f.closed {
			events << WatchResult{kind: if f.unread { 'unread' } else { 'resumed' }}
		}
	}
	assert events == row.events, 'case ${row.index}'
	assert ends == row.stopped
	assert reads == row.reads && timers == row.timers && helpers.len == row.helpers, 'case ${row.index}'
}

fn test_pinned_watch_events_and_recovery() ! {
	data := watch_suite()!
	assert data.watches.len == 24
	mut total := 0
	for row in data.watches {
		replay_settings(row)!
		total += row.steps.len
	}
	assert total == 332
	println('24 watch traces, 332 actions, 5 stamp comparisons and 6 registry histories')
}

fn test_late_events_and_unknown_paths_cannot_restart_the_watch() ! {
	mut f := settings_followers(trace_allowed)
	_, _ := f.register('test.reader', ['ROOM_THEME'])!
	req := f.request()
	scan := SettingsScan{files: ['/demo/rc'], links: {'/demo/rc': '/demo/dir/start'}, individual: true}
	_ = f.complete_files(req.token, {}, {}, scan)!
	check := f.request()
	assert check.token > 0
	_ = f.complete_files(check.token, {}, {}, scan)!
	assert f.request().token == 0
	assert f.paths().folders.sorted() == ['/demo', '/demo/dir']
	assert !f.file_event(check.watch, '/demo', 'change', 'unrelated', 1)
	assert f.file_event(check.watch, '/demo/rc', 'file', '', 2)
	assert !f.file_event(check.watch, '/demo/rc', 'file', '', 3)
	assert '/demo/rc' !in f.paths().files
	_ = f.settle(check.watch, 502, scan)
	assert '/demo/rc' in f.paths().files && f.request().token == 0
	_ = f.reload()
	assert !f.file_event(check.watch, '/demo', 'change', 'rc', 503)
	assert f.complete_files(check.token, {}, {}, scan)!.len == 0
	assert f.paths().files.len == 0
	assert settings_files(['/demo/rc'], [], SettingsScan{links: {'/demo/rc': '/proc/self/fd/0'}}) == none
	assert settings_files(['/demo/../private'], [], SettingsScan{}) == none
}

struct ScanGrant {
mut:
	revoke bool
	calls  int
}

fn test_revocation_during_scan_drops_obsolete_watch_paths() ! {
	mut rights := &ScanGrant{}
	mut f := settings_followers(fn [mut rights] (_ string, key string) bool {
		if rights.revoke && key == 'ROOM_FONT' {
			rights.calls++
			return rights.calls == 1
		}
		return true
	})
	defer { f.close() }
	_, _ := f.register('a', ['ROOM_THEME'])!
	_, _ := f.register('b', ['ROOM_FONT'])!
	req := f.request()
	after := SettingsScan{files: ['/private'], individual: true}
	rights.revoke = true
	assert f.complete_files(req.token, {'ROOM_FONT': 'obsolete'}, {}, after)!.len == 0
	assert f.paths().files.len == 0 && f.paths().stamps.len == 0
	next := f.request()
	assert next.watch == req.watch && next.token > 0 && next.token != req.token
	assert next.names == ['ROOM_THEME']
}
