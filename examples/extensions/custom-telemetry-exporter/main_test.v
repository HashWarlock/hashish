module main

import sdk.extension

fn test_only_counters_appear_in_the_summary() ! {
	body := '{"protocol":1,"kind":"exporter","name":"ext.summary","input":{"metrics":{"summary":{"completed":8,"denied":2},"categories":[{"category":"tool"}]}}}'
	reply := extension.respond[Snapshot, Report](body, .exporter, 'ext.summary', summarize)!
	assert reply == '{"protocol":1,"name":"ext.summary","output":{"text":"completed=8 denied=2"}}'
	if _ := extension.respond[Snapshot, Report](body.replace(':2', ':9'), .exporter, 'ext.summary', summarize) {
		assert false, 'Inconsistent telemetry accepted'
	}
}
