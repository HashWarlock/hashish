module hashish

import json2

struct HistoryAccessTest {
mut:
	mode  string
	reads int
	ran   bool
}

fn test_history_delivery_requires_the_same_current_conversation_grant() ! {
	scope := VroomHistoryScope{'sha256:' + 'c'.repeat(64), 'billing', '00000000-0000-0000-0000-000000000001', 1}
	mut state := &HistoryAccessTest{}
	for mode in ['denied', 'expired', 'allowed', 'revoked', 'changed', 'store', 'another', 'recovered'] {
		state.mode = mode
		state.ran = false
		page := quote_vroom_history(scope, fn [mut state, scope] (request VroomHistoryScope) VroomHistoryGrant {
			assert request == scope
			return VroomHistoryGrant{
				member:     true
				active:     state.mode != 'denied'
				read:       state.mode != 'revoked' || !state.ran
				generation: if state.mode == 'changed' && state.ran { i64(2) } else { i64(1) }
				expires_ms: if state.mode == 'expired' { i64(1) } else { max_i64 }
			}
		}, fn [mut state, scope] (request VroomHistoryScope) ![]json2.Any {
			assert request == scope
			state.ran = true
			state.reads++
			if state.mode == 'store' { return error('private source details') }
			which := if state.mode == 'another' { 2 } else { 1 }
			return json2.decode[[]json2.Any]('[{"conversationId":${which},"id":1,"kind":"pi.user","model":[{"role":"user","content":"Review invoice."}]}]')!
		}) or {
			assert mode !in ['allowed', 'recovered']
			assert state.ran == (mode !in ['expired', 'denied'])
			assert err.msg() == 'Conversation history unavailable'
			continue
		}
		assert mode in ['allowed', 'recovered']
		assert page.as_map()['entries']!.as_array()[0].as_map()['text']!.str() == 'Review invoice.'
	}
	assert state.reads == 6
}
