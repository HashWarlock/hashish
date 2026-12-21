module hashish

// Check how the verified decision is translated into public statuses and errors.
// Include unknown and read-only actions, which cannot be journal transitions.
fn test_lifecycle_transition_matrix() {
	allowed := {
		'/case.open':               'open'
		'/memory.record':           ''
		'case.open/case.message':   'open'
		'case.open/case.decide':    'decided'
		'case.decide/case.message': 'decided'
		'case.decide/case.close':   'closed'
	}
	actions := ['', 'case.open', 'case.decide', 'case.close', 'case.message', 'case.get',
		'memory.record', 'unknown']
	for last in actions {
		for action in actions {
			edge := last + '/' + action
			status := lifecycle_transition(last, action) or {
				assert edge !in allowed, 'Rejected ${edge}: ${err}'
				continue
			}
			assert edge in allowed, 'Unexpected transition ${edge}'
			assert status == allowed[edge]
		}
	}
}
