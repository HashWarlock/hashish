module engine

import json2

fn test_only_cancellation_of_our_claim_counts_as_a_phase() {
	mut phase := RoomPhase{
		actor:       'mapper@reader'
		attempt:     2
		claimed_at:  '2023-11-14T22:13:20.000Z'
		lease_until: 1700000090000
	}
	mut task := {
		'actor':     json2.Any(phase.actor)
		'status':    json2.Any('aborted')
		'attempt':   json2.Any(2)
		'updatedAt': json2.Any('2023-11-14T22:14:49.999Z')
	}
	assert phase.interrupted(task)
	for invalid in ['2023-11-14T22:13:19.999Z', '2023-11-14T22:14:50.000Z', '2023-11-14T22:14:50.001Z',
		'missing'] {
		task['updatedAt'] = invalid
		assert !phase.interrupted(task)
	}
	task['updatedAt'] = '2023-11-14T22:14:50.001Z'
	phase.lease_until = 1700000180000
	assert phase.interrupted(task)
	task['updatedAt'] = '2023-11-14T22:16:20.000Z'
	assert !phase.interrupted(task)
	task['updatedAt'] = phase.claimed_at
	assert phase.interrupted(task)
	task['actor'] = 'mapper@other'
	assert !phase.interrupted(task)
	task['actor'] = phase.actor
	task['attempt'] = 3
	assert !phase.interrupted(task)
	task['attempt'] = 2
	task['status'] = 'pending'
	assert !phase.interrupted(task)
}
