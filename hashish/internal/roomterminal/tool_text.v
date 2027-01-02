module roomterminal

// Pi terminals/plain-text.ts and tool-text.ts (MIT, docs/vroom/PI-LICENSE).
// A bounded read becomes inert text. It never goes to a VT input handler.
import encoding.utf8
import strings

fn text_space(ch rune) bool {
	return ch in [9, 10, 11, 12, 13, 32, 160, 5760, 8232, 8233, 8239, 8287, 12288, 65279]
		|| (ch >= 8192 && ch <= 8202)
}

// Match TextDecoder's treatment of an incomplete multi-byte sequence.
// An overlap or ring wrap can leave either edge inside a code point.
fn terminal_runes(data []u8) []rune {
	s := data.bytestr()
	mut out := []rune{cap: data.len}
	mut i := 0
	for i < s.len {
		ch, n := utf8.decode_rune_at(s, i)
		if i > 0 || ch != 0xfeff { out << ch }
		b := s[i]
		i += n
		if n != 1 || b < 0xc2 || b > 0xf4 { continue }
		mut remaining := if b < 0xe0 {
			1
		} else if b < 0xf0 {
			2
		} else {
			3
		}
		if i < s.len && ((b == 0xe0 && s[i] < 0xa0) || (b == 0xed && s[i] >= 0xa0)
			|| (b == 0xf0 && s[i] < 0x90) || (b == 0xf4 && s[i] >= 0x90)) {
			continue
		}
		for remaining > 0 && i < s.len && s[i] >= 0x80 && s[i] < 0xc0 {
			i++
			remaining--
		}
	}
	return out
}

fn terminal_plain(data []u8) string {
	chars := terminal_runes(data)
	mut out := strings.new_builder(data.len)
	mut line := []rune{}
	mut col := 0
	mut i := 0
	for i < chars.len {
		ch := chars[i]
		i++
		if ch == 10 {
			mut n := line.len
			for n > 0 && text_space(line[n - 1]) { n-- }
			if n > 0 { out.write_string(line[..n].string()) }
			out.write_u8(10)
			line.clear()
			col = 0
			continue
		}
		if ch == 13 {
			col = 0
			continue
		}
		if ch == 8 {
			if col > 0 { col-- }
			continue
		}
		if ch == 9 || (ch >= 32 && ch != 127 && (ch < 128 || ch >= 160)) {
			if col < line.len { line[col] = ch } else { line << ch }
			col++
			continue
		}
		mut kind := int(ch)
		if ch == 27 {
			if i == chars.len { break }
			kind = int(chars[i])
			if kind !in [91, 93, 80, 88, 94, 95] {
				for i < chars.len && chars[i] >= 32 && chars[i] <= 47 { i++ }
				i++
				continue
			}
			kind += 64
			i++
		}
		if kind == 155 {
			start := i
			for i < chars.len && (chars[i] < 64 || chars[i] > 126) { i++ }
			if i == chars.len { break }
			if chars[i] == 75 && i - start <= 1 {
				mode := if i == start { 48 } else { int(chars[start]) }
				if mode == 48 {
					line.trim(col)
				} else if mode == 49 || mode == 50 {
					if mode == 50 { line.trim(col) }
					for j in 0 .. col { line[j] = 32 }
				}
			}
			i++
		} else if kind in [157, 144, 152, 158, 159] {
			for i < chars.len {
				c := chars[i]
				i++
				if c == 156 || (kind == 157 && c == 7) { break }
				if c == 27 && i < chars.len && chars[i] == 92 {
					i++
					break
				}
			}
		}
	}
	if line.len > 0 { out.write_string(line.string()) }
	return out.str()
}

// Pi keeps the last 16 Ki UTF-16 units. Drop an entire scalar when
// cutting a pair would otherwise create an invalid Unicode string.
fn terminal_tail(text string) (string, i64) {
	if text.len <= 16384 { return text, i64(0) }
	runes := text.runes()
	mut units := 0
	mut cut := 0
	mut end := runes.len
	for i := runes.len - 1; i >= 0; i-- {
		width := if runes[i] > 65535 { 2 } else { 1 }
		units += width
		if units > 16384 { cut += width } else { end = i }
	}
	return runes[end..].string(), i64(cut)
}

fn terminal_output(sample TerminalSample, start i64) !(string, i64) {
	h := sample.history
	if h.data.len > 1048576 || start < 0 || h.next > 9007199254740991 || h.next < start
		|| h.skipped < 0 || h.next - start - i64(h.data.len) != h.skipped
		|| !safe_label(sample.foreground, 512)
		|| sample.waited !in ['', 'quiet', 'match', 'exit', 'timeout', 'closed'] {
		return error(store_refused)
	}
	tail, cut := terminal_tail(terminal_plain(h.data))
	if screen := sample.screen {
		if screen.len > 1048576 || !utf8.validate_str(screen) { return error(store_refused) }
		return terminal_plain(screen.bytes()), h.skipped + cut
	}
	return tail, h.skipped + cut
}

fn terminal_status(w ToolWindow, front string, unknown bool) string {
	if w.ended >= 0 {
		if code := w.code { return 'ended with exit code ${code}' }
		return 'ended'
	}
	if front != '' { return 'running ' + front }
	if unknown { return "running (this machine can't tell whether a program is in front)" }
	return 'at the prompt'
}

fn terminal_answer(w ToolWindow, replay bool, sample TerminalSample, output string, skipped i64) TerminalReply {
	status := terminal_status(w, sample.foreground, sample.foreground_unknown)
	screen := sample.screen != none
	suffix := if screen { ' · full-screen program, its screen:' } else { '' }
	mut lines := ['window ${w.number} · ${status}${suffix}']
	if skipped > 0 { lines << '… ${skipped} characters left out before this' }
	if output != '' { lines << output }
	if sample.waited == 'timeout' && w.ended < 0 {
		lines << '(the wait timed out; still ${status})'
	}
	return TerminalReply{w.terminal, w.number, replay, output, skipped, sample.waited, screen, lines.join('\n')}
}

pub fn (w ToolWindow) description(front string, unknown bool) !string {
	if !safe_label(front, 512) || !safe_label(w.name, 60) || !valid_location(w.machine, w.folder) {
		return error(store_refused)
	}
	name := if w.name == '' { '' } else { w.name + ' · ' }
	by := if w.agent { 'an agent' } else { 'a person' }
	return '${w.number}: ${name}${w.folder} · opened by ${by} · ' + terminal_status(w, front, unknown)
}

pub fn terminal_list(lines []string) string {
	return if lines.len == 0 { 'No terminals.' } else { lines.join('\n') }
}

pub fn (w ToolWindow) capture_text(front string, unknown bool, screen string) !string {
	if !safe_label(front, 512) || screen.len > 1048576 || !utf8.validate_str(screen) {
		return error(store_refused)
	}
	return 'window ${w.number} · ' + terminal_status(w, front, unknown) + '\n' + terminal_plain(screen.bytes())
}
