module roomplugins

import hashish.internal.model
import json2
import os
import rand
import time

@[heap]
struct RecoveryWorker {
	root string
mut:
	started   i64 = 50
	time_ms   i64 = 100
	lease     i64 = 1
	grant     i64 = 8
	restarts  int
	inspected int
	attempts  int
	capture   string
	fault     string
}

fn (mut w RecoveryWorker) launch() !AgentControl {
	worker := ControlWorker{'product', 'session', model.sha('identity'), w.lease, w.started}
	return agent_control(w.root, worker, ControlRuntime{
		clock:     fn [w] () i64 { return w.time_ms }
		authorize: fn [w] (_ ControlCheck) ControlGrant {
			return ControlGrant{'worker', 'session', model.sha('identity'), w.lease, w.grant, true, true, true, true}
		}
		base:      fn [mut w] (q ControlInvocation) !string {
			w.attempts++
			match q.operation {
				'startCheck' {
					if w.fault == 'policy' {
						return '{"kind":"policy","supervised":true,"problems":["ask the admin"]}'
					}
					if w.fault == 'extra' {
						return '{"kind":"ready","supervised":true,"unexpected":1}'
					}
					if w.fault == 'revoke' { w.grant++ }
					return '{"kind":"ready","supervised":true}'
				}
				'restart' {
					w.restarts++
					assert q.payload == '{}'
					w.capture = q.receipt
					if w.fault == 'dropped' { return error('lost restart reply') }
					return '{}'
				}
				'howStarted' {
					w.inspected++
					return model.encode({
						'receipt':      json2.Any(if w.fault == 'wrong' {
							'another'
						} else {
							w.capture
						})
						'from':         if w.fault == 'old' { 49 } else { 50 }
						'started':      if w.fault == 'early' { i64(60) } else { w.started }
						'failedStarts': [json2.Any({
							'at':   json2.Any(100)
							'exit': 'exit 1'
						})]
						'log':          'server.log'
					})
				}
				else { return error('unexpected base operation') }
			}
		}
	})!
}

fn (agent AgentControl) attempt(id string) !ControlResult {
	return agent.call('main', id, control_prefix + 'restart', '{}')!
}

fn test_control_confirms_only_the_requested_restart_on_a_later_worker() ! {
	root := os.join_path(os.temp_dir(), 'control-restart-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut w := &RecoveryWorker{ root: root, fault: 'dropped' }
	old := w.launch()!
	assert old.attempt('r')!.status == 'waiting'
	assert old.attempt('r')!.status == 'waiting'
	assert w.restarts == 1 && w.inspected == 0
	w.started = 120099
	w.time_ms = 150000
	w.lease++
	if _ := old.attempt('r') {
		assert false
	}
	current := w.launch()!
	for fault in ['wrong', 'old', 'early'] {
		w.fault = fault
		assert current.attempt('r')!.status == 'interrupted'
	}
	w.fault = ''
	reply := current.attempt('r')!
	assert reply.status == 'ok' && reply.body == '{"restarted":true}'
	assert reply.lines[0].contains('exit 1') && reply.lines[0].contains('server.log')
	assert current.attempt('r')!.body == reply.body
	assert w.restarts == 1 && w.inspected == 4
	w.grant++
	if _ := current.attempt('r') {
		assert false
	}
	assert w.restarts == 1
}

fn test_control_denies_unsafe_starts_and_does_not_resend_expired_requests() ! {
	root := os.join_path(os.temp_dir(), 'control-deadline-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut w := &RecoveryWorker{ root: root }
	agent := w.launch()!
	for fault in ['policy', 'extra'] {
		w.fault = fault
		assert agent.attempt(fault)!.status == 'error'
	}
	w.fault = 'revoke'
	assert agent.attempt('changed')!.status == 'interrupted'
	assert w.restarts == 0
	w.fault = ''
	assert agent.attempt('expiry')!.status == 'waiting'
	w.time_ms = 99
	if _ := agent.attempt('expiry') {
		assert false
	}
	w.time_ms = 120099
	assert agent.attempt('expiry')!.status == 'waiting'
	w.time_ms++
	assert agent.attempt('expiry')!.status == 'error'
	assert agent.attempt('expiry')!.status == 'interrupted'
	assert w.restarts == 1 && w.inspected == 0
	if _ := agent.call('other', 'expiry', control_prefix + 'restart', '{}') {
		assert false
	}
	if _ := agent.call('main', 'expiry', control_prefix + 'apply', '{}') {
		assert false
	}
	assert w.restarts == 1
}

fn test_control_durable_receipts_and_latency() ! {
	root := os.join_path(os.temp_dir(), 'control-claim-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut w := &RecoveryWorker{ root: root }
	agent := w.launch()!
	bench := os.getenv('HASHISH_AGENT_BENCH') == '1'
	n := if bench { 105 } else { 3 }
	for i in 0 .. n {
		id := 'private-restart-' + i.str()
		mut clock := time.new_stopwatch()
		assert agent.attempt(id)!.status == 'waiting'
		initial := clock.elapsed().nanoseconds()
		clock.restart()
		assert agent.attempt(id)!.status == 'waiting'
		pending := clock.elapsed().nanoseconds()
		if bench && i >= 5 { println('control_ns ${initial} ${pending}') }
	}
	assert w.restarts == n && w.attempts == 2 * n
	file := os.join_path(root, agent_receipt_file)
	raw := os.read_bytes(file)!.bytestr()
	assert !raw.contains('private-restart-') && !raw.contains('identity')
	$if !windows {
		assert os.stat(file)!.mode & 0o077 == 0
	}
	for content in ['invalid', ''] {
		os.write_file(file, content)!
		if _ := agent.attempt('private-restart-0') {
			assert false
		}
		assert w.restarts == n
	}
	os.rm(file)!
	if _ := agent.attempt('private-restart-0') {
		assert false
	}
	assert w.restarts == n
}
