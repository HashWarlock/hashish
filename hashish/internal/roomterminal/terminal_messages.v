module roomterminal

// Pi terminals/messages.ts and translations/catalogs (MIT, docs/vroom/PI-LICENSE).
// The host resolves a language once per view. Templates are data. Only the
// numbered arguments in the original template can take part in substitution.
import encoding.utf8
import hashish.internal.chord
import json2
import strings

struct TerminalCatalog {
	args   map[string]string
	edges  map[string][]int
	tables map[string]map[string]string
}

@[noinit]
pub struct TerminalMessages {
	args  map[string]string
	edges []int
	table map[string]string
pub:
	locale string
}

pub fn terminal_messages(pick string, preferred []string) !TerminalMessages {
	data := json2.decode[TerminalCatalog]($embed_file('@VMODROOT/hashish/internal/roomterminal/terminal_text.json').to_string())!
	tag := chord.resolve_locale(pick, preferred, ['en', 'de', 'es', 'fr', 'ja', 'ko', 'zh-Hans',
		'zh-Hant'])
	words := (data.tables[tag] or { return error(store_refused) }).clone()
	return TerminalMessages{data.args, data.edges[tag] or { []int{} }, words, tag}
}

// The original spacing functions inspect one UTF-16 unit at either
// end. All surrogates have the same spacing within each locale.
// Traditional Chinese separates non-CJK edges. Simplified Chinese
// separates Latin letters and decimal digits.
fn (t TerminalMessages) separates(r rune) bool {
	edge := if r > 65535 { 55296 } else { int(r) }
	for i := 0; i < t.edges.len; i += 2 {
		if edge < t.edges[i] { return false }
		if edge <= t.edges[i + 1] { return true }
	}
	return false
}

pub fn (t TerminalMessages) text(key string, values ...string) !string {
	signature := t.args[key] or { return error(store_refused) }
	if values.len != signature.len { return error(store_refused) }
	mut name := key
	mut number := ''
	for i, value in values {
		if value.len > 131072 || !utf8.validate_str(value) { return error(store_refused) }
		if signature[i] != `n` { continue }
		n := value.i64()
		if n.str() != value || n < -9007199254740991 || n > 9007199254740991 {
			return error(store_refused)
		}
		if key == 'cardTerminals' {
			if n < 0 || values[1] !in ['first', 'later'] { return error(store_refused) }
			name += '.' + values[1] + '.' + if n >= 2 { '2' } else { value }
			number = chord.format_number(t.locale, f64(n))!
		}
	}
	format := t.table[name] or { return error(store_refused) }
	if values.len == 0 { return format }
	mut line := strings.new_builder(format.len)
	mut start := 0
	for start < format.len {
		rest := format[start..]
		pos := rest.index_u8(123)
		if pos < 0 {
			line.write_string(rest)
			break
		}
		line.write_string(rest[..pos])
		if pos + 2 >= rest.len || rest[pos + 2] != 125 { return error(store_refused) }
		match rest[pos + 1] {
			48 { line.write_string(if number != '' { number } else { values[0] }) }
			49 {
				if values.len < 2 { return error(store_refused) }
				line.write_string(values[1])
			}
			97, 98 {
				value := values[0]
				runes := value.runes()
				if runes.len > 0 && t.separates(runes[0]) { line.write_u8(32) }
				line.write_string(value)
				if runes.len > 0 && rest[pos + 1] == 98 && t.separates(runes.last()) {
					line.write_u8(32)
				}
			}
			else { return error(store_refused) }
		}
		start += pos + 3
	}
	return line.str()
}
