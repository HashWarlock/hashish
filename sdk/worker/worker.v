module worker

// V adaptation of Chord's workerMain. A reviewed native image supplies
// one plugin. The control channel never carries executable plugin code.
// See docs/vroom/PI-LICENSE.
import encoding.utf8
import json2
import os

fn no_start() ! {}

pub struct Plugin {
pub:
	name    string
	members []string
	start   fn () ! = no_start
	invoke  fn (string, string) !string @[required]
	closers []fn () !
}

const failed = 'Plugin worker failed'

fn send(fields map[string]json2.Any) ! {
	line := json2.encode(fields)
	if line.len >= 4095 || line.contains_any('\r\n\x00') { return error(failed) }
	println(line)
	flush_stdout()
}

fn report(fields map[string]json2.Any) ! {
	send({
		'chord.workers': json2.Any(fields)
	})!
}

fn decode(line string) !map[string]json2.Any {
	if line.len > 4096 || !utf8.validate_str(line) { return error(failed) }
	return json2.decode[map[string]json2.Any](line, strict: true)!
}

fn text(fields map[string]json2.Any, key string) !string {
	value := fields[key]!
	if value !is string { return error(failed) }
	return value.str()
}

fn ticket(fields map[string]json2.Any) !string {
	id := text(fields, 'id')!
	if id.len != 32 || !id.bytes().all(it.is_hex_digit()) { return error(failed) }
	return id
}

fn run(plugin Plugin) ! {
	first := decode(os.get_raw_line())!
	start := first['chord.workers']!
	if first.len != 1 || start !is map[string]json2.Any { return error(failed) }
	fields := start.as_map()
	if fields.len != 4 || text(fields, 'kind')! != 'start' || text(fields, 'protocol')! != 'hashish.vroom.worker.1'
		|| text(fields, 'plugin')! != plugin.name {
		return error(failed)
	}
	init_id := ticket(fields)!
	report({
		'kind': json2.Any('started')
		'id':   init_id
	})!
	defer {
		for i := plugin.closers.len - 1; i >= 0; i-- {
			plugin.closers[i]() or { continue }
		}
	}
	plugin.start()!
	report({
		'kind':    json2.Any('ready')
		'id':      init_id
		'idle':    true
		'members': plugin.members.map(json2.Any(it))
	})!
	for {
		line := os.get_raw_line()
		if line == '' { return }
		packet := decode(line)!
		if 'chord.workers' in packet {
			if packet.len != 1 || packet['chord.workers']! != json2.Any({
				'kind': json2.Any('shutdown')
			}) {
				return error(failed)
			}
			return
		}
		id := ticket(packet)!
		method := text(packet, 'method')!
		input := text(packet, 'value')!
		if packet.len != 3 || method !in plugin.members || input.len > 2048 || input.contains_u8(0) {
			return error(failed)
		}
		report({
			'kind': json2.Any('idle')
			'id':   id
			'idle': false
		})!
		result := plugin.invoke(method, input)!
		if result.len > 2048 || !utf8.validate_str(result) || result.contains_u8(0) {
			return error(failed)
		}
		send({
			'id':     json2.Any(id)
			'result': result
		})!
		report({
			'kind': json2.Any('idle')
			'id':   id
			'idle': true
		})!
	}
}

// Use in a standalone worker's main. stdout belongs to the protocol.
// Private plugin errors, paths and stack traces never enter the control stream.
pub fn serve(plugin Plugin) ! {
	run(plugin) or {
		report({
			'kind':  json2.Any('fatal')
			'error': json2.Any({
				'message': json2.Any(failed)
			})
		}) or {}
		return error(failed)
	}
}
