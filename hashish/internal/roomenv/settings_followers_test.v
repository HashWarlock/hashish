module roomenv

import json2
import time

struct FollowerScript {
	revision  string
	followers []FollowerReplay
}

struct FollowerReplay {
	index   int
	actions []FollowerAction
	changes []FollowerChange
	status  []FollowerStatus
	made    int
	closed  int
	helpers int
}

struct FollowerAction {
	op      string
	id      string
	names   []string
	held    map[string]string
	failing bool
}

struct FollowerChange {
	id      string
	name    string
	present bool
	text    string
}

struct FollowerStatus {
	id    string
	names []string
}

struct FollowerLog {
mut:
	changes []FollowerChange
	status  []FollowerStatus
}

fn (mut log FollowerLog) receive(mut f SettingsFollowers, notices []SettingsNotice) ! {
	for notice in notices {
		if notice.kind == 'status' {
			assert f.status_current(notice)
			log.status << FollowerStatus{notice.follower, notice.uncovered}
		} else {
			item := f.resolve(notice)!
			log.changes << FollowerChange{notice.follower, notice.name, item.present, item.text}
		}
	}
}

fn demo_preference(id string, name string) bool {
	return id in ['test.a', 'test.b'] && name in ['ROOM_THEME', 'ROOM_FONT']
}

fn test_pinned_settings_server_subscriptions_and_recovery() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomenv/testdata/pi-settings-watch.json').to_string()
	script := json2.decode[FollowerScript](data, strict: true)!
	assert script.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert script.followers.len == 9
	mut actions := 0
	for index, row in script.followers {
		assert index == row.index
		mut f := settings_followers(demo_preference)
		mut log := FollowerLog{}
		mut serial := map[string]i64{}
		mut names := map[string][]string{}
		for id in ['test.a', 'test.b'] {
			n, news := f.register(id, [])!
			serial[id] = n
			log.receive(mut f, news)!
		}
		mut made, closed, helpers := 0, 0, 0
		mut watch := i64(0)
		for a in row.actions {
			actions++
			mut notices := []SettingsNotice{}
			match a.op {
				'follow' {
					names[a.id] = a.names.clone()
					notices << f.follow(a.id, serial[a.id], a.names)!
				}
				'line' { f.changed(watch) }
				'end' { notices << f.broken(watch) }
				'clear' {
					for id, n in serial { f.remove(id, n) }
				}
				'replace' {
					for id in ['test.a', 'test.b'] {
						n, news := f.register(id, names[id])!
						serial[id] = n
						notices << news
					}
				}
				'reload' { notices << f.reload() }
				else { return error('Unexpected settings action') }
			}
			log.receive(mut f, notices)!
			req := f.request()
			if req.watch != watch && a.op != 'end' {
				if watch > 0 { closed++ }
				if req.watch > 0 { made++ }
			}
			if req.watch != watch && req.watch > 0 { helpers++ }
			watch = req.watch
			if req.token == 0 { continue }
			mut snapshot := map[string]string{}
			for key in req.names {
				if key in a.held { snapshot[key] = a.held[key] }
			}
			if a.failing {
				log.receive(mut f, f.failed(req.token, false))!
			} else {
				log.receive(mut f, f.complete(req.token, snapshot)!)!
			}
		}
		assert log.changes == row.changes, 'case ${index}'
		assert log.status == row.status, 'case ${index}'
		assert made == row.made && closed == row.closed && helpers == row.helpers
		f.close()
	}
	assert actions == 30
	println('9 Pi server callbacks, 30 actions')
}

struct PreferenceGrant {
mut:
	live bool = true
}

fn test_revoking_a_grant_or_replacing_a_plugin_blocks_queued_delivery() ! {
	mut grant := &PreferenceGrant{}
	mut f := settings_followers(fn [grant] (id string, name string) bool {
		return demo_preference(id, name) && (id == 'test.b' || grant.live)
	})
	id, _ := f.register('test.a', ['ROOM_THEME', 'ROOM_THEME'])!
	other, _ := f.register('test.b', ['ROOM_THEME'])!
	req := f.request()
	assert req.names == ['ROOM_THEME']
	assert f.request().token == 0
	assert f.complete(req.token, {'OTHER': 'x'}) == none
	notes := f.complete(req.token, {'ROOM_THEME': 'gold'})!
	assert notes.len == 2 && !notes.str().contains('gold')
	grant.live = false
	assert f.resolve(notes[0]) == none
	assert f.resolve(notes[1])!.text == 'gold'
	grant.live = true
	assert f.resolve(notes[0]) == none
	assert f.follow('test.a', id, ['ROOM_FONT']) == none
	f.changed(req.watch)
	inflight := f.request()
	new_id, replay := f.register('test.b', ['ROOM_THEME'])!
	assert new_id > other && replay.len == 2
	assert f.resolve(notes[1]) == none
	assert f.resolve(replay[1])!.text == 'gold'
	f.remove('test.b', other)
	assert f.complete(inflight.token, {'ROOM_THEME': 'late'})!.len == 0
	fresh := f.request()
	assert fresh.token != 0 && fresh.token != inflight.token
	assert f.complete(fresh.token, {'ROOM_THEME': 'gold'})!.len == 0
	f.remove('test.b', new_id)
	assert f.request().watch == 0
	assert f.resolve(replay[1]) == none
	assert f.register('test.a', ['PRIVATE']) == none
}

