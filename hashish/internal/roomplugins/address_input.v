module roomplugins

// Human and agent input share one conversion. Addresses.change still
// accepts only canonical host names. Never persist a URL or user info.
import encoding.punycode
import encoding.utf16
import encoding.utf8
import hashish.internal.nativeicu
import unicode

fn address_label(text string) !string {
	if text.is_ascii() { return text.to_lower_ascii() }
	units := nativeicu.nfc(text) or { return error(address_denied) }
	lower := nativeicu.lowercase(units) or { return error(address_denied) }
	name := utf16.decode_strict(lower) or { return error(address_denied) }
	runes := name.runes()
	if runes.len == 0 || runes.len > 260 || unicode.is_mark(runes[0]) || name.starts_with('-')
		|| name.ends_with('-') || name.starts_with('xn--')
		|| runes.any(it != `-` && !unicode.is_letter(it) && !unicode.is_digit(it) && !unicode.is_mark(it)) {
		return error(address_denied)
	}
	if name.is_ascii() { return name }
	return 'xn--' + (punycode.encode(name) or { return error(address_denied) })
}

pub fn address_host(typed string) !string {
	if typed.len > 4096 || !utf8.validate_str(typed) { return error(address_denied) }
	text := typed.trim_space()
	if text == '' || text.bytes().any(it < 32 || it == 127) || text.contains('\\') {
		return error(address_denied)
	}
	mut authority := text
	mut scheme := 'https'
	if text.contains('://') {
		scheme = text.all_before('://').to_lower_ascii()
		if scheme !in ['https', 'http', 'ws', 'wss', 'ftp'] { return error(address_denied) }
		authority = text.all_after('://')
	}
	authority = authority.all_before('/').all_before('?').all_before('#')
	if authority == '' || authority.contains_any('@[]%') || authority.count(':') > 1 {
		return error(address_denied)
	}
	host := authority.all_before(':').replace('。', '.').replace('．', '.').replace('｡', '.').trim_string_right('.')
	if host.len == 0 || host.len > 1040 { return error(address_denied) }
	mut labels := []string{}
	for part in host.split('.') {
		if part == '' { return error(address_denied) }
		labels << address_label(part)!
	}
	mut name := labels.join('.')
	port := authority.all_after(':')
	if authority.contains(':') && port != '' {
		if !port.bytes().all(it.is_digit()) { return error(address_denied) }
		significant := port.trim_left('0')
		if significant.len > 5 { return error(address_denied) }
		value := if significant == '' { 0 } else { significant.int() }
		if value > 65535 { return error(address_denied) }
		standard := match scheme {
			'http', 'ws' { 80 }
			'ftp' { 21 }
			else { 443 }
		}
		if value != standard { name += ':${value}' }
	}
	if !address_name(name, true) { return error(address_denied) }
	return name
}

pub struct AddressConfig {
pub:
	hosts  []string
	others []string
}

// Each call uses the service's current grant. No session-supplied role,
// inferred principal or caller-selected store participates in either tool.
pub fn (a Addresses) config() !AddressConfig {
	view := a.view()!
	return AddressConfig{view.hosts, view.others}
}

pub fn (a Addresses) configure(typed AddressChange) ![]string {
	if !a.allowed(true) || typed.add.len > 32 || typed.remove.len > 32 {
		return error(address_denied)
	}
	mut add := []string{}
	mut remove := []string{}
	for name in typed.add { add << address_host(name)! }
	for name in typed.remove { remove << address_host(name)! }
	return a.change(AddressChange{add, remove})!
}
