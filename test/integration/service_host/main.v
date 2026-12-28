// Standalone test executable for Linux, macOS and Windows. It runs the
// production host, key store and loopback listener with one fixed response.
// The signed-in CLI test separately covers product data and OAuth.
module main

import hashish.internal.canvas
import hashish.internal.model
import hashish.internal.roomservice
import json2
import os
import time

struct Fixture {}

fn (_ Fixture) handle(request map[string]json2.Any) !json2.Any {
	if request.len != 1 || model.str_field(request, 'tool') != 'test' { return error('Denied') }
	return {
		'ready': json2.Any(true)
	}
}

fn run() ! {
	if os.args.len != 3 || os.getenv('HASHISH_TEST_KEYSTORE') != '1' { return error('Test only') }
	root, action := os.args[1], os.args[2]
	if !os.is_abs_path(root) || !os.is_dir(root) || os.file_name(root) != 'Test product' {
		return error('Expected an isolated product')
	}
	binding := model.sha('fixture:' + root)[7..]
	if action == 'listen' {
		// Report only fixed phases. Never log the private browser URL.
		marker := os.join_path(root, 'last-stage')
		os.write_file(marker, 'acquiring')!
		mut host := roomservice.acquire(root)!
		defer {
			os.write_file(marker, 'closing') or {}
			host.close()
		}
		os.write_file(marker, 'binding')!
		start := time.new_stopwatch()
		canvas.serve_managed(Fixture{}, none, canvas.Lifecycle{
			ready: fn [mut host, binding, marker] (port int, key string) ! {
				os.write_file(marker, 'saving-key')!
				host.ready(binding, port, key)!
				os.write_file(marker, 'serving')!
			}
			poll:  fn [mut host, start] () !bool {
				if start.elapsed() > 90 * time.second { return false }
				return host.poll()!
			}
		})!
		return
	}
	mut env := map[string]string{}
	for key in ['HOME', 'USERPROFILE', 'SystemRoot', 'PATH', 'XDG_RUNTIME_DIR', 'XDG_CONFIG_HOME',
		'XDG_DATA_HOME', 'DBUS_SESSION_BUS_ADDRESS', 'HASHISH_TEST_KEYSTORE'] {
		if os.getenv(key) != '' { env[key] = os.getenv(key) }
	}
	plan := roomservice.Plan{ binding: binding, args: [root, 'listen'], env: env }
	println(model.encode(roomservice.manage(root, action, plan)!))
}

fn main() {
	run() or {
		eprintln(err.msg())
		exit(1)
	}
}
