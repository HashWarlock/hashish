module chord

// Worker IPC control, ported from packages/chord/src/node/workers/control.ts
// and data/errors.ts (MIT, see docs/vroom/PI-LICENSE).
import encoding.utf8
import hashish.internal.model { field, str_field, strings_any }
import json2

const worker_envelope = 'chord.workers'

// Label the payload without changing its shape. On this channel a byte
// frame is carried separately by IpcLink.
pub fn envelope(message json2.Any) json2.Any {
	return {
		worker_envelope: message
	}
}

// Only discriminate the envelope, exactly as the trusted local IPC protocol
// does. A present null is distinct from no envelope. Callers validate the
// payload for their direction and lifecycle state before acting on it.
pub fn control_of(raw json2.Any) ?json2.Any {
	if raw !is map[string]json2.Any { return none }
	return raw.as_map()[worker_envelope] or { return none }
}

// Supply only the message intended for the peer. A plain error has no code.
// Neither a V error's internal numeric code nor a plugin's own error codes,
// details, causes or stacks are fields of this boundary type.
pub struct WorkerError {
pub:
	message string
	code    string
	reason  string
}

// The protocol 5 ChordError table. Only invalid requires a reason.
fn worker_error_pair(code string, reason string) bool {
	return match code {
		'invalid' {
			reason in ['args', 'params', 'member', 'host_address', 'reentrant', 'read_after_bulk',
				'cycle']
		}
		'contract_mismatch' { reason in ['', 'updating'] }
		'forbidden' { reason in ['', 'revoked'] }
		'gone', 'not_ready', 'aborted' { reason == '' }
		'released' { reason in ['', 'ended', 'closed', 'settled', 'version', 'discarded'] }
		'too_large' { reason in ['', 'part'] }
		'unavailable' {
			reason in ['', 'locked', 'park_timeout', 'busy', 'storage_failed', 'undeclared', 'version',
				'reload_cycle']
		}
		else { false }
	}
}

// A readable code can still cross if the message is unprintable. Type
// recovery belongs to the receiving side, which may speak another version.
pub fn crossed(problem WorkerError) json2.Any {
	message := if utf8.validate_str(problem.message) {
		problem.message
	} else {
		'[an unprintable object]'
	}
	mut result := {
		'message': json2.Any(message)
	}
	if problem.code != '' && utf8.validate_str(problem.code) {
		result['code'] = problem.code
		if problem.reason != '' && utf8.validate_str(problem.reason) {
			result['reason'] = problem.reason
		}
	}
	return result
}

// Recover a known ChordError or preserve only the plain error message.
// Explicit null, empty and non-string reasons are not omitted reasons.
pub fn uncrossed(raw json2.Any) !WorkerError {
	if raw !is map[string]json2.Any { return error('Invalid worker error') }
	value := raw.as_map()
	message := str_field(value, 'message')
	if field(value, 'message') !is string || !utf8.validate_str(message) {
		return error('Invalid worker error message')
	}
	code := str_field(value, 'code')
	reason := str_field(value, 'reason')
	if (reason == '' && 'reason' in value) || !worker_error_pair(code, reason) {
		return WorkerError{ message: message }
	}
	return WorkerError{ message: message, code: code, reason: reason }
}

pub struct WorkerChanges {
pub:
	added   []string
	changed []string
	removed []string
}

pub struct WorkerFailure {
pub:
	plugin string
	error  WorkerError
}

pub struct WorkerCause {
pub:
	kind  string
	error WorkerError
}

pub struct WorkerObject {
pub:
	object string
	kind   string
	cause  ?WorkerCause
}

pub struct WorkerReport {
pub:
	plugins WorkerChanges
	failed  []WorkerFailure
	objects []WorkerObject
}

// A parked object's cause describes the failing stage, independently of
// the ChordError code. No other object fate has a cause.
fn (item WorkerObject) check_fate() ! {
	if cause := item.cause {
		if item.kind != 'parked' || cause.kind !in ['transient', 'broken', 'waiting', 'denied'] {
			return error('Invalid worker object cause')
		}
	} else if item.kind !in ['restarted', 'ended', 'retried'] {
		return error('Invalid worker object fate')
	}
}

