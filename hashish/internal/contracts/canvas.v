module contracts

// No endpoint accepts a foreign Host. Static resources are read-only and
// only a POST to a registered API path can reach the session checks.
pub fn canvas_route(host_ok bool, method string, path string) int
	ensures
		result >= 0 && result <= 10
		(result == 1) == (host_ok && method == 'GET' && path == '/')
		(result == 2) == (host_ok && method == 'GET' && path == '/app.js')
		(result == 3) == (host_ok && method == 'GET' && path == '/app.css')
		(result == 4) == (host_ok && method == 'POST' && path == '/api')
		(result == 10) == (host_ok && method == 'POST' && path == '/link')
		(result == 5) == (host_ok && method == 'GET' && path == '/freeform.js')
		(result == 6) == (host_ok && method == 'GET' && path == '/vroom.js')
		(result == 7) == (host_ok && method == 'GET' && path == '/dashboard.js')
		(result == 8) == (host_ok && method == 'GET' && path == '/dashboard.css')
		(result == 9) == (host_ok && method == 'GET' && path == '/dashboard-native.js')
{
	if !host_ok {
		return 0
	}
	if method == 'GET' {
		if path == '/' {
			return 1
		}
		if path == '/app.js' {
			return 2
		}
		if path == '/app.css' {
			return 3
		}
		if path == '/vroom.js' {
			return 6
		}
		if path == '/freeform.js' {
			return 5
		}
		if path == '/dashboard.js' {
			return 7
		}
		if path == '/dashboard.css' {
			return 8
		}
		if path == '/dashboard-native.js' {
			return 9
		}
	}
	if method == 'POST' && path == '/link' { return 10 }
	if method == 'POST' && path == '/api' {
		return 4
	}
	return 0
}

pub fn canvas_authorized(origin_ok bool, secret_ok bool, json_body bool, size int) bool
	ensures
		result == (origin_ok && secret_ok && json_body && size > 0 && size <= 65536)
{
	if !origin_ok || !secret_ok || !json_body {
		return false
	}
	return size > 0 && size <= 65536
}
