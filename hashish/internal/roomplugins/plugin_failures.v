module roomplugins

// Pi Roam src/plugin-failures.ts. Keep this per server, under the host's
// serialization lock. Page clients receive a restricted reporting handle,
// never this control object or its worker and publication methods.
import encoding.utf8
import hashish.internal.contracts

const report_denied = 'Plugin report unavailable'

pub struct FailedPlugin {
pub:
	plugin string
	lines  []string
}

pub struct FailureHost {
pub:
	kind    string
	session string
}

pub struct HostFailures {
pub:
	host   FailureHost
	failed []FailedPlugin
	// An unchanged host keeps its stamp across reports from other hosts.
	stamp i64
}

pub struct FailureView {
pub:
	revision i64
	hosts    []HostFailures
	failing  []string
	loads    []FailedPlugin
}

pub struct PublishedScripts {
pub:
	added   []string
	changed []string
	removed []string
}

pub struct ReportAccess {
pub:
	active     bool
	person     bool
	owner      bool
	generation i64
}

pub fn (access ReportAccess) allows(bound i64) bool {
	return contracts.failure_owner(access.active, access.person, access.owner, bound, access.generation)
}

// Accept normalized public text only. Foreign exceptions, secrets and
// stack extraction stay at the binding. Preserve line boundaries.
pub fn failure_lines(message string, code string, unprintable string) ![]string {
	if unprintable != '' {
		if unprintable !in ['object', 'function', 'string', 'number', 'boolean', 'symbol', 'undefined',
			'bigint'] {
			return error(report_denied)
		}
		return ['[an unprintable ${unprintable}]']
	}
	if code.len > 64 || !code.bytes().all(it.is_alnum() || it in [45, 95]) || message.len > 8192 {
		return error(report_denied)
	}
	text := if code == '' { message } else { '${code}: ${message}' }
	return text.split('\n')
}

pub fn failure_label(value string) bool {
	if value.len == 0 || value.len > 256 || value.split('/').len > 10 { return false }
	for part in value.split('/') {
		if part in ['', '.', '..'] || !part.bytes().all(it.is_alnum() || it in [45, 46, 64, 95]) {
			return false
		}
	}
	return true
}

fn freeze_failures(items []FailedPlugin) []FailedPlugin {
	return items.map(FailedPlugin{it.plugin, it.lines.clone()})
}

// Worker reports can name human-readable entries (for example,
// "refused by 1"). These are display labels, never routing keys.
fn diagnostic_label(label string) bool {
	return label.len <= 256 && label.trim_space() == label && failure_label(label.replace(' ', '-'))
}

fn check_failures(items []FailedPlugin) ! {
	if items.len > 256 { return error(report_denied) }
	mut total := 0
	for row in items {
		if !diagnostic_label(row.plugin) || row.lines.len < 1 || row.lines.len > 64 {
			return error(report_denied)
		}
		for line in row.lines {
			if !contracts.failure_budget(total, line.len, 65536) || line.len > 2048
				|| !utf8.validate_str(line) || line.bytes().any(it < 32 || it == 127)
				|| line.to_lower().contains('bearer ') {
				return error(report_denied)
			}
			total += line.len
		}
	}
}

@[noinit]
pub struct PluginFailures {
mut:
	revision     i64
	entries      []HostFailures
	incarnations map[string]i64
	served       map[string]bool
	started      bool
	builds       []FailedPlugin
	loaded       []FailedPlugin
}

pub fn plugin_failures() PluginFailures {
	return PluginFailures{}
}

fn (b PluginFailures) index(kind string, session string) int {
	for i, row in b.entries {
		if row.host.kind == kind && row.host.session == session { return i }
	}
	return -1
}

fn (b PluginFailures) advance(changed bool) !i64 {
	next := contracts.failure_revision(b.revision, changed)
	if next < 0 { return error(report_denied) }
	return next
}

fn (mut b PluginFailures) report_base(kind string, items []FailedPlugin) ! {
	i := b.index(kind, '')
	changed := i < 0 || b.entries[i].failed != items
	next := b.advance(changed)!
	if !changed { return }
	entry := HostFailures{FailureHost{kind, ''}, freeze_failures(items), next}
	if i >= 0 {
		b.entries[i] = entry
	} else {
		b.entries.insert(if kind == 'web' && b.index('server', '') >= 0 { 1 } else { 0 }, entry)
	}
	b.revision = next
}

pub fn (mut b PluginFailures) server_reported(items []FailedPlugin) ! {
	check_failures(items)!
	b.report_base('server', items)!
}

