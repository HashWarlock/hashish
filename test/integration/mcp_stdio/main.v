module main

// The peer runs with no PATH. Keep this image independent of the parent
// catalog's database and credential store libraries on every platform.
import json2
import os
import time

fn check(condition bool) ! {
	if !condition { return error('Unexpected MCP message') }
}

fn stdio_server() ! {
	if os.args.len != 1 || os.getenv('HASHISH_PARENT_TEST') != '' || os.getenv('HASHISH_EXTENSIONS_DIR') != ''
		|| os.getenv('LC_ALL') != 'C' || os.real_path(os.getwd()) != os.real_path(os.dir(os.executable())) {
		return error('Unexpected peer context')
	}
	// Only the isolated file-session test installs this image under
	// this name. The parent observes process lifetime independently.
	if os.file_name(os.executable()) in ['ext.mcp-files', 'ext.mcp-files.exe'] {
		os.write_file(os.join_path('pids', os.getpid().str()), '')!
	}
	mut initialized := false
	mut ready := false
	mut fragmented := false
	for {
		line := os.get_raw_line().trim_space()
		if line == '' { return }
		obj := json2.decode[json2.Any](line, strict: true)!.as_map()
		method := obj['method']!.str()
		if method == 'notifications/initialized' {
			check(initialized && !ready && 'id' !in obj)!
			ready = true
			continue
		}
		id := obj['id']!.str()
		mut result := ''
		mut extra := ''
		match method {
			'initialize' {
				check(!initialized)!
				initialized = true
				result = '{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"fixture","version":"1"}}'
			}
			'tools/list' {
				check(ready)!
				result = '{"tools":[{"name":"echo","inputSchema":{"type":"object","properties":{"text":{"type":"string"}},"required":["text"]}},{"name":"hidden","inputSchema":{}}]}'
			}
			'tools/call' {
				params := obj['params']!.as_map()
				check(ready && params['name']!.str() == 'echo')!
				value := params['arguments']!.as_map()['text']!.str()
				match value {
					'stall' {
						if os.file_name(os.executable()) in ['ext.mcp-files', 'ext.mcp-files.exe'] {
							os.write_file('stalled', '')!
						}
						time.sleep(30 * time.second)
					}
					'exit' { return }
					'overflow' {
						print('x'.repeat(270000))
						flush_stdout()
						return
					}
					'duplicate' { extra = '\n{}' }
					else {}
				}
				eprintln('private diagnostic')
				result = json2.encode({
					'content': json2.Any([json2.Any({
						'type': json2.Any('text')
						'text': value
					})])
				})
			}
			else { return error('Unexpected peer method') }
		}
		wire := '{"jsonrpc":"2.0","id":"' + id + '","result":' + result + '}' + extra + '\r\n'
		if method == 'tools/list' && !fragmented {
			fragmented = true
			print(wire[..5])
			flush_stdout()
			time.sleep(5 * time.millisecond)
			print(wire[5..])
		} else {
			print(wire)
		}
		flush_stdout()
	}
}

// The crash test uses a private installation and asks for one child
// which shares the server's group. Both survive EOF and SIGTERM.
// Bound the lifetime even when testing a build without containment.
fn lingering_peer() ! {
	$if !windows {
		os.signal_ignore(.term)
	}
	if os.args.len == 2 && os.args[1] == '--lingering-child' {
		os.write_file(os.join_path('pids', os.getpid().str()), '')!
		time.sleep(60 * time.second)
		return
	}
	check(os.args.len == 1)!
	mut leaf := os.new_process(os.executable())
	leaf.set_args(['--lingering-child'])
	leaf.run()
	check(leaf.pid > 1)!
	defer { leaf.close() }
	stdio_server()!
	time.sleep(60 * time.second)
}

fn main() {
	if os.file_name(os.executable()) in ['ext.mcp-files', 'ext.mcp-files.exe'] && os.is_dir('lingering') {
		lingering_peer() or { exit(1) }
		return
	}
	stdio_server() or { exit(1) }
}
