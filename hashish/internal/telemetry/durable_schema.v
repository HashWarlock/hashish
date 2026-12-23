module telemetry

// Pi packages/durable/src/harness/telemetry.ts v1 (MIT, docs/vroom/PI-LICENSE).
// Only typed, bounded metadata crosses this boundary. There is no field for
// a prompt, result body, report payload, stack trace or error message.
import hashish.internal.schema { schema_integer }
import json2
import math

pub const durable_schema_version = 1

pub enum DurableSignalKind {
	start
	end
	event
	counter
	histogram
	up_down_counter
}

pub struct DurableSignal {
pub:
	kind       DurableSignalKind @[required]
	name       string            @[required]
	parent     string // owning span of an event
	attrs      map[string]json2.Any
	value      ?f64 // metric sample, including zero-duration observations
	unit       string
	status     string // optional end status
	error_code string // fixed phase failure code, never a diagnostic
}

// Host-owned registrations, independent of the observation. Tools must be
// approved names and call_ids must come from trusted opaque record addresses.
// Never derive a registration by copying an incoming attribute.
pub struct DurableRegistry {
pub:
	tasks       []string
	phases      []string
	extensions  []string
	tools       []string
	entry_kinds []string
	call_ids    []string
}

const durable_submit = 'pi.durable.submit'
const durable_phase = 'pi.durable.phase'

fn durable_registered(label string, allowed []string) bool {
	return label.len in 1 .. 129 && label[0].is_alnum()
		&& label.bytes().all(it.is_alnum() || it in [`.`, `-`, `_`]) && label in allowed
}

fn durable_attribute(name string, data json2.Any, registry DurableRegistry) bool {
	if name in ['entry.id', 'task.id', 'submission.id', 'conversation.id', 'answer.entry_id', 'attempt'] {
		id, problem := schema_integer(data)
		return problem == 0 && id > 0 && id <= 9007199254740991
	}
	if name == 'resumed' { return data is bool }
	if data !is string { return false }
	return match name {
		'submission.type' { data in ['input', 'write', 'continue'] }
		'result' { data in ['queued', 'placed', 'done'] }
		'kind' { data in ['run', 'abort'] }
		'status' { data in ['done', 'unanswered'] }
		'type' {
			data in ['storage_failed', 'task_faulted', 'task_interrupted', 'migration_failed',
				'task_outdated', 'task_error', 'extension_error', 'host_error', 'listener_error']
		}
		'reason' {
			data in ['threw', 'restart_limit', 'interrupted', 'missing_task', 'task_too_old',
				'migration_failed']
		}
		'outcome' {
			data in ['waiting', 'sleeping', 'done', 'faulted', 'aborted']
				|| (data.starts_with('next=') && durable_registered(data[5..], registry.phases))
		}
		'entry.kind' { durable_registered(data, registry.entry_kinds) }
		'task.name', 'task' { durable_registered(data, registry.tasks) }
		'tool.name' { durable_registered(data, registry.tools) }
		'tool.call_id' { durable_registered(data, registry.call_ids) }
		'phase' { durable_registered(data, registry.phases) }
		'extension' { durable_registered(data, registry.extensions) }
		else { false }
	}
}

fn (s DurableSignal) fields(required []string, optional []string, registry DurableRegistry) bool {
	if s.attrs.len < required.len || s.attrs.len > required.len + optional.len { return false }
	for name in required {
		if name !in s.attrs { return false }
	}
	for name, data in s.attrs {
		if (name !in required && name !in optional) || !durable_attribute(name, data, registry) {
			return false
		}
	}
	return true
}

fn (s DurableSignal) valid_durable(registry DurableRegistry) bool {
	if s.kind != .event && s.parent != '' { return false }
	if s.kind != .end && (s.status != '' || s.error_code != '') { return false }
	if s.kind != .histogram && s.unit != '' { return false }
	if s.kind in [.start, .end, .event] && s.value != none { return false }
	match s.kind {
		.start {
			return match s.name {
				durable_submit { s.fields(['submission.type', 'conversation.id'], [], registry) }
				durable_phase {
					s.fields(['task.id', 'task.name', 'phase', 'kind', 'resumed'], ['attempt'], registry)
				}
				else { false }
			}
		}
		.end {
			if s.status !in ['', 'ok', 'error'] { return false }
			if s.error_code != '' && (s.name != durable_phase || s.status != 'error'
				|| s.error_code !in ['task_faulted', 'task_failed', 'task_orphaned']) {
				return false
			}
			// setAttributes accepts any subset of the span's end fields.
			return match s.name {
				durable_submit { s.fields([], ['submission.id', 'result'], registry) }
				durable_phase { s.fields([], ['outcome', 'tool.name', 'tool.call_id'], registry) }
				else { false }
			}
		}
		.event {
			if s.parent !in [durable_submit, durable_phase] { return false }
			return match s.name {
				'pi.durable.entry' { s.fields(['entry.id', 'entry.kind'], [], registry) }
				'pi.durable.report' {
					s.fields(['type'], ['reason', 'extension', 'task.id'], registry)
				}
				'pi.durable.submission' {
					s.fields(['submission.id', 'status'], ['answer.entry_id'], registry)
				}
				'pi.durable.checkpoint' {
					s.parent == durable_phase && s.fields(['phase'], [], registry)
				}
				'pi.durable.replay' {
					s.parent == durable_phase && s.fields(['tool.name'], [], registry)
				}
				else { false }
			}
		}
		.counter, .histogram, .up_down_counter {
			n := s.value or { return false }
			return match s.kind {
				.counter {
					s.name == 'pi.durable.reports' && n == 1 && s.fields(['type'], [], registry)
				}
				.histogram {
					s.name == 'pi.durable.phase.duration' && s.unit == 'ms' && n >= 0
						&& !math.is_inf(n, 0) && s.fields(['task', 'phase', 'outcome'], [], registry)
				}
				.up_down_counter {
					s.name == 'pi.durable.tasks.active' && n in [f64(-1), 1]
						&& s.fields(['task'], [], registry)
				}
				else { false }
			}
		}
	}
}

// validate_durable validates one observation. It never records or echoes it.
pub fn validate_durable(signal DurableSignal, registry DurableRegistry) ! {
	if !signal.valid_durable(registry) {
		return error('Invalid durable telemetry')
	}
}
