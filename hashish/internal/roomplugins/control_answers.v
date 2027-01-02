module roomplugins

// Pi control/answer.ts. Call only with an already authorized, public
// view of the record. No file lookups or mutations at the display layer.
import json2
import time

pub struct ControlAnswer {
pub:
	lines  []string
	failed bool
}

fn control_lines(v json2.Any, key string) []string {
	return source_list(v, key).map(it.str())
}

fn failed_plugins(rows []json2.Any, labels map[string]string, prefix string) []string {
	mut names := []string{}
	mut lines := []string{}
	for row in rows {
		key := source_text(row, 'plugin')
		names << labels[key] or { key }
		lines << control_lines(row, 'lines').map('    ' + it)
	}
	lines.prepend(prefix + names.join(', '))
	return lines
}

fn apply_lines(record json2.Any, restart string, labels map[string]string) !ControlAnswer {
	if source_value(record, 'steps') !is []json2.Any { return error(source_invalid) }
	mut lines := []string{}
	mut failed := false
	for step in source_list(record, 'steps') {
		name := source_text(step, 'name')
		if source_value(step, 'hosts') !is []json2.Any { return error(source_invalid) }
		for host in source_list(step, 'hosts') {
			first := name + '  ' + source_text(host, 'host') + '  '
			match source_kind(host) {
				'reloaded' {
					if source_value(host, 'failed') !is []json2.Any { return error(source_invalid) }
					items := source_list(host, 'failed')
					if items.len == 0 {
						lines << first + 'reloaded'
					} else {
						failed = true
						lines << failed_plugins(items, labels, first + 'failed: ')
					}
				}
				'stopped' { lines << first + 'stopped' }
				'failed' {
					failed = true
					lines << first + 'failed'
					lines << control_lines(host, 'lines').map('    ' + it)
				}
				else { return error(source_invalid) }
			}
		}
		unreported := source_list(step, 'unreported')
		if unreported.len > 0 {
			failed = true
			lines << failed_plugins(unreported, labels, name + '  failed to build (no host ran it): ')
		}
	}
	stopped := source_value(record, 'stopped')
	if stopped !is json2.Null {
		failed = true
		lines << 'stopped at its ' + source_text(stopped, 'step') + ' step'
		lines << control_lines(stopped, 'lines').map('    ' + it)
	}
	files := control_lines(record, 'restartNeeded')
	if files.len > 0 {
		lines << 'restart needed: ' + files.join(', ') + ' (${restart} applies it once the checkout is installed and built)'
	}
	comparison := source_value(record, 'comparison')
	if source_kind(comparison) == 'not_compared' {
		for problem in source_list(comparison, 'failed') {
			lines << 'base not compared: ' + source_text(problem, 'base') + ': ' + source_text(problem, 'error')
		}
	}
	return ControlAnswer{lines, failed}
}

fn source_version(artifact json2.Any) string {
	match source_kind(artifact) {
		'npm' { return source_text(artifact, 'version') }
		'git' {
			ref := source_value(artifact, 'ref')
			if source_kind(ref) == 'tag' { return source_text(ref, 'name') }
			commit := source_text(artifact, 'commit')
			return if commit.len >= 7 { commit[..7] } else { commit }
		}
		else { return '' }
	}
}

fn source_pending(outcome json2.Any) bool {
	return source_kind(outcome) in ['pending', 'refused', 'failed']
}

fn outcome_line(label string, value json2.Any) !string {
	artifact := source_value(value, 'artifact')
	kind := source_kind(value)
	return match kind {
		'installed' { 'installed ${label} ' + source_version(artifact) }
		'updated' {
			'updated ${label} from ' + source_version(source_value(value, 'from')) + ' to ' + source_version(source_value(value, 'to'))
		}
		'removed' { 'removed ${label}' }
		'retried' {
			if artifact is json2.Null {
				'retried ${label}'
			} else {
				'retried ${label}: ' + source_version(artifact)
			}
		}
		'pending', 'failed', 'refused' { '${kind} ${label}: ' + source_text(value, 'why') }
		else { return error(source_invalid) }
	}
}