// Project the public fields at every level. Never serialize a native error
// or an arbitrary map of plugin-provided metadata.
pub fn crossed_report(report WorkerReport) !json2.Any {
	plugins := {
		'added':   json2.Any(strings_any(report.plugins.added))
		'changed': json2.Any(strings_any(report.plugins.changed))
		'removed': json2.Any(strings_any(report.plugins.removed))
	}
	mut failed := []json2.Any{cap: report.failed.len}
	for failure in report.failed {
		failed << json2.Any({
			'plugin': json2.Any(failure.plugin)
			'error':  crossed(failure.error)
		})
	}
	mut objects := []json2.Any{cap: report.objects.len}
	for item in report.objects {
		item.check_fate()!
		mut value := {
			'object': json2.Any(item.object)
			'kind':   json2.Any(item.kind)
		}
		if cause := item.cause {
			value['cause'] = json2.Any({
				'kind':  json2.Any(cause.kind)
				'error': crossed(cause.error)
			})
		}
		objects << json2.Any(value)
	}
	result := json2.Any({
		'plugins': json2.Any(plugins)
		'failed':  json2.Any(failed)
		'objects': json2.Any(objects)
	})
	link_check_json(result)!
	return result
}

fn worker_change_list(plugins map[string]json2.Any, key string) ![]string {
	items := field(plugins, key)
	if items !is []json2.Any { return error('Invalid worker plugin list') }
	mut names := []string{cap: items.as_array().len}
	for name in items.as_array() {
		if name !is string { return error('Invalid worker plugin name') }
		names << name.str()
	}
	return names
}

fn worker_object(raw json2.Any) !WorkerObject {
	if raw !is map[string]json2.Any { return error('Invalid worker object') }
	value := raw.as_map()
	if field(value, 'object') !is string { return error('Invalid worker object label') }
	mut cause := ?WorkerCause(none)
	if 'cause' in value {
		item := field(value, 'cause')
		if item !is map[string]json2.Any { return error('Invalid worker object cause') }
		problem := uncrossed(field(item.as_map(), 'error'))!
		// Parked objects always carry a ChordError, even if the other
		// end sent a plain error or a code this version does not know.
		cause = WorkerCause{
			kind:  str_field(item.as_map(), 'kind')
			error: if problem.code == '' {
				WorkerError{ message: problem.message, code: 'unavailable' }
			} else {
				problem
			}
		}
	}
	result := WorkerObject{
		object: str_field(value, 'object')
		kind:   str_field(value, 'kind')
		cause:  cause
	}
	result.check_fate()!
	return result
}

pub fn uncrossed_report(raw json2.Any) !WorkerReport {
	link_check_json(raw)!
	if raw !is map[string]json2.Any { return error('Invalid worker report') }
	value := raw.as_map()
	plugins := field(value, 'plugins')
	failures := field(value, 'failed')
	fates := field(value, 'objects')
	if plugins !is map[string]json2.Any || failures !is []json2.Any || fates !is []json2.Any {
		return error('Invalid worker report')
	}
	changes := WorkerChanges{
		added:   worker_change_list(plugins.as_map(), 'added')!
		changed: worker_change_list(plugins.as_map(), 'changed')!
		removed: worker_change_list(plugins.as_map(), 'removed')!
	}
	mut failed := []WorkerFailure{cap: failures.as_array().len}
	for entry in failures.as_array() {
		if entry !is map[string]json2.Any || field(entry.as_map(), 'plugin') !is string {
			return error('Invalid failed worker plugin')
		}
		failed << WorkerFailure{
			plugin: str_field(entry.as_map(), 'plugin')
			error:  uncrossed(field(entry.as_map(), 'error'))!
		}
	}
	mut objects := []WorkerObject{cap: fates.as_array().len}
	for entry in fates.as_array() { objects << worker_object(entry)! }
	return WorkerReport{ plugins: changes, failed: failed, objects: objects }
}
