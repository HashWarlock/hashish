module main

// Synthetic progress and answer blocks for a Billing review.
// Only the final answer goes back to the calling turn.
import hashish
import json2

fn main() {
	run() or {
		eprintln('Provider stream failed')
		exit(1)
	}
}

fn run() ! {
	s := hashish.open_vroom_provider_stream('local', 'billing', fn (action string, target string) bool {
		return action in ['model', 'progress', 'thinking'] && target == 'local/billing'
	})!
	defer { s.close() }
	for raw in [
		'{"sequence":0,"type":"start","provider":"local","model":"billing"}',
		'{"sequence":1,"type":"thinking_start","contentIndex":0}',
		'{"sequence":2,"type":"text_start","contentIndex":1}',
		'{"sequence":3,"type":"thinking_delta","contentIndex":0,"delta":"Sample status"}',
		'{"sequence":4,"type":"text_delta","contentIndex":1,"delta":"Billing"}',
		'{"sequence":5,"type":"thinking_end","contentIndex":0,"content":"Sample status"}',
		'{"sequence":6,"type":"text_end","contentIndex":1,"content":"Billing review complete."}',
	] {
		s.push(json2.decode[json2.Any](raw, strict: true)!)!
	}
	if _ := s.answer() { return error('Published early') }
	println('Review in progress')
	s.push(json2.decode[json2.Any]('{"sequence":7,"type":"done","reason":"stop","message":{
		"role":"assistant","provider":"local","model":"billing","stopReason":"stop",
		"content":[{"type":"thinking","thinking":"Sample status"},{"type":"text","text":"Billing review complete."}]}}',
		strict: true
	)!)!
	println(s.answer()!.as_map()['answer']!.str())
}