fn policy_origin(row json2.Any) string {
	origin := source_value(row, 'origin')
	return match source_kind(origin) {
		'file' { source_text(origin, 'path') }
		'registry' { source_text(origin, 'key') }
		'managed-preferences' { 'the managed preferences ' + source_text(origin, 'domain') }
		else { '' }
	}
}

fn source_requirement(value json2.Any) string {
	why := source_value(value, 'why')
	return match source_kind(why) {
		'base' { 'Pi needs it' }
		'admin' { 'the device policy requires it (' + policy_origin(why) + ')' }
		'admin_source' {
			'it comes from ' + source_key(why) + ', which the device policy lists (' + policy_origin(why) + ')'
		}
		'required_by' {
			source_text(why, 'parent') + ' needs it, required by ' + source_text(why, 'seed')
		}
		else { 'required' }
	}
}

fn source_locked(value json2.Any) string {
	by := source_value(value, 'by')
	return match source_kind(by) {
		'file' { 'set in ' + policy_origin(by) }
		'denied' { 'denied by the device policy (' + policy_origin(by) + ')' }
		'base' { 'always on: ' + source_text(by, 'reason') }
		else { 'locked' }
	}
}

fn switch_problem(refusal json2.Any) string {
	plugin := source_text(refusal, 'plugin')
	return match source_kind(refusal) {
		'also' { 'they need ' + control_lines(refusal, 'on').join(', ') + ' on too' }
		'identity' { source_text(refusal, 'words') }
		'unknown' { source_text(refusal, 'name') + ': ' + source_text(refusal, 'why') }
		'required' { plugin + ' is required: ' + source_requirement(refusal) }
		'locked' { plugin + ' is locked: ' + source_locked(refusal) }
		'blocked' {
			reason := source_value(refusal, 'reason')
			because := match source_kind(reason) {
				'denied' { 'is denied by the device policy (' + policy_origin(reason) + ')' }
				'locked' { 'is locked: ' + source_locked(reason) }
				'required' { 'is required: ' + source_requirement(reason) }
				else { 'is not installed' }
			}
			mut through := [plugin]
			through << control_lines(refusal, 'through')
			plugin + " can't be switched: " + through.last() + ' ' + because + ' (through ' + through.join(' → ') + ')'
		}
		else { 'refused' }
	}
}

fn source_answer(answer json2.Any, restart string) !ControlAnswer {
	kind := source_kind(answer)
	mut lines := []string{}
	mut failed := false
	match kind {
		'listed' {
			return ControlAnswer{[source_key(answer) + ' is a plugin source already'], false}
		}
		'refused', 'failed' {
			return ControlAnswer{[kind + ': ' + source_text(answer, 'why')], true}
		}
		'installed' {
			outcome := source_value(answer, 'outcome')
			lines << outcome_line(source_text(answer, 'label'), outcome)!
			failed = source_pending(outcome)
		}
		'changed' {
			if source_value(answer, 'sources') !is []json2.Any { return error(source_invalid) }
			changes := source_list(answer, 'sources')
			if changes.len == 0 { return ControlAnswer{['nothing to update'], false} }
			for item in changes {
				outcome := source_value(item, 'outcome')
				lines << outcome_line(source_text(item, 'label'), outcome)!
				if source_pending(outcome) { failed = true }
			}
			for item in source_list(answer, 'neededBy') {
				lines << source_text(item, 'plugin') + ' needs ' + source_text(item, 'requires') + ', which is gone'
			}
		}
		else { return error(source_invalid) }
	}
	rollout := source_value(answer, 'rollout')
	if source_kind(rollout) !in ['applied', 'none', 'owed'] { return error(source_invalid) }
	if source_kind(rollout) == 'owed' {
		lines << 'not rolled out yet: ' + source_text(rollout, 'why')
		failed = true
	}
	record := source_value(rollout, 'record')
	if record !is json2.Null {
		rollout_answer := apply_lines(record, restart, map[string]string{})!
		lines << rollout_answer.lines
		failed = failed || rollout_answer.failed
	}
	switched := source_value(answer, 'switched')
	if switched !is json2.Null {
		match source_kind(switched) {
			'refused' {
				for problem in source_list(switched, 'refusals') {
					lines << 'not turned on: ' + switch_problem(problem)
				}
				failed = true
			}
			'delivered', 'owed' {
				for item in source_list(switched, 'switched') {
					lines << source_text(item, 'plugin') + '  on'
				}
				if source_kind(switched) == 'owed' {
					lines << 'not turned on everywhere yet: ' + source_text(switched, 'why') + ' (Apply, or the same switch again)'
					failed = true
				}
			}
			else { return error(source_invalid) }
		}
	}
	if source_flag(answer, 'restartNeeded') {
		message := if kind == 'installed' { 'loads its native modules' } else { 'applies it' }
		lines << 'restart needed: ${restart} ${message}'
	}
	return ControlAnswer{lines, failed}
}

