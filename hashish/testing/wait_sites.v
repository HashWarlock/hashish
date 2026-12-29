module testing

import context
import encoding.utf8
import hashish.internal.contracts
import strconv

// at is @FILE_LINE in the calling test. public_source, if supplied,
// returns synthetic test source. Never open a file named by a frame.
pub struct WaitFrame {
pub:
	at            string
	public_source ?fn () string
}

@[params]
pub struct WaitSite {
pub:
	at            string
	public_source ?fn () string
	callers       []WaitFrame
}

fn own_wait_file(path string) bool {
	if path.len == 0 || path.len > 512 || !utf8.validate_str(path)
		|| path.contains_any(':?#()') || path.runes().any(it < 32 || it == 127 || it in [0x2028, 0x2029]) {
		return false
	}
	parts := path.split('/')
	if parts.any(it == '' || it == '.' || it == '..' || it == 'node_modules') { return false }
	return !('/' + path).contains('/src/api/v1/testing/')
}

fn wait_source_line(text string, line int) string {
	if !contracts.wait_excerpt(text.len, 0, 0) || !utf8.validate_str(text) { return '' }
	mut current := 1
	mut offset := 0
	mut depth := 0
	mut lines := []string{cap: 5}
	for end in 0 .. text.len + 1 {
		if end < text.len && text[end] != `\n` { continue }
		if current >= line {
			part := text[offset..end]
			// The reference counts literal brackets even in comments.
			for ch in part {
				if ch in [`(`, `[`, `{`] { depth++ }
				if ch in [`)`, `]`, `}`] { depth-- }
			}
			trimmed := part.trim(' \t\r\v\f\u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000\ufeff')
			if trimmed.runes().any((it < 32 && it != `\t`) || it in [127, 0x2028, 0x2029]) {
				return ''
			}
			lines << trimmed
			if !contracts.wait_excerpt(text.len, lines.len, depth) { break }
		}
		current++
		offset = end + 1
	}
	return page_line(lines.join(' '))
}

fn (f WaitFrame) render(kept int) ?string {
	if f.at.len > 523 || !f.at.contains(':') { return none }
	file := f.at.all_before_last(':').replace('\\', '/')
	suffix := f.at.all_after_last(':')
	if suffix.len == 0 || suffix.len > 10 || !suffix.bytes().all(it.is_digit()) { return none }
	line := strconv.atoi(suffix) or { return none }
	action := contracts.wait_frame(own_wait_file(file), file.len, line, kept, f.public_source != none)
	if action == 0 { return none }
	mut source := ''
	if action == 2 {
		if read := f.public_source { source = wait_source_line(read(), line) }
	}
	return '${file}:${line}: ${source}'
}

pub fn (site WaitSite) description() string {
	mut locations := []string{cap: 3}
	first := WaitFrame{site.at, site.public_source}
	if location := first.render(0) { locations << location }
	for i, frame in site.callers {
		if i == 32 || locations.len == 3 { break }
		if location := frame.render(locations.len) { locations << location }
	}
	if locations.len == 0 { return 'a wait (its caller not found on the stack)' }
	return 'at ' + locations.join('\n    from ')
}

fn (site WaitSite) label() fn () string {
	// Detach the small list of caller descriptions at registration.
	n := if site.callers.len > 32 { 32 } else { site.callers.len }
	saved := WaitSite{...site, callers: site.callers[..n].clone()}
	return fn [saved] () string { return saved.description() }
}

pub fn (c CaseWaits) page_wait_at(site WaitSite) !CaseWait {
	return c.page_wait(site.label())
}

// Start only on a healthy page. The callback receives cancellation, never
// ownership of the ticket. Exactly one of return, page failure or teardown
// removes it. Wait for the winning cancellation if it is still publishing.
pub fn (c CaseWaits) wait_on_page(run fn (context.Context) !, site WaitSite) ! {
	ticket := c.page_wait_at(site)!
	if ticket.aborted() { return context.cause(ticket.ctx) }
	mut passed := true
	run(ticket.ctx) or { passed = false }
	ticket.take() or {
		mut ctx := ticket.ctx
		closed := ctx.done()
		_ := <-closed
		return context.cause(ctx)
	}
	if !passed { return error('Vroom test page wait failed') }
}