fn test_read_failure_withdraws_values_and_retry_does_not_revive_stale_results() ! {
	mut f := settings_followers(demo_preference)
	_, _ := f.register('test.a', ['ROOM_THEME', 'ROOM_FONT'])!
	req := f.request()
	first := f.complete(req.token, {'ROOM_THEME': ''})!
	assert f.resolve(first[0])!.present && !f.resolve(first[1])!.present
	f.changed(req.watch)
	failed := f.request()
	withdrawal := f.failed(failed.token, false)
	assert withdrawal.len == 1 && f.status_current(withdrawal[0])
	assert f.resolve(first[0]) == none
	f.changed(req.watch)
	repeat := f.request()
	assert f.failed(repeat.token, false).len == 0
	f.changed(req.watch)
	success := f.request()
	messages := f.complete(success.token, {'ROOM_THEME': ''})!
	assert messages.map(it.kind) == ['changed', 'changed', 'status']
	assert !f.status_current(withdrawal[0])
	assert f.resolve(first[0]) == none
	assert f.broken(req.watch).len == 0
	second := f.request()
	assert second.watch != req.watch && second.token > 0
	f.changed(req.watch)
	assert f.broken(req.watch).len == 0
	assert f.broken(second.watch).len == 1
	assert f.request().watch == 0
	assert f.complete(second.token, {'ROOM_THEME': 'late'})!.len == 0
	assert f.reload().len == 1
	after := f.request()
	assert after.token > 0 && after.watch != second.watch
	f.close()
	assert f.complete(after.token, {'ROOM_THEME': 'late'})!.len == 0
	assert f.request().watch == 0 && f.reload().len == 0
}

fn test_measure_settings_dispatch() ! {
	mut f := settings_followers(demo_preference)
	_, _ := f.register('test.a', ['ROOM_THEME'])!
	_, _ := f.register('test.b', ['ROOM_THEME'])!
	mut ns := []i64{}
	for i in 0 .. 1100 {
		timer := time.new_stopwatch()
		req := f.request()
		notes := f.complete(req.token, {'ROOM_THEME': i.str()})!
		a := f.resolve(notes[0])!
		b := f.resolve(notes[1])!
		f.changed(req.watch)
		took := timer.elapsed().nanoseconds()
		assert a.present && a.text == b.text && b.text == i.str()
		if i >= 100 { ns << took }
	}
	ns.sort()
	println('1000 settings dispatches in ns p50=${ns[499]} p95=${ns[949]} p99=${ns[989]}')
}

fn test_delivery_stays_with_the_same_owner_and_membership() ! {
	mut a := settings_followers(demo_preference)
	mut b := settings_followers(demo_preference)
	defer {
		a.close()
		b.close()
	}
	id, initial := a.register('test.a', ['ROOM_THEME'])!
	_, _ := b.register('test.a', ['ROOM_THEME'])!
	_, _ := a.register('test.b', ['ROOM_THEME'])!
	_, _ := b.register('test.b', ['ROOM_THEME'])!
	first := a.request()
	other := b.request()
	assert other.watch != first.watch && other.token != first.token
	assert b.complete(first.token, {'ROOM_THEME': 'wrong owner'})!.len == 0
	assert a.broken(other.watch).len == 0
	left := a.complete(first.token, {'ROOM_THEME': 'gold'})!
	right := b.complete(other.token, {'ROOM_THEME': 'blue'})!
	assert !b.status_current(initial[0])
	assert b.resolve(left[0]) == none && a.resolve(right[0]) == none
	assert a.resolve(left[0])!.text == 'gold' && b.resolve(right[0])!.text == 'blue'
	assert !a.str().contains('gold') && !a.resolve(left[0])!.str().contains('gold')
	assert a.follow('test.a', id, [])!.len == 0
	again := a.follow('test.a', id, ['ROOM_THEME'])!
	assert a.resolve(left[0]) == none && !a.status_current(initial[0])
	assert a.resolve(again[0])!.text == 'gold'
	assert a.request().watch == first.watch
}
