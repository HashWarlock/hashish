module roomplugins

fn test_activity_derives_status_from_the_record_and_omits_untrusted_text() ! {
	success := ControlResult{'ok', '{"kind":"applied","record":{"seq":2,"steps":[]}}', ['<script>unsafe()</script>']}
	card := control_activity('billing', control_prefix + 'apply', success)!
	assert card.contains('data-status="done"') && card.contains('Applied')
	assert !card.contains('unsafe') && card.count('1 call') == 1
	for key in ['', '<button', 'bad key', 'one"onclick="submit()'] {
		if _ := control_activity(key, control_prefix + 'apply', success) {
			assert false
		}
	}
	if _ := control_activity('result', control_prefix + 'restart', success) {
		assert false
	}
	failed := ControlResult{'ok', '{"kind":"applied","record":{"seq":3,"steps":[{"name":"server","hosts":[{"kind":"failed"}]}]}}', []string{}}
	if _ := control_activity('result', control_prefix + 'apply', failed) {
		assert false
	}
	lost := control_activity('released', control_prefix + 'apply', control_replaced())!
	assert !lost.contains('Applied') && lost.contains('Check the rollout record')
	assert control_activity('working', control_prefix + 'restart', control_waiting())!.contains('Working on it')
	assert control_activity('lost', control_prefix + 'apply', control_interrupted())!.contains('Interrupted')
	assert !control_activity('private', control_prefix + 'restart', control_problem('secret'))!.contains('secret')
	assert control_activity('online', control_prefix + 'restart', control_restarted())!.contains('Restarted')
}
