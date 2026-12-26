module engine

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.nativeprocess
import hashish.internal.roomfs
import json2
import os
import rand
import strconv
import time

// One serialized owner of the clock, connection intents and local process.
// Only the identity and applied cursor survive a replacement.
struct FollowHost {
	source MapSource
	room   string
	once   bool
	emit   fn (string) int = nativeprocess.write_follow_summary
mut:
	loop       chord.ConnectionLoop
	active     u64
	timer      u64
	due        i64
	offline    bool
	failures   int
	child      ?&nativeprocess.LinkProcess
	channel    chord.LinkChannel
	lines      FollowLines
	cursor     int
	initial    bool
	delivered  bool
}

fn (mut host FollowHost) detach() {
	host.active = 0
	host.lines = FollowLines{}
	if mut child := host.child {
		child.close()
		host.child = none
	}
}

fn (mut host FollowHost) write(batch []chord.LinkEffect) !bool {
	mut child := host.child or { return false }
	for effect in batch {
		if effect.kind != .write { return error('Unexpected Vroom send') }
		if !child.send(effect.data) { return false }
	}
	return true
}

fn (mut host FollowHost) open(id u64, now i64) !bool {
	if host.active != 0 || host.child != none || host.offline { return error('Link already active') }
	host.channel = chord.link_channel(chord.LinkChannelOptions{
		codec:       .text
		incarnation: rand.uuid_v7()
		calls:       i64(1)
	}, now)!
	host.active = id
	host.initial = true
	host.child = nativeprocess.launch_link(host.room, host.source.root, host.source.host.path,
		supervisor_env(host.source, host.room))!
	hello := host.channel.start()!
	return host.write(hello)!
}

// Apply an entire intent batch before delivering a write failure or a
// retry answer. In particular an immediate retry still takes a new turn.
fn (mut host FollowHost) advance(event chord.ConnectionEvent, diagnostic bool, status int) ! {
	if event.kind == .closed {
		if !contracts.connection_callback(host.active, event.id) { return }
		host.detach()
	}
	mut failed := false
	mut question := u64(0)
	for intent in host.loop.advance(event)! {
		match intent.kind {
			.open { failed = !host.open(intent.id, event.at_ms)! }
			.close {
				if contracts.connection_callback(host.active, intent.id) { host.detach() }
			}
			.schedule {
				host.timer = intent.id
				host.due = intent.due_ms
			}
			.cancel {
				if intent.id == host.timer { host.timer = 0 }
			}
			.can_retry { question = intent.id }
			.watch, .unwatch, .report {} // The foreground owner polls stdin until stopped.
		}
	}
	if failed {
		host.advance(chord.ConnectionEvent{kind: .closed, at_ms: event.at_ms, id: host.active}, false, -1)!
	}
	if question != 0 {
		allowed, next := contracts.follow_retry(host.failures, host.offline, diagnostic, status)
		host.failures = next
		host.advance(chord.ConnectionEvent{
			kind:  if allowed { chord.ConnectionEventKind.retry_allowed } else { chord.ConnectionEventKind.retry_denied }
			at_ms: event.at_ms
			id:    question
		}, false, 0)!
		if !allowed { return error('Vroom retry denied') }
	}
}

fn (mut host FollowHost) event(kind chord.ConnectionEventKind, id u64, now i64) ! {
	host.advance(chord.ConnectionEvent{kind: kind, at_ms: now, id: id, offline: host.offline}, false, 0)!
}

