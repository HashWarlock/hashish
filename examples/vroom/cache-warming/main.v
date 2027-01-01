module main

import hashish

// Offline session loop. The provider and its grant are synthetic. In a
// host, refresh the offer after resolving auth in the provider adapter.
fn main() {
	model := hashish.VroomCacheOffer{
		harness:     'release-review'
		provider:    'demo'
		model:       'notes'
		approved:    true
		warm:        true
		seconds:     300
		bound:       true
		revision:    '1'
		destination: 'local'
		input:       3000000
		output:      15000000
		read:        300000
		write:       3750000
	}
	live := hashish.VroomCacheLive{
		offer:    model
		messages: ['Review the release plan.', 'Ready for review.']
		running:  true
	}
	mut worker := hashish.vroom_cache_worker()
	defer { worker.close() }
	receipt := worker.sent(0, hashish.VroomCacheRequest{
		model:    model
		session:  'release'
		messages: live.messages[..1]
	})
	worker.answer(1200, receipt, 'stop', hashish.VroomCacheUsage{ read: 500000 }, live)
	due := worker.status().wake_at
	assert due == 270000
	first := worker.tick(due, live) or { panic('missing refresh') }
	dispatch := worker.authorize(due + 10, first, live) or { panic('dispatch denied') }
	assert dispatch.messages.len == 1 && dispatch.disable_continuation
	println('Refresh due at ${due} ms. Output limit ${dispatch.max_tokens} token. Retries ${dispatch.max_retries}.')
	assert worker.reply(due + 200, first, 'stop', model.harness)
	assert !worker.reply(due + 201, first, 'stop', model.harness)
	next := worker.status().wake_at
	assert next == 540000
	second := worker.tick(next, live) or { panic('missing second refresh') }
	revoked := hashish.VroomCacheLive{
		...live
		offer: hashish.VroomCacheOffer{ ...model, approved: false }
	}
	assert worker.authorize(next + 10, second, revoked) == none
	assert !worker.status().active
	println('Usage recorded once. Access revoked before the next send. Worker stopped.')
}
