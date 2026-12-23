module roomterminal

import encoding.utf8.east_asian

// Leave the last column empty to avoid implicit wrapping, even on resize.
fn dimensions(columns int, height int) (int, int) {
	width := if columns > 241 {
		240
	} else if columns < 5 {
		4
	} else {
		columns - 1
	}
	body := if height > 104 {
		100
	} else if height < 5 {
		1
	} else {
		height - 4
	}
	return width, body
}

fn cells(s string, at int) int {
	if s[at] < 128 { return 1 }
	return match east_asian.east_asian_width_property_at(s, at) {
		.wide, .full, .ambiguous { 2 }
		else { 1 }
	}
}

fn clip(s string, width int) string {
	if width <= 0 { return '' }
	if s.len <= width { return s }
	mut used := 0
	mut cut := 0
	for i := 0; i < s.len; i += utf8_char_len(s[i]) {
		used += cells(s, i)
		if used > width { return s[..cut] + '>' }
		if used < width { cut = i + utf8_char_len(s[i]) }
	}
	return s
}

fn wrap_text(s string, width int) []string {
	mut lines := []string{}
	mut start := 0
	mut used := 0
	for i := 0; i < s.len; i += utf8_char_len(s[i]) {
		n := cells(s, i)
		if used + n > width && i > start {
			lines << s[start..i]
			start = i
			used = 0
		}
		used += n
	}
	lines << s[start..]
	return lines
}

fn (b Browser) labels(width int) (string, string, string, string) {
	mut title := 'Vroom  /  Rooms'
	mut subtitle := '${b.total} rooms   Live'
	mut status := 'No rooms'
	mut help := 'Up/Down  Select    Enter  Open    R  Refresh    Q  Quit'
	if b.room != '' {
		title = 'Vroom  /  Messages'
		mode := if b.follows() { 'Live' } else { 'Pinned' }
		subtitle = '${mode}   Revision ${b.revision}   ${b.room}'
		status = 'No messages'
		help = 'Left/Right  Pages    Enter  Read    R  Latest    Esc  Rooms    Q  Quit'
		if b.rows.len > 0 {
			row := b.rows[b.index]
			status = 'Message ${row.id} of ${b.total}'
			if b.detail {
				title = 'Vroom  /  ${row.label}  /  Message ${row.id}'
				help = 'Up/Down  Scroll    Esc  Messages    R  Latest    Q  Quit'
			}
		}
	} else if b.rows.len > 0 {
		status = '${b.index + 1} of ${b.total}   ${b.rows[b.index].id}'
	}
	if width < help.len {
		help = if b.detail {
			'Esc Back  R Latest  Q Quit'
		} else if b.room != '' {
			'H/L Pages  Esc Back  Q Quit'
		} else {
			'Enter Open  R Refresh  Q Quit'
		}
	}
	return title, subtitle, status, help
}

// Only fixed commands position rows. Titles and bodies have passed the
// same control-sequence and bidirectional filtering as snapshot output.
pub fn (b Browser) screen(columns int, height int, color bool, truecolor bool) !string {
	if b.closed { return error('Terminal session closed') }
	clear := '\x1b[2J\x1b[H'
	if columns < 30 || height < 6 {
		if columns < 2 || height < 1 { return clear }
		return clear + clip('Resize to 30 x 6 or press Q', columns - 1)
	}
	width, body := dimensions(columns, height)
	title, subtitle, status, help := b.labels(width)
	mut output := [clear, accent(clip(title, width), color, truecolor),
		'\x1b[2;1H' + clip(subtitle, width)]
	if b.detail {
		lines := wrap_text(b.rows[b.index].text, width)
		first := top_line(lines, b.offset, body)
		for n in 0 .. body {
			if first + n >= lines.len { break }
			output << '\x1b[${n + 3};1H' + lines[first + n]
		}
	} else {
		window := navigate('', b.index, b.rows.len, body)
		for i in window.start .. window.end {
			row := b.rows[i]
			prefix := if b.room == '' {
				if row.label == 'archived' { '[Archived] ' } else { '' }
			} else {
				'${row.id}  ${row.label}  '
			}
			line := clip(prefix + row.text, width - 2)
			content := if i == b.index {
				accent('> ' + line, color, truecolor)
			} else {
				'  ' + line
			}
			output << '\x1b[${i - window.start + 3};1H' + content
		}
	}
	output << '\x1b[${body + 3};1H' + clip(status, width)
	output << '\x1b[${body + 4};1H' + clip(help, width)
	return filtered(output.join(''))
}
