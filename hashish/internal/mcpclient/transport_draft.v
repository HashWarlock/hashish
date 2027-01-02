module mcpclient

// Pi command-line.ts and transport-draft.ts (MIT, docs/vroom/PI-LICENSE).
// Parsing never expands variables, opens a path or runs a program.
import encoding.utf8
import net.urllib

pub struct TransportDraft {
pub:
	kind    string = 'http'
	url     string
	command string
	folder  string
}

pub struct Transport {
pub:
	kind    string
	url     string
	command string
	args    []string
	folder  string
}

fn draft_space(c rune) bool {
	return (c >= 9 && c <= 13) || c in [32, 160, 0x1680, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff]
		|| (c >= 0x2000 && c <= 0x200a)
}

fn draft_trim(s string) string {
	letters := s.runes()
	mut start := 0
	mut end := letters.len
	for start < end && draft_space(letters[start]) { start++ }
	for end > start && draft_space(letters[end - 1]) { end-- }
	return letters[start..end].string()
}

fn command_words(line string) ![]string {
	if line.len > 65536 || !utf8.validate_str(line) || line.contains('\x00') { return error('missingCommand') }
	chars := line.runes()
	mut words := []string{}
	mut word := []rune{}
	mut started := false
	mut quote := rune(0)
	for i := 0; i < chars.len; i++ {
		c := chars[i]
		if quote == 0 && draft_space(c) {
			if started {
				words << word.string()
				if words.len > 257 { return error('missingCommand') }
				word.clear()
				started = false
			}
			continue
		}
		started = true
		if c == quote {
			quote = 0
		} else if quote == 0 && c in [`'`, `"`] {
			quote = c
		} else if c == `\\` && (quote == 0 || (quote == `"` && i + 1 < chars.len
			&& chars[i + 1] in [`"`, `\\`])) {
			i++
			if i == chars.len { return error('missingCommand') }
			word << chars[i]
		} else {
			word << c
		}
		if word.len > 4096 { return error('missingCommand') }
	}
	if started { words << word.string() }
	if quote != 0 || words.len == 0 || words.len > 257 || words[0] == ''
		|| words[0].bytes().any(it < 32 || it == 127) { return error('missingCommand') }
	return words
}

fn quoted_word(word string) string {
	if word == '' || word.runes().any(draft_space(it) || it in [`'`, `"`, `\\`]) {
		return "'" + word.replace("'", "'\"'\"'") + "'"
	}
	return word
}

pub fn (t Transport) draft() TransportDraft {
	if t.kind != 'stdio' { return TransportDraft{kind: t.kind, url: t.url} }
	mut words := [t.command]
	words << t.args
	return TransportDraft{kind: t.kind, command: words.map(quoted_word(it)).join(' '), folder: t.folder}
}

fn root_size(path string) int {
	if path.starts_with('/') { return 1 }
	if path.len >= 3 && path[0].is_letter() && path[1] == `:` && path[2] in [`/`, `\\`] { return 3 }
	if path.starts_with('\\\\') {
		parts := path[2..].replace('\\', '/').split('/')
		if parts.len > 1 && parts[0] != '' && parts[1] != '' {
			return parts[0].len + parts[1].len + 3
		}
	}
	return 0
}

pub fn (d TransportDraft) checked() !Transport {
	match d.kind {
		'http' {
			if d.url.len > 8192 || !utf8.validate_str(d.url) { return error('missingUrl') }
			url := draft_trim(d.url)
			if (!url.starts_with('https://') && !url.starts_with('http://')) || url.len > 2048
				|| url.runes().any(draft_space(it)) { return error('missingUrl') }
			u := urllib.parse(url) or { return error('missingUrl') }
			if u.hostname() == '' || u.port().int() > 65535 { return error('missingUrl') }
			return Transport{kind: 'http', url: url}
		}
		'stdio' {
			words := command_words(d.command)!
			if d.folder.len > 4096 || d.folder.contains('\x00') || !utf8.validate_str(d.folder)
				|| (d.folder != '' && root_size(d.folder) == 0) { return error('badFolder') }
			return Transport{kind: 'stdio', command: words[0], args: words[1..].clone(), folder: d.folder}
		}
		else { return error('missingTransport') }
	}
}

// Suggest a name solely from visible, checked fields. No hidden source
// or account property from a prefill can pass into the proposed server.
pub fn (draft TransportDraft) suggestion() !string {
	t := draft.checked()!
	if t.kind == 'http' {
		u := urllib.parse(t.url)!
		host := u.hostname().to_lower()
		if host.contains(':') { return '[' + host + ']' }
		if host.bytes().all(it.is_digit() || it == `.`) { return host }
		parts := host.split('.')
		return if parts.len > 2 && parts[0] in ['mcp', 'www', 'api'] { parts[1] } else { parts[0] }
	}
	mut named := t.command
	for arg in t.args {
		if !arg.starts_with('-') { named = arg; break }
	}
	tail := named[root_size(named)..]
	path := if named.starts_with('/') { tail } else { tail.replace('\\', '/') }
	base := path.trim_right('/').all_after_last('/')
	return if base == '' { named } else { base }
}
