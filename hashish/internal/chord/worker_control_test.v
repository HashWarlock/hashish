module chord

import hashish.internal.model { encode, parse_json }
import json2

fn test_worker_envelope_preserves_payload_and_skips_other_traffic() ! {
	for kind in ['start', 'shutdown', 'reload', 'started', 'ready', 'idle', 'fatal', 'reloaded',
		'reload_failed', 'future'] {
		payload := json2.Any({
			'kind': json2.Any(kind)
		})
		wire := encode(envelope(payload))
		assert wire == '{"chord.workers":{"kind":"' + kind + '"}}'
		assert encode(control_of(parse_json(wire)!) or { return error('missing payload') }) == encode(payload)
	}
	for text in ['null', 'false', '42', '""', '[]', '{}', '["p"]', '{"kind":"started"}',
		'{"chord":{"workers":{}}}', '{"Chord.workers":"unknown"}'] {
		if _ := control_of(parse_json(text)!) {
			assert false, 'claimed application traffic ' + text
		}
	}
	// The IPC discriminator checks the envelope only. An enclosed null
	// must remain distinguishable from an absent control message.
	for text in ['null', 'false', '"unknown"', '[]', '{}'] {
		raw := parse_json('{"unrelated":1,"chord.workers":' + text + '}')!
		assert encode(control_of(raw) or { return error('missing payload') }) == text
	}
}

fn test_worker_crossed_error_code_and_reason_table() ! {
	allowed := {
		'invalid':           ['args', 'params', 'member', 'host_address', 'reentrant', 'read_after_bulk',
			'cycle']
		'contract_mismatch': ['', 'updating']
		'forbidden':         ['', 'revoked']
		'gone':              ['']
		'not_ready':         ['']
		'released':          ['', 'ended', 'closed', 'settled', 'version', 'discarded']
		'too_large':         ['', 'part']
		'unavailable':       ['', 'locked', 'park_timeout', 'busy', 'storage_failed', 'undeclared',
			'version', 'reload_cycle']
		'aborted':           ['']
	}
	for code, reasons in allowed {
		for reason in reasons {
			problem := WorkerError{ message: 'message 🪐', code: code, reason: reason }
			wire := encode(crossed(problem))
			assert wire.contains('"code":"' + code + '"')
			assert wire.contains('"reason":') == (reason != '')
			assert uncrossed(parse_json(wire)!)! == problem
		}
	}
	plain := WorkerError{ message: 'plain' }
	assert encode(crossed(plain)) == '{"message":"plain"}'
	assert uncrossed(crossed(plain))! == plain
	assert encode(crossed(WorkerError{ message: 'plain', reason: 'closed' })) == '{"message":"plain"}'
	for fields in ['"code":"invalid"', '"code":"invalid","reason":"revoked"',
		'"code":"forbidden","reason":"closed"', '"code":"gone","reason":"version"',
		'"code":"released","reason":""', '"code":"released","reason":null',
		'"code":"released","reason":42', '"code":"released","reason":["closed"]', '"code":"future"',
		'"code":true', '"code":null', '"code":["invalid"]', '"reason":"closed"'] {
		assert uncrossed(parse_json('{"message":"plain",' + fields + '}')!)! == plain, fields
	}
}

fn test_worker_unprintable_error_keeps_readable_metadata() ! {
	bad := [u8(0xff)].bytestr()
	assert encode(crossed(WorkerError{ message: bad, code: 'invalid', reason: 'args' })) ==
		'{"message":"[an unprintable object]","code":"invalid","reason":"args"}'
	assert encode(crossed(WorkerError{ message: 'bad', code: bad, reason: 'args' })) ==
		'{"message":"bad"}'
	assert encode(crossed(WorkerError{ message: 'bad', code: 'invalid', reason: bad })) ==
		'{"message":"bad","code":"invalid"}'
	for raw in ['null', '1', '[]', '"oops"', '{}', '{"message":false}', '{"message":[1]}'] {
		if _ := uncrossed(parse_json(raw)!) {
			assert false, raw
		}
	}
	if _ := uncrossed(json2.Any({
		'message': json2.Any(bad)
	})) {
		assert false
	}
}

