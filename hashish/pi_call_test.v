module hashish

import json2

fn test_sdk_receipt_reports_rejection_without_error_body() ! {
	binding := VroomPiBinding{'openai', 'openai-responses', 'test/billing'}
	call := start_vroom_pi_call(binding, fn (action string, target string) bool {
		if action == 'api' { return target == 'openai/openai-responses' }
		return target == 'openai/test/billing' && action in ['model', 'progress', 'usage']
	})!
	defer { call.close() }
	raw := '{"type":"error","reason":"error","error":{"role":"assistant","provider":"openai","api":"openai-responses","model":"test/billing","stopReason":"error","content":[],"errorMessage":"private peer detail","usage":{"input":8,"output":1,"cacheRead":4,"cacheWrite":2,"totalTokens":15,"reasoning":1,"cost":{"input":0.01,"output":0.02,"cacheRead":0,"cacheWrite":0,"total":0.04,"totalFromProvider":true}}}}'
	call.push(0, json2.decode[json2.Any](raw)!)!
	result := call.receipt()!
	assert result.reason == 'error' && result.reported
	assert result.usage.input == 8 && result.usage.total_tokens == 15
	assert result.usage.cost.total_from_provider or { false }
	assert result.usage.cost.total == 0.04 && result.usage.reasoning or { i64(0) } == 1
	assert !result.str().contains('private peer detail')
	if _ := call.answer() {
		assert false
	}
}
