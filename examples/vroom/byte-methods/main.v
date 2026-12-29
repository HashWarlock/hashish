module main

import hashish.testing
import json2

const fingerprint = '82a179d34df000ae'
const schema = testing.PayloadSchema{ arguments: true, result: true }

// The host authorizes the signed-in product worker. The payload carries
// only synthetic sample bytes. No identity comes from the request body.
fn admit(actor testing.Actor, params json2.Any) !testing.ObjectBinding {
	if actor.kind != 'worker' || actor.id != 'billing' || params !is json2.Null {
		return error('Product access denied')
	}
	return testing.ObjectBinding{
		methods: [1]
		payloads: {1: testing.PayloadMethod{
			schema: schema
			invoke: fn (value testing.Payload) !testing.Payload {
				record := testing.payload_fields(value)!
				bytes := record['data'] or { return error('Missing data') }
				if record.len != 1 || bytes !is []u8 { return error('Unexpected data') }
				return bytes
			}
		}}
		live: fn () bool { return true }
		invoke: fn (_ int, _ json2.Any) !json2.Any { return error('Unsupported method') }
		close: fn () ! {}
	}
}

fn main() {
	host := testing.test_server(testing.Options{})!
	defer { host.close() or { panic(err) } }
	site := host.loopback(testing.ListenerOptions{
		large_segments: true
		objects: [testing.TestObject{
			name: 'example.receipt'
			version: 1
			fingerprint: fingerprint
			admit: admit
		}]
	})!
	other := site.client('worker', 'inventory')!
	if _ := other.hold('example.receipt', 1, fingerprint, json2.null) {
		panic('Expected a denied request')
	}
	println('Inventory |  Access denied.')
	client := site.client('worker', 'billing')!
	obj := client.hold('example.receipt', 1, fingerprint, json2.null)!
	data := []u8{len: 1048576, init: u8(index % 251)}
	request := testing.payload_record({'data': testing.Payload(data)})
	answer := obj.call_payload(1, request, schema)!
	if answer is []u8 {
		if answer != data { panic('Transfer changed the data') }
		println('Billing   |  '+answer.len.str()+' bytes verified.')
	} else {
		panic('Missing bytes')
	}
	obj.release()!
}
