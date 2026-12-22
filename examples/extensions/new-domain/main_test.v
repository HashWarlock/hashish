module main

import sdk.extension

fn test_false_priority_is_a_present_boolean() ! {
	body := '{"protocol":1,"kind":"tool","name":"ext.routing","input":{"urgent":false}}'
	reply := extension.respond[Ticket, Assignment](body, .tool, 'ext.routing', route)!
	assert reply == '{"protocol":1,"name":"ext.routing","output":{"queue":"standard"}}'
	if _ := extension.respond[Ticket, Assignment](body.replace('"urgent":false', ''), .tool, 'ext.routing', route) {
		assert false, 'Missing urgency was accepted'
	}
}
