module main

// Two endpoints in one process. A real host supplies the identity from its
// authenticated session and checks the current product policy on every call.
import hashish
import json2

const page = '00000000-0000-4000-8000-000000000001'

fn observation(number int) !json2.Any {
	id := 'browser:' + page + ':' + number.str()
	return json2.decode[json2.Any]('{"spans":[{"id":"' + id + '","traceId":"' + id + '","name":"invoice.check",
		"startedMs":5,"endedMs":8,"attributes":{"ok":true},"status":{"status":"ok"},"events":[],"links":[]}]}')!
}

fn main() {
	binding := hashish.VroomTelemetryBinding{
		role:        'page'
		incarnation: page
		principal:   'sha256:' + '4'.repeat(64)
		authorize:   fn (action string, user string) bool {
			return user == 'sha256:' + '4'.repeat(64) && action in [
				'telemetry.page.bind',
				'telemetry.page.send',
				'telemetry.page.collect',
				'telemetry.page.read',
			]
		}
	}
	client := hashish.new_vroom_telemetry_sender(binding)!
	server := hashish.new_vroom_telemetry_collector(binding)!
	defer { server.close() }
	client.record(observation(1)!)!
	client.schedule(true)!
	assert client.dispatch(0)!.kind == 'requeued'
	println('Offline  |  1 queued')
	for n in 1 .. 3 {
		c := client.connect()!
		s := server.connect()!
		server.receive(s.epoch, c.data, n)!
		hold := client.receive(c.epoch, s.data)!
		bound := server.receive(s.epoch, hold, n)!
		ack := client.receive(c.epoch, bound)!
		server.receive(s.epoch, ack, n)!
		client.schedule(true)!
		packet := client.dispatch(n)!
		reply := server.receive(s.epoch, packet.data, n)!
		if n == 1 {
			// Simulate a dropped reply. Resending could create a duplicate.
			client.disconnect(c.epoch)
			server.disconnect(s.epoch)
			client.record(observation(2)!)!
		} else {
			client.receive(c.epoch, reply)!
			server.receive(s.epoch, client.close().data, n)!
		}
	}
	stats := client.stats()
	stored := server.take(3, true)!.as_map()['spans']!.as_array()
	println('Sender  |  ' + stats.sender.delivered.str() + ' confirmed  |  ' + stats.sender.refused.str() + ' unconfirmed')
	println('Collector  |  ' + stored.len.str() + ' spans')
}