fn source_note(row json2.Any) !string {
	state := source_value(row, 'state')
	why := source_text(state, 'why')
	match source_kind(state) {
		'failed' {
			return "couldn't install: " + why + ' (pi-roam plugin retry ' + source_key(row) + ')'
		}
		'working' { return source_text(state, 'step') + '…' }
		'pending' { return 'pending: ' + why }
		'missing' { return 'its folder is gone' }
		'refused' { return 'refused: ' + why }
		'needs_pi_roam' {
			return 'needs Pi Roam ' + source_text(state, 'range') + ' (this is ' + source_text(state, 'runs') + ')'
		}
		'deps_changed' {
			if source_text(state, 'next') == 'apply' {
				return 'dependencies changed: run npm install in its folder, then Apply'
			}
			return 'dependencies installed: restart this Pi (a chord.external package changed its version, which Node keeps loaded)'
		}
		'ready' {}
		else { return error(source_invalid) }
	}
	result := source_value(source_value(row, 'update'), 'result')
	version := source_version(source_value(result, 'to'))
	return match source_kind(result) {
		'available' { 'update available: ' + version }
		'blocked' { version + ' needs Pi Roam ' + source_text(result, 'needs') }
		'failed' { "couldn't check: " + source_text(result, 'why') }
		else {
			if source_flag(row, 'pinned') { 'pinned' } else { '' }
		}
	}
}

fn source_width(text string) int {
	mut n := 0
	for r in text.runes() { n += if r > 65535 { 2 } else { 1 } }
	return n
}

fn source_listing_lines(data json2.Any) ![]string {
	if source_value(data, 'rows') !is []json2.Any { return error(source_invalid) }
	rows := source_list(data, 'rows')
	if rows.len > 256 { return error(source_invalid) }
	mut width := 0
	for row in rows {
		n := source_width(source_text(row, 'label'))
		if n > 4096 { return error(source_invalid) }
		if n > width { width = n }
	}
	mut lines := []string{}
	for row in rows {
		name := source_text(row, 'label')
		running := source_value(row, 'running')
		version := if running is json2.Null { '—' } else { source_version(running) }
		padding := 12 - source_width(version)
		extra := if padding > 0 { padding } else { 0 }
		text := name + ' '.repeat(width - source_width(name) + 2) + version + ' '.repeat(extra + 2) + source_note(row)!
		lines << text.trim_right(' \t\r\n')
	}
	return lines
}

fn restarted_text(data json2.Any) !string {
	if source_value(data, 'failed') !is []json2.Any { return error(source_invalid) }
	failures := source_list(data, 'failed')
	if failures.len == 0 { return 'The server restarted; your run goes on.' }
	mut details := []string{}
	for item in failures {
		n := source_value(item, 'at')
		if !source_uint(n) || n.i64() > 253402300799999 { return error(source_invalid) }
		iso := time.unix_milli(n.i64()).format_ss_milli().replace(' ', 'T') + 'Z'
		details << source_text(item, 'exit') + ' at ' + iso
	}
	word := if details.len == 1 { 'start' } else { 'starts' }
	return 'The server restarted, but ${details.len} ${word} died before it served (' + details.join(', ') +
		") and its supervisor started it again; the server's log says why: " + source_text(data, 'log') + '. Your run goes on.'
}

pub fn control_answer(kind string, text string, restart string, labels map[string]string) !ControlAnswer {
	data := source_body(text)!
	return match kind {
		'apply' { apply_lines(data, restart, labels)! }
		'change' { source_answer(data, restart)! }
		'list' { ControlAnswer{source_listing_lines(data)!, false} }
		'restart' { ControlAnswer{[restarted_text(data)!], false} }
		else { return error(source_invalid) }
	}
}
