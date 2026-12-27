module main

// The comparison job connects one synthetic host to the pinned Pi runtime
// over private stdio. Only the fixture identity is enabled for this test.
import hashish
import json2
import os

fn write_packet(data []u8) {
	if data.len == 0 { return }
	println(data.bytestr())
	flush_stdout()
}

fn read_packet() ![]u8 {
	// A fixture has one span and at most one metric. No arbitrary input.
	line := os.get_raw_line().trim_right('\r\n')
	if line.len == 0 || line.len > 4096 { return error('Invalid test frame') }
	return line.bytes()
}

fn main() {
	if os.args.len != 4 || os.args[1] !in ['send', 'collect'] || os.args[2] !in ['page', 'worker'] {
		panic('Expected test mode, role and incarnation')
	}
	role := os.args[2]
	fixture := json2.decode[json2.Any]($embed_file('@VMODROOT/hashish/internal/roomtelemetry/testdata/pi-telemetry-link.json').to_string())!.as_map()
	mode := os.args[1]
	identity := fixture['principal']!.str()
	b := hashish.VroomTelemetryBinding{
		role:        role
		incarnation: os.args[3]
		principal:   identity
		worker_host: if role == 'worker' { 'billing|jobs' } else { '' }
		authorize:   fn [role, mode, identity] (action string, user string) bool {
			prefix := 'telemetry.' + role + '.'
			return user == identity && (action == prefix + 'bind' || action == prefix + mode
				|| (mode == 'collect' && action == prefix + 'read'))
		}
	}
	if mode == 'collect' {
		server := hashish.new_vroom_telemetry_collector(b)!
		defer { server.close() }
		s := server.connect()!
		write_packet(s.data)
		for _ in 0 .. 5 {
			write_packet(server.receive(s.epoch, read_packet()!, 1)!)
		}
		println(hashish.compact(server.take(1, true)!))
		return
	}
	if b.incarnation != fixture['sample']!.str() { panic('Unexpected sender') }
	client := hashish.new_vroom_telemetry_sender(b)!
	c := client.connect()!
	write_packet(c.data)
	write_packet(client.receive(c.epoch, read_packet()!)!)
	write_packet(client.receive(c.epoch, read_packet()!)!)
	cases := fixture['cases']!.as_array()
	item := cases[if role == 'page' { 0 } else { 1 }].as_map()
	data := item['frames']!.as_array()[5].as_array()[4].as_array()[1]
	if client.record(data)! != 1 { panic('Missing span') }
	client.schedule(true)!
	write_packet(client.dispatch(1)!.data)
	client.receive(c.epoch, read_packet()!)!
	if client.stats().written != 1 { panic('Missing receipt') }
	write_packet(client.close().data)
}
