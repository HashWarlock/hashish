module main

// All data is synthetic. The sender and receiver run in this process.
import hashish
import json2
import os
import rand
import time

fn main() {
	run() or {
		eprintln('Release telemetry failed')
		exit(1)
	}
}

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-sample-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	host := hashish.VroomTurnHost{
		model:     'release'
		version:   1
		telemetry: true
		authorize: fn (action string, target string) bool {
			return (action == 'model' && target == 'release') || (action == 'telemetry' && target == 'read')
		}
		generate:  fn (_ json2.Any) !json2.Any {
			return {
				'answer': json2.Any('Billing passed review.')
			}
		}
	}
	session := hashish.open_vroom_turns(root, 'release', 'create', 'demo', host, [])!
	defer { session.close() }
	session.submit('first', 'Review Billing', 'reject')!
	session.close()
	first := session.take_telemetry(true)!
	resumed := hashish.open_vroom_turns(root, 'release', 'write', 'demo', host, [])!
	defer { resumed.close() }
	resumed.step()!
	resumed.close()
	last := resumed.take_telemetry(true)!

	binding := hashish.VroomTelemetryBinding{
		role:        'worker'
		worker_host: 'billing'
		incarnation: rand.uuid_v4()
		principal:   'sha256:' + '4'.repeat(64)
		authorize:   fn (action string, user string) bool {
			return user == 'sha256:' + '4'.repeat(64) && action in [
				'telemetry.worker.bind',
				'telemetry.worker.send',
				'telemetry.worker.collect',
				'telemetry.worker.read',
			]
		}
	}
	client := hashish.new_vroom_telemetry_sender(binding)!
	server := hashish.new_vroom_telemetry_collector(binding)!
	defer { server.close() }
	client.record(first)!
	client.record(last)!
	c := client.connect()!
	s := server.connect()!
	now := time.now().unix_milli()
	server.receive(s.epoch, c.data, now)!
	bound := server.receive(s.epoch, client.receive(c.epoch, s.data)!, now)!
	server.receive(s.epoch, client.receive(c.epoch, bound)!, now)!
	client.schedule(true)!
	reply := server.receive(s.epoch, client.dispatch(now)!.data, now)!
	client.receive(c.epoch, reply)!
	server.receive(s.epoch, client.close().data, now)!
	batch := server.take(now, true)!.as_map()
	spans := batch['spans']!.as_array()
	if spans.len != 2 || spans[1].as_map()['parentId']! != spans[0].as_map()['id']! {
		return error('Trace lost')
	}
	phase := spans[1].as_map()['attributes']!.as_map()
	if !phase['resumed']!.bool() { return error('Expected a resumed turn') }
	mut active := 0
	for row in batch['metrics']!.as_array() {
		if row.as_map()['name']!.str() == 'pi.durable.tasks.active' {
			active += int(row.as_map()['sum']!.f64())
		}
	}
	println('Billing  |  resumed  |  ' + phase['outcome']!.str())
	println('Collector  |  ' + spans.len.str() + ' spans  |  ' + active.str() + ' active tasks')
}
