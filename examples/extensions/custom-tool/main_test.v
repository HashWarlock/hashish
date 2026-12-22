module main

import sdk.extension

fn test_priority_boundary() ! {
	for priority in 1 .. 6 {
		assert score(Ticket{ priority: priority })!.urgent == (priority >= 4)
	}
	for invalid in [0, 6] {
		if _ := score(Ticket{ priority: invalid }) {
			assert false, 'Expected priority outside 1 through 5 to fail'
		}
	}
}

fn test_score_returns_boolean() ! {
	body := '{"protocol":1,"kind":"tool","name":"ext.score","input":{"priority":5}}'
	reply := extension.respond[Ticket, Score](body, .tool, 'ext.score', score)!
	assert reply == '{"protocol":1,"name":"ext.score","output":{"urgent":true}}'
}
