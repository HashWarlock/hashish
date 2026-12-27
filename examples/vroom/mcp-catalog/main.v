module main

// A read-only mock transport. No network, key or model is needed.
import hashish
import json2

struct Billing {
mut:
	reviewed bool
}

fn (mut billing Billing) server() hashish.VroomMcpServer {
	return hashish.VroomMcpServer{
		id:       'billing'
		name:     'Billing'
		exchange: fn [mut billing] (wire string) !string {
			request := json2.decode[json2.Any](wire, strict: true)!.as_map()
			method := request['method']!.str()
			if method == 'notifications/initialized' { return '' }
			id := request['id']!.str()
			tool := if billing.reviewed { 'release' } else { 'review' }
			result := match method {
				'initialize' {
					'{"protocolVersion":"2025-11-25","capabilities":{"tools":{}},"serverInfo":{"name":"Billing","version":"1"}}'
				}
				'tools/list' {
					'{"tools":[{"name":"' + tool + '","inputSchema":{"type":"object","additionalProperties":false}}]}'
				}
				'tools/call' {
					if request['params']!.as_map()['name']!.str() != tool {
						return error('Unknown tool')
					}
					text := if billing.reviewed { 'Release approved' } else { 'Review complete' }
					billing.reviewed = true
					'{"content":[{"type":"text","text":"' + text + '"}]}'
				}
				else { return error('Unknown method') }
			}
			return '{"jsonrpc":"2.0","id":"' + id + '","result":' + result + '}'
		}
	}
}

fn read(catalog hashish.VroomMcpCatalog, name string) !string {
	offer := catalog.refresh()!.as_map()
	revision := offer['revision']!.str()
	matches := catalog.search(revision, name, 1)!
	public_name := matches.as_map()['details']!.as_map()['loaded']!.as_array()[0].str()
	reply := catalog.call(revision, public_name, '{}')!
	text := reply.as_map()['output']!.as_array()[0].as_map()['text']!.str()
	println('Billing  |  ' + text)
	return revision
}

fn run() ! {
	mut billing := &Billing{}
	owner := 'sha256:' + 'a'.repeat(64)
	catalog := hashish.open_vroom_mcp(owner, [billing.server()], fn [owner] (principal string, id string, raw string) bool {
		return principal == owner && id == 'billing' && raw in ['', 'review', 'release']
	})!
	defer { catalog.close() }
	before := read(catalog, 'review')!
	if _ := catalog.call(before, 'mcp__Billing__review', '{}') {
		return error('The retired tool ran twice')
	}
	println('Billing  |  Previous tool withdrawn')
	read(catalog, 'release')!
}

fn main() {
	run() or {
		eprintln('Billing review failed')
		exit(1)
	}
}
