module roomfiles

// Pi packages/chord/src/node/http/response.ts and apps/roam/plugins/files/download.ts.
// The host supplies a relay origin once. It never comes from request headers.
import hashish.internal.contracts
import strings

struct Interval {
	status int
	offset i64
	length i64
}

const max_byte_position = i64(9007199254740991)

fn decimal_position(digits string) i64 {
	mut value := i64(0)
	for ch in digits {
		if !ch.is_digit() { return -1 }
		if value < max_byte_position {
			value = value * 10 + int(ch - `0`)
			if value > max_byte_position { value = max_byte_position }
		}
	}
	return value
}

fn interval(header string, size i64) Interval {
	whole := Interval{200, 0, size}
	if header.len > 8192 { return whole }
	text := header.trim_space()
	if !text.starts_with('bytes=') { return whole }
	limits := text[6..].split('-')
	if limits.len != 2 || (limits[0] == '' && limits[1] == '') { return whole }
	suffix := limits[0] == ''
	first := decimal_position(limits[0])
	last := if limits[1] == '' { max_byte_position } else { decimal_position(limits[1]) }
	status := contracts.file_range(size, first >= 0 && last >= 0, suffix, first, last)
	if status == 200 { return whole }
	if status == 416 { return Interval{416, 0, 0} }
	if suffix {
		length := if last > size { size } else { last }
		return Interval{206, size - length, length}
	}
	end := if last >= size { size - 1 } else { last }
	return Interval{206, first, end - first + 1}
}

fn url_component(name string, filename bool) string {
	hex_digits := '0123456789ABCDEF'
	mut value := strings.new_builder(name.len)
	for ch in name {
		if ch.is_alnum() || ch in [`-`, `_`, `.`, `!`, `~`]
			|| (!filename && ch in [`'`, `(`, `)`, `*`]) {
			value.write_u8(ch)
		} else {
			value.write_u8(`%`)
			value.write_u8(hex_digits[ch >> 4])
			value.write_u8(hex_digits[ch & 15])
		}
	}
	return value.str()
}

fn disposition(name string, page bool) string {
	mut ascii := strings.new_builder(name.len)
	mut safe := strings.new_builder(name.len)
	for ch in name.runes() {
		if ch < 32 || ch in [rune(127), 0x61c, 0x200e, 0x200f] || (ch >= 0x202a && ch <= 0x202e)
			|| (ch >= 0x2066 && ch <= 0x2069) {
			continue
		}
		safe.write_rune(ch)
		if ch > 0xffff { ascii.write_u8(`_`) }
		ascii.write_u8(if ch > 126 || ch in [`"`, `\\`] { u8(`_`) } else { u8(ch) })
	}
	kind := if page { 'inline' } else { 'attachment' }
	return kind + '; filename="' + ascii.str() + '"; filename*=UTF-8\'\'' + url_component(safe.str(), true)
}

fn valid_relay(origin string) bool {
	if origin == '' { return true }
	if !origin.starts_with('https://') || origin.len > 267 { return false }
	authority := origin[8..].split(':')
	if authority.len > 2 || authority[0].len > 253 { return false }
	if authority.len == 2 && (authority[1].len !in 1 .. 6 || decimal_position(authority[1]) !in 1 .. 65536) {
		return false
	}
	for label in authority[0].split('.') {
		if label.len !in 1 .. 64 || label.starts_with('-') || label.ends_with('-')
			|| !label.bytes().all(it.is_alnum() || it == `-`) {
			return false
		}
	}
	return true
}

const page_policy = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'self'"

fn response_headers(name string, page bool, relay string, size i64, span Interval) !map[string]string {
	info := file_view(name, [], 'text')!
	if page && info.kind != 'page' { return error(unavailable) }
	mut headers := {
		'Accept-Ranges':          'bytes'
		'Cache-Control':          'private, no-store'
		'Referrer-Policy':        'no-referrer'
		'X-Content-Type-Options': 'nosniff'
		'Content-Type':           if info.mime == '' {
			'application/octet-stream'
		} else {
			info.mime
		}
		'Content-Disposition':    disposition(name, page)
	}
	if page {
		if relay == '' { headers['X-Frame-Options'] = 'SAMEORIGIN' }
		headers['Content-Security-Policy'] = page_policy + (if relay == '' {
			''
		} else {
			' ' + relay
		}) + '; sandbox'
	} else {
		headers['X-Frame-Options'] = 'DENY'
		headers['Content-Security-Policy'] = "default-src 'none'; sandbox"
	}
	if span.status == 416 {
		headers['Content-Range'] = 'bytes */${size}'
		headers['Content-Length'] = '0'
	} else {
		headers['Content-Length'] = span.length.str()
		if span.status == 206 {
			headers['Content-Range'] = 'bytes ${span.offset}-${span.offset + span.length - 1}/${size}'
		}
	}
	return headers
}
