module main

import net.http

fn local_request(method http.Method, host string, url string) http.Response {
	mut demo := Demo{}
	return demo.handle(http.Request{
		method: method
		url:    url
		header: http.new_header_from_map({
			http.CommonHeader.host: host
		})
	})
}

fn test_local_host_serves_only_the_embedded_journal() {
	for resource, marker in {
		'/':             'Release journal'
		'/demo.js':      'VroomIndexedDb.open'
		'/demo.css':     'focus-visible'
		'/indexeddb.js': 'WebAssembly SHA-256'
	} {
		res := local_request(.get, address, resource)
		assert res.status() == .ok
		assert res.body.contains(marker)
		assert res.header.get_custom('Content-Security-Policy') or { '' } == policy
	}
	assert local_request(.post, address, '/').status() == .forbidden
	assert local_request(.get, 'invalid.example', '/').status() == .forbidden
	for path in ['/README.md', '/main.v', '/../.git/config', '/demo.js?data=sample'] {
		assert local_request(.get, address, path).status() == .not_found
	}
}
