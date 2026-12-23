module telemetry

import json2
import math

struct DurableFixture {
	revision string
	version  int
	cases    []DurableProbe
}

struct DurableProbe {
	signal   DurableSignal
	accepted bool
}

fn durable_test_registry() DurableRegistry {
	return DurableRegistry{
		tasks:       ['pi.generation', 'pi.tool']
		phases:      ['prepare', 'request', 'call', 'execute']
		extensions:  ['example']
		tools:       ['outer']
		entry_kinds: ['pi.user']
		call_ids:    ['call-1']
	}
}

fn durable_rejected(s DurableSignal, registry DurableRegistry) {
	validate_durable(s, registry) or {
		assert err.msg() == 'Invalid durable telemetry'
		return
	}
	assert false, 'Unexpectedly accepted a durable telemetry probe'
}

fn test_durable_vocabulary_matches_pinned_declarations_and_recordings() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/telemetry/testdata/pi-durable-telemetry.json').to_string()
	fixture := json2.decode[DurableFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.version == durable_schema_version
	assert fixture.cases.len == 386
	registry := durable_test_registry()
	mut recorded := 0
	mut shapes := map[string]bool{}
	for i, probe in fixture.cases {
		s := probe.signal
		validate_durable(s, registry) or {
			assert err.msg() == 'Invalid durable telemetry'
			assert !probe.accepted, 'Unexpected denial at probe ' + i.str()
			continue
		}
		assert probe.accepted, 'Unexpected approval at probe ' + i.str()
		recorded++
		shapes[s.kind.str() + '/' + s.name + '/' + s.parent] = true
		durable_rejected(DurableSignal{ ...s, name: 'pi.durable.unknown' }, registry)
		durable_rejected(DurableSignal{ ...s, parent: 'unregistered' }, registry)
		mut attrs := s.attrs.clone()
		attrs['error.message'] = 'private details'
		durable_rejected(DurableSignal{ ...s, attrs: attrs }, registry)
	}
	assert shapes.len == 15
	assert recorded == 84
}

fn test_durable_positive_safe_record_ids_and_attempt_counts() {
	registry := durable_test_registry()
	for name in ['entry.id', 'submission.id', 'conversation.id', 'task.id', 'answer.entry_id',
		'attempt'] {
		for valid in [json2.Any(1), u8(1), u16(2), u32(3), i64(9007199254740991),
			u64(9007199254740991), f64(9007199254740991), f32(1.0)] {
			assert durable_attribute(name, valid, registry)
		}
		for invalid in [json2.Any(0), -1, false, '1', json2.null, i64(9007199254740992),
			u64(9007199254740992), max_u64, math.nan(), math.inf(1), math.inf(-1), 1.5] {
			assert !durable_attribute(name, invalid, registry)
		}
	}
}

fn test_durable_registration_is_required_even_for_syntactically_valid_labels() {
	registry := durable_test_registry()
	for name, label in {
		'entry.kind':   'pi.user'
		'task.name':    'pi.generation'
		'task':         'pi.generation'
		'phase':        'prepare'
		'tool.name':    'outer'
		'extension':    'example'
		'tool.call_id': 'call-1'
		'outcome':      'next=request'
	} {
		assert durable_attribute(name, label, registry)
		assert !durable_attribute(name, label, DurableRegistry{})
		for value in ['', 'unapproved', 'private-token', 'nested\nbody', 'next=private', 'next=',
			'next=prepare/extra'] {
			assert !durable_attribute(name, value, registry)
		}
	}
	for label in ['', '/path', 'a b', 'a\nb', 'a\x00b', 'a\u202eb', 'a@b', 'ü', 'a'.repeat(129)] {
		assert !durable_registered(label, [label])
	}
	bound := 'x'.repeat(128)
	assert durable_registered(bound, [bound])
	assert !durable_attribute('tool.name', 'prepare', registry)
	assert !durable_attribute('outcome', 'next=outer', registry)
	assert !durable_attribute('unknown', 'pi.user', registry)
}