fn (mut host FollowHost) effects(sender u64, batch []chord.LinkEffect, now i64) ! {
	if !contracts.connection_callback(host.active, sender) { return }
	for effect in batch {
		mut sent := true
		match effect.kind {
			.write { sent = host.write([effect])! }
			.opened {
				calls := host.channel.status().peer_calls or { return error('Missing link window') }
				if calls != 1 { return error('Unexpected link window') }
				host.event(.opened, sender, now)!
				request := host.channel.send(follow_hold(host.cursor))!
				sent = host.write(request)!
			}
			.message {
				host.deliver(sender, effect.frame)!
				if host.channel.resume(effect.token, true)!.len != 0 { return error('Queued Vroom page') }
				if host.once {
					host.event(.stop, 0, now)!
					return
				}
				ack := host.channel.send(chord.LinkFrame{tuple: [json2.Any('a')]})!
				sent = host.write(ack)!
			}
			.closed {
				if effect.reason != .heartbeat { return error('Vroom protocol error') }
				sent = false
			}
			.fenced { return error('Unexpected Vroom fence') }
		}
		if !sent {
			host.event(.closed, sender, now)!
			return
		}
	}
}

fn (mut host FollowHost) receive(sender u64, chunk string, now i64) ! {
	if !contracts.connection_callback(host.active, sender) { return }
	for frame in host.lines.receive(chunk)! {
		host.event(.received, sender, now)!
		batch := host.channel.receive(frame, now)!
		host.effects(sender, batch, now)!
		if host.active != sender { return }
	}
}

fn (mut host FollowHost) pump(now i64) ! {
	if host.offline || host.loop.stopped() { return }
	if host.timer != 0 && now >= host.due {
		timer := host.timer
		host.timer = 0
		host.event(.timer, timer, now)!
		return
	}
	mut child := host.child or { return }
	sender := host.active
	// Drain up to 512 KiB before yielding to controls and timers.
	for _ in 0 .. 128 {
		alive, data, diagnostics, status := child.poll()!
		if diagnostics != 0 || !alive {
			host.advance(chord.ConnectionEvent{kind: .closed, id: sender, at_ms: now},
				diagnostics != 0, status)!
			return
		}
		if data == '' { break }
		host.receive(sender, data, now)!
		if host.active != sender { return }
	}
	control := host.channel.tick(now, 0)!
	host.effects(sender, control, now)!
}

fn (mut host FollowHost) control(command string, now i64) ! {
	match command {
		'offline' {
			host.offline = true
			if host.active != 0 { host.event(.closed, host.active, now)! }
		}
		'wake' {
			host.offline = false
			host.event(.wake, 0, now)!
		}
		'stop' { host.event(.stop, 0, now)! }
		else { return error('Invalid Vroom control') }
	}
}

fn follow_room(root string, policy string, args []string) ! {
	raw := args[2]
	if !roomfs.valid_room(args[1]) || raw.len !in 1 .. 11 || !raw.bytes().all(it.is_digit())
		|| (args.len == 4 && args[3] != 'once') {
		return error('Expected room ID, revision and optional once')
	}
	cursor := strconv.parse_int(raw, 10, 64)!
	if cursor < 0 || cursor > 2147483647 { return error('Invalid Vroom cursor') }
	mut host := FollowHost{
		source: map_source(root, harness_host(policy))!
		room:   args[1]
		cursor: int(cursor)
		once:   args.len == 4
	}
	defer { host.detach() }
	clock := time.new_stopwatch()
	host.event(.start, 0, 0)!
	mut pending := ''
	mut controls := !host.once
	$if windows {
		if os.is_atty(0) > 0 { controls = false }
	}
	for !host.loop.stopped() {
		if controls {
			chunk, eof := nativeprocess.link_input()!
			pending += chunk
			for pending.contains('\n') {
				command := pending.all_before('\n').trim_string_right('\r')
				pending = pending.all_after_first('\n')
				host.control(command, clock.elapsed().milliseconds())!
				if host.loop.stopped() { return }
			}
			if pending.len > 8 || (eof && pending != '') { return error('Invalid Vroom control') }
			if eof {
				host.control('stop', clock.elapsed().milliseconds())!
				return
			}
		} else {
			time.sleep(20 * time.millisecond)
		}
		host.pump(clock.elapsed().milliseconds())!
	}
}