fn test_worker_report_roundtrip_all_object_fates_and_parked_causes() ! {
	mut objects := []WorkerObject{}
	for kind in ['restarted', 'ended', 'retried'] {
		objects << WorkerObject{ object: 'one.' + kind, kind: kind }
	}
	for kind in ['waiting', 'transient', 'broken', 'denied'] {
		objects << WorkerObject{
			object: 'two.' + kind
			kind:   'parked'
			cause:  WorkerCause{ kind: kind, error: WorkerError{ message: 'gone', code: 'unavailable' } }
		}
	}
	report := WorkerReport{
		plugins: WorkerChanges{ added: ['@z/two', '@a/one'], changed: ['@changed/b'], removed: ['@removed/c'] }
		failed:  [
			WorkerFailure{ plugin: '@a/y', error: WorkerError{ message: 'bad', code: 'invalid', reason: 'args' } },
			WorkerFailure{ plugin: '@a/z', error: WorkerError{ message: 'plain' } },
		]
		objects: objects
	}
	wire := encode(crossed_report(report)!)
	assert wire.count('"cause"') == 4
	assert wire.contains('{"object":"one.restarted","kind":"restarted"}')
	assert wire.contains('{"plugin":"@a/z","error":{"message":"plain"}}')
	assert uncrossed_report(parse_json(wire)!)! == report
	assert encode(crossed_report(WorkerReport{})!) ==
		'{"plugins":{"added":[],"changed":[],"removed":[]},"failed":[],"objects":[]}'
}

fn test_worker_report_drops_internals_and_wraps_unknown_parked_errors() ! {
	raw := parse_json('{
		"private":"hidden",
		"plugins":{"added":[],"changed":[],"removed":[],"stack":"hidden"},
		"failed":[{"plugin":"x","private":"hidden","error":{
			"message":"plain","code":"future","stack":"hidden","details":{"internal":"hidden"},"cause":"hidden"
		}}],
		"objects":[{"object":"x.one","kind":"ended","metadata":"hidden"},
			{"object":"x.two","kind":"parked","cause":{"kind":"waiting","private":"hidden",
			"error":{"message":"gone","code":"future","stack":"hidden","cause":{"message":"hidden"}}}}]
	}')!
	report := uncrossed_report(raw)!
	assert report.failed[0].error == WorkerError{ message: 'plain' }
	cause := report.objects[1].cause or { return error('missing cause') }
	assert cause == WorkerCause{ kind: 'waiting', error: WorkerError{ message: 'gone', code: 'unavailable' } }
	wire := encode(crossed_report(report)!)
	assert !wire.contains('hidden') && !wire.contains('future')
	assert wire.count('"cause"') == 1
}

fn test_worker_report_rejects_malformed_shapes() ! {
	empty := encode(crossed_report(WorkerReport{})!)
	for text in ['null', '{}', '[]', empty.replace('"added":[]', '"added":false'),
		empty.replace('"changed":[]', '"changed":[{}]'), empty.replace('"removed":[]', '"extra":[]'),
		empty.replace('"failed":[]', '"failed":[null]'),
		empty.replace('"failed":[]', '"failed":[{"plugin":"a","error":null}]'),
		empty.replace('"failed":[]', '"failed":[{"plugin":true,"error":{"message":"x"}}]'),
		empty.replace('"objects":[]', '"objects":{}')] {
		if _ := uncrossed_report(parse_json(text)!) {
			assert false, text
		}
	}
	for item in ['null', '{"kind":"ended"}', '{"object":"x","kind":"other"}',
		'{"object":"x","kind":"parked"}', '{"object":"x","kind":"parked","cause":null}',
		'{"object":"x","kind":"parked","cause":{"kind":"other","error":{"message":"x"}}}',
		'{"object":"x","kind":"ended","cause":{"kind":"waiting","error":{"message":"x"}}}'] {
		raw := empty.replace('"objects":[]', '"objects":[' + item + ']')
		if _ := uncrossed_report(parse_json(raw)!) {
			assert false, item
		}
	}
	for item in [WorkerObject{ kind: 'parked' }, WorkerObject{ kind: 'unknown' },
		WorkerObject{ kind: 'parked', cause: WorkerCause{ kind: 'other' } },
		WorkerObject{ kind: 'retried', cause: WorkerCause{ kind: 'waiting' } }] {
		if _ := crossed_report(WorkerReport{ objects: [item] }) {
			assert false
		}
	}
}
