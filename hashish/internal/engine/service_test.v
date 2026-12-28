module engine

import os

fn test_background_service_binding_and_process_inputs() {
	source := MapSource{
		root:    os.getwd()
		product: 'dispatch'
		host:    Host{ path: 'reviewed policy.json', actor: 'mapper', user: 'subject1', approval: 'approved', publish: 'never' }
	}
	plan := service_plan(MapSession{[source]})
	assert plan.binding.len == 64
	assert plan.args == ['vroom', 'server', '--root=' + source.root, '--policy=reviewed policy.json']
	assert plan.env['HASHSTACK_POLICY_SHA256'] == 'approved'
	assert plan.env['HASHSTACK_AGENT'] == 'mapper'
	for key in ['HASHISH_ROOM_BINDING', 'HASHSTACK_PUBLISH_SHA256', 'OPENAI_API_KEY', 'LD_PRELOAD',
		'DYLD_INSERT_LIBRARIES', 'HASHISH_SERVICE_INSTANCE', 'HASHISH_SERVICE_BINDING', 'GITHUB_TOKEN'] {
		assert key !in plan.env
	}
	for h in [Host{ ...source.host, actor: 'reader' }, Host{ ...source.host, user: 'other' },
		Host{ ...source.host, approval: 'other' }, Host{ ...source.host, path: 'different' }] {
		assert service_plan(MapSession{[MapSource{ ...source, host: h }]}).binding != plan.binding
	}
	peer := MapSource{ ...source, product: 'other' }
	assert service_plan(MapSession{[peer]}).binding != plan.binding
	assert service_plan(MapSession{[source, peer]}).binding != plan.binding
	assert service_plan(MapSession{[source, peer]}).binding != service_plan(MapSession{[
		peer,
		source,
	]}).binding
}