fn test_durable_span_boundaries_and_partial_updates() ! {
	registry := durable_test_registry()
	finish := DurableSignal{ kind: .end, name: durable_phase }
	for outcome in ['waiting', 'sleeping', 'done', 'faulted', 'aborted', 'next=execute'] {
		validate_durable(DurableSignal{
			...finish
			attrs: {
				'outcome': json2.Any(outcome)
			}
		}, registry)!
	}
	for code in ['task_failed', 'task_faulted', 'task_orphaned'] {
		validate_durable(DurableSignal{ ...finish, status: 'error', error_code: code }, registry)!
		durable_rejected(DurableSignal{ ...finish, status: 'ok', error_code: code }, registry)
	}
	validate_durable(DurableSignal{ ...finish, status: 'ok' }, registry)!
	validate_durable(DurableSignal{ ...finish, name: durable_submit, status: 'error' }, registry)!
	checkpoint := DurableSignal{
		kind:   .event
		name:   'pi.durable.checkpoint'
		parent: durable_phase
		attrs:  {
			'phase': json2.Any('execute')
		}
	}
	replay := DurableSignal{
		kind:   .event
		name:   'pi.durable.replay'
		parent: durable_phase
		attrs:  {
			'tool.name': json2.Any('outer')
		}
	}
	for item in [checkpoint, replay] {
		validate_durable(item, registry)!
		durable_rejected(DurableSignal{ ...item, parent: '' }, registry)
		durable_rejected(DurableSignal{ ...item, parent: durable_submit }, registry)
		durable_rejected(DurableSignal{ ...item, status: 'ok' }, registry)
	}
	for invalid in [
		DurableSignal{ ...finish, value: 0.0 },
		DurableSignal{ ...finish, unit: 'ms' },
		DurableSignal{ ...finish, status: 'private' },
		DurableSignal{ ...finish, status: 'error', error_code: 'private' },
		DurableSignal{
			...finish
			attrs: {
				'outcome': json2.Any('next=unapproved')
			}
		},
		DurableSignal{
			...finish
			attrs: {
				'tool.call_id': json2.Any('unapproved')
			}
		},
		DurableSignal{
			...finish
			attrs: {
				'task.id': json2.Any(1)
			}
		},
		DurableSignal{
			...finish
			name:  durable_submit
			attrs: {
				'phase': json2.Any('prepare')
			}
		},
		DurableSignal{ ...finish, name: durable_submit, status: 'error', error_code: 'task_failed' },
	] {
		durable_rejected(invalid, registry)
	}
}

fn test_durable_metrics_have_fixed_dimensions_units_and_finite_samples() ! {
	registry := durable_test_registry()
	latency := DurableSignal{
		kind:  .histogram
		name:  'pi.durable.phase.duration'
		unit:  'ms'
		value: 0.0
		attrs: {
			'task':    json2.Any('pi.generation')
			'phase':   'prepare'
			'outcome': 'next=request'
		}
	}
	active := DurableSignal{
		kind:  .up_down_counter
		name:  'pi.durable.tasks.active'
		value: -1.0
		attrs: {
			'task': json2.Any('pi.tool')
		}
	}
	reports := DurableSignal{
		kind:  .counter
		name:  'pi.durable.reports'
		value: 1.0
		attrs: {
			'type': json2.Any('storage_failed')
		}
	}
	for obs in [latency, active, reports] {
		validate_durable(obs, registry)!
		for n in [math.nan(), math.inf(1), math.inf(-1), -1.5] {
			durable_rejected(DurableSignal{ ...obs, value: n }, registry)
		}
		mut attrs := obs.attrs.clone()
		attrs['task.id'] = 42
		durable_rejected(DurableSignal{ ...obs, attrs: attrs }, registry)
		durable_rejected(DurableSignal{ ...obs, value: none }, registry)
		durable_rejected(DurableSignal{ ...obs, unit: 's' }, registry)
	}
	for n in [0.0, -2.0, 2.0, 0.25] {
		durable_rejected(DurableSignal{ ...reports, value: n }, registry)
		durable_rejected(DurableSignal{ ...active, value: n }, registry)
	}
	durable_rejected(DurableSignal{ ...latency, kind: .counter }, registry)
	durable_rejected(DurableSignal{ ...active, kind: .counter }, registry)
	durable_rejected(DurableSignal{ ...reports, kind: .up_down_counter }, registry)
}
