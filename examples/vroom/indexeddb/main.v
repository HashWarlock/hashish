module main

import net.http

const address = '127.0.0.1:7826'
const policy = "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"

struct Demo {}

fn asset(status http.Status, mime string, text string) http.Response {
	headers := http.new_custom_header_from_map({
		'Content-Type':                 mime + '; charset=utf-8'
		'Content-Security-Policy':      policy
		'Cache-Control':                'no-store'
		'Referrer-Policy':              'no-referrer'
		'X-Content-Type-Options':       'nosniff'
		'Cross-Origin-Resource-Policy': 'same-origin'
		'Connection':                   'close'
	}) or { panic('Invalid demo headers') }
	return http.new_response(status: status, header: headers, body: text)
}

// Read-only loopback host. No note, path or database name enters the server.
fn (mut demo Demo) handle(req http.Request) http.Response {
	host := req.header.get(.host) or { '' }
	if req.method != .get || host != address {
		return asset(.forbidden, 'text/plain', 'Local GET requests only')
	}
	return match req.url {
		'/' { asset(.ok, 'text/html', $embed_file('index.html').to_string()) }
		'/demo.css' { asset(.ok, 'text/css', $embed_file('demo.css').to_string()) }
		'/demo.js' { asset(.ok, 'text/javascript', $embed_file('demo.js').to_string()) }
		'/indexeddb.js' {
			asset(.ok, 'text/javascript', $embed_file('@VMODROOT/hashish/internal/canvas/indexeddb.js').to_string())
		}
		else { asset(.not_found, 'text/plain', 'Unknown resource') }
	}
}

fn main() {
	mut server := http.Server{
		addr:                        address
		handler:                     Demo{}
		worker_num:                  2
		max_http1_request_body_size: 1024
	}
	println('Vroom storage example at http://${address}/')
	server.listen_and_serve()
}
