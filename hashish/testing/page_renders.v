module testing

// Page render observations from Pi's testing/page/renders.ts.
// MIT, see docs/vroom/PI-LICENSE. A driver sends a tree in preorder for
// each commit. No component bodies or application state cross the bridge.
import encoding.utf8
import hashish.internal.contracts

pub enum RenderKind {
	host
	component
	memo
}

pub struct RenderNode {
pub:
	depth           int
	kind            RenderKind
	name            string
	display_name    ?string
	key             ?string
	previous        bool
	worked          bool
	reused_children bool
}

// An unkeyed component and a component keyed by the empty string differ.
pub struct RenderKey {
pub:
	keyed bool
	key   string
}

struct RenderParent {
	visible bool
	memo    bool
	key     RenderKey
}

struct RenderRecord {
	name string
	key  RenderKey
}

fn render_name(name string) bool {
	return name.len <= 256 && utf8.validate_str(name) && !name.contains_any('\r\n')
		&& !name.contains_u8(0)
}

// Component names cannot contain a newline. Everything after the first
// newline belongs to the key, including empty strings and other newlines.
fn render_record(text string) !RenderRecord {
	if text.len > 1024 || !utf8.validate_str(text) || text.contains_u8(0)
		|| !public_text(text, []) { return error(page_unavailable) }
	at := text.index_u8(10)
	name := if at < 0 { text } else { text[..at] }
	if !render_name(name) { return error(page_unavailable) }
	if at < 0 { return RenderRecord{name, RenderKey{}} }
	return RenderRecord{name, RenderKey{true, text[at + 1..]}}
}

// Mounts count even without a work flag. A reused subtree cannot report
// work. A memo wrapper supplies its key to its immediate children.
pub fn render_events(nodes []RenderNode) ![]BrowserEvent {
	if nodes.len !in 1 .. 16385 { return error(page_unavailable) }
	mut parents := []RenderParent{len: 129}
	mut events := []BrowserEvent{}
	mut prior := -1
	for i, node in nodes {
		depth := node.depth
		if !contracts.render_depth(i == 0, depth, prior) { return error(page_unavailable) }
		prior = depth
		parent := if depth == 0 { RenderParent{visible: true} } else { parents[depth - 1] }
		mut key := RenderKey{}
		if contracts.render_inherit(depth == 0, parent.memo) {
			key = parent.key
		} else if raw := node.key {
			key = RenderKey{true, raw}
		}
		parents[depth] = RenderParent{
			visible: contracts.render_walk(parent.visible, node.previous, node.reused_children)
			memo: node.kind == .memo
			key: key
		}
		if !contracts.render_count(parent.visible, node.kind == .component, node.previous, node.worked) {
			continue
		}
		name := node.display_name or { node.name }
		if !render_name(name) || key.key.len > 1024 || !contracts.render_fit(events.len, 1, 0) {
			return error(page_unavailable)
		}
		text := if key.keyed { name + '\n' + key.key } else { name }
		render_record(text)!
		events << BrowserEvent{'render', text}
	}
	return events
}

struct RenderQueue {
mut:
	rows  map[string][]RenderKey
	total int
}

// Validation happens before the browser accepts a reply. There is a
// separate 64-event allowance for warnings, errors and console messages.
fn render_batch(events []BrowserEvent) ![]RenderRecord {
	if events.len > 4160 { return error(page_unavailable) }
	mut entries := []RenderRecord{}
	for event in events {
		if event.kind == 'render' {
			entries << render_record(event.text)!
		} else if event.kind !in ['log', 'error', 'exception', 'warning']
			|| event.text.len > 1024 || !utf8.validate_str(event.text) {
			return error(page_unavailable)
		}
	}
	if !contracts.render_fit(0, entries.len, events.len - entries.len) { return error(page_unavailable) }
	return entries
}

fn (mut q RenderQueue) append(records []RenderRecord) {
	for record in records { q.rows[record.name] << record.key }
	q.total += records.len
}

fn (mut q RenderQueue) take(name string) []RenderKey {
	keys := q.rows[name] or { return []RenderKey{} }
	q.rows.delete(name)
	q.total -= keys.len
	return keys
}

// Consume this component's keys since its last read. The page owns its
// observations and a linked page must still be signed in as the same user.
pub fn (b Browser) rendered(name string) ![]RenderKey {
	mut p := b.state
	allowed := if current := p.render_access { current() } else { true }
	p.lock.lock()
	defer { p.lock.unlock() }
	if !contracts.render_read(p.cases.active(), p.closed, allowed, !p.busy && render_name(name)) {
		return error(page_unavailable)
	}
	return p.renders.take(name)
}

pub fn (p OpenedPage) rendered(name string) ![]RenderKey {
	return p.browser.rendered(name)!
}