fn visible_loads(builds []FailedPlugin, loaded []FailedPlugin) []FailedPlugin {
	mut blocked := map[string]bool{}
	for failure in builds { blocked[failure.plugin] = true }
	mut result := []FailedPlugin{}
	for failure in loaded {
		if contracts.failure_visible(true, failure.plugin in blocked) { result << failure }
	}
	return result
}

fn (mut b PluginFailures) show_web(builds []FailedPlugin, next []FailedPlugin) ! {
	mut web := builds.clone()
	web << visible_loads(builds, next)
	b.report_base('web', web)!
	b.builds = freeze_failures(builds)
	b.loaded = freeze_failures(next)
}

pub fn (mut b PluginFailures) web_started(served []string, failed []FailedPlugin) ! {
	if b.started { return }
	b.publish_web(true, failed, PublishedScripts{ added: served })!
}

pub fn (mut b PluginFailures) web_reported(failed []FailedPlugin, published PublishedScripts) ! {
	b.publish_web(false, failed, published)!
}

fn (mut b PluginFailures) publish_web(first bool, failed []FailedPlugin, delta PublishedScripts) ! {
	check_failures(failed)!
	mut current := b.served.clone()
	mut changed := map[string]bool{}
	for list in [delta.added, delta.removed, delta.changed] {
		if list.len > 512 { return error(report_denied) }
		for key in list {
			if !failure_label(key) || key in changed { return error(report_denied) }
			changed[key] = true
		}
	}
	for key in delta.added { current[key] = true }
	for key in delta.removed { current.delete(key) }
	if current.len > 512 { return error(report_denied) }
	mut keep := []FailedPlugin{}
	for failure in b.loaded {
		k := failure.plugin
		if contracts.failure_retain(first, k in current, k in delta.added, k in delta.changed, k in delta.removed) {
			keep << failure
		}
	}
	b.show_web(failed, keep)!
	b.started = true
	b.served = current.move()
}

// Resolve the actor from the connection. No field on the request can
// supply authority. Check the complete batch before changing any entry.
pub fn (mut b PluginFailures) page_failed(items []FailedPlugin, bound i64, access ReportAccess) ![]FailedPlugin {
	if !access.allows(bound) { return error(report_denied) }
	check_failures(items)!
	if items.any(!failure_label(it.plugin)) { return error(report_denied) }
	mut kept := b.loaded.clone()
	mut news := []FailedPlugin{}
	mut index := map[string]int{}
	for i, old in kept { index[old.plugin] = i }
	for item in items {
		k := item.plugin
		i := index[k] or { -1 }
		same := i >= 0 && kept[i].lines == item.lines
		if !contracts.failure_accept(b.started, k in b.served, same) { continue }
		if i < 0 {
			index[k] = kept.len
			kept << item
		} else {
			kept[i] = item
		}
		news << item
	}
	if news.len != 0 {
		check_failures(kept)!
		b.show_web(b.builds, kept)!
	}
	return freeze_failures(news)
}

pub fn (mut b PluginFailures) worker(session string, kind string, generation i64, failed []FailedPlugin) ! {
	op := ['ready', 'reloaded', 'runs', 'exited'].index(kind) + 1
	if op == 0 || generation < 1 || !failure_label(session) || (op >= 3 && failed.len > 0) {
		return error(report_denied)
	}
	check_failures(failed)!
	i := b.index('session', session)
	same := i >= 0 && b.entries[i].failed == failed
	action := contracts.failure_worker(op, b.incarnations[session], generation, same, i == b.entries.len - 1)
	if action == 0 { return }
	if action == 1 {
		b.incarnations[session] = generation
		return
	}
	if action == 2 && i < 0 && b.incarnations.len >= 256 { return error(report_denied) }
	next := b.advance(true)!
	row := HostFailures{FailureHost{'session', session}, freeze_failures(failed), next}
	if action == 4 {
		b.entries.delete(i)
		b.incarnations.delete(session)
	} else if action == 2 {
		if i >= 0 { b.entries.delete(i) }
		b.entries << row
		b.incarnations[session] = generation
	} else {
		b.entries[i] = row
	}
	b.revision = next
}

pub fn (b PluginFailures) snapshot() FailureView {
	mut entries := []HostFailures{}
	mut names := []string{}
	for row in b.entries {
		entries << HostFailures{row.host, freeze_failures(row.failed), row.stamp}
		if row.host.kind == 'session' { continue }
		for issue in row.failed {
			if issue.plugin !in names { names << issue.plugin }
		}
	}
	return FailureView{b.revision, entries, names, freeze_failures(visible_loads(b.builds, b.loaded))}
}
