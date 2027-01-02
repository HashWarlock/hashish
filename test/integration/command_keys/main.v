module main

// Only disposable, synthetic clients. The real authenticated loopback
// holds survive all writes within one pinned Commands test.
import hashish.internal.model
import hashish.internal.roomregistry
import hashish.testing
import json2
import os
import time

struct Request {
	op      string
	text    string
	other   string
	command string
	key     string
	args    string
	apple   bool
	style   string
	person  string
}

fn edit(q Request) !string {
	if q.op == 'caps' { return json2.encode(roomregistry.shortcut_caps(q.text, q.apple, q.style)!) }
	if q.op == 'file' {
		rows, skipped := roomregistry.read_key_file(q.text)!
		return '{"changes":' + rows.export_json()! + ',"skipped":' + json2.encode(skipped) + '}'
	}
	if q.op == 'read' {
		rows := roomregistry.read_key_entries(q.text) or { return '{"kind":"invalid"}' }
		return '{"kind":"entries","entries":' + rows.export_json()! + '}'
	}
	before := roomregistry.read_key_entries(q.text)!
	if q.op == 'diff' {
		return model.encode(before.changes_to(roomregistry.read_key_entries(q.other)!)!)
	}
	op := match q.op {
		'add' { roomregistry.KeyEdit.add }
		'own' { roomregistry.KeyEdit.drop_own }
		'remove' { roomregistry.KeyEdit.remove }
		'restore' { roomregistry.KeyEdit.restore }
		'reset' { roomregistry.KeyEdit.reset }
		else { return error('Unknown edit') }
	}
	return before.edit(op, q.command, q.key, q.args)!.export_json()!
}

struct Case {
	site testing.Loopback
mut:
	clients map[string]testing.LocalClient
	handles map[string]testing.CommandKeys
}

fn (mut c Case) read(q Request) !json2.Any {
	if q.person !in ['owner', 'leo'] || q.op !in ['defaults', 'status'] {
		return error('invalid')
	}
	if q.person !in c.clients { c.clients[q.person] = c.site.client('person', q.person)! }
	client := c.clients[q.person]!
	name := q.person + '/' + q.op
	if name !in c.handles {
		c.handles[name] = if q.op == 'defaults' { client.command_keys()! } else { client.command_keys_file()! }
	}
	return c.handles[name]!.current()!
}

fn main() {
	if os.args.len != 2 { exit(1) }
	if os.args[1] == 'edit' {
		q := json2.decode[Request](os.get_raw_line()) or { panic(err) }
		println(edit(q) or { panic(err) })
		return
	}
	host := testing.test_server(testing.Options{built_in: [
		testing.Plugin{name: 'pi.commands'}, testing.Plugin{name:'pi.preferences'},
	]}) or { panic(err) }
	defer { host.close() or { panic(err) } }
	objects := host.command_keys(os.args[1], fn (actor testing.Actor) testing.KeyPermission {
		return testing.KeyPermission{true, actor.id == 'owner', 1, time.now().unix_milli() + 60000}
	}) or { panic(err) }
	site := host.loopback(testing.ListenerOptions{objects: objects, preferences:true}) or { panic(err) }
	mut c := Case{site: site}
	println(json2.encode({'dataDir': host.runtime.dirs.config}))
	flush_stdout()
	for {
		line := os.get_raw_line()
		if line == '' { break }
		q := json2.decode[Request](line) or { panic(err) }
		result := c.read(q) or {
			if err.msg() != 'forbidden' { panic(err) }
			println('{"code":"forbidden"}')
			flush_stdout()
			continue
		}
		println('{"value":' + model.encode(result) + ',"errors":' + json2.encode(host.diagnostics().errors) + '}')
		flush_stdout()
	}
	for _, handle in c.handles { handle.close() or { panic(err) } }
	for _, client in c.clients { client.close() }
}
