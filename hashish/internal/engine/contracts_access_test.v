module engine

import hashish.internal.contracts
import hashish.internal.model { sha }

fn test_activity_scope_only_auditors_can_select_all_or_another_principal() {
	caller := sha('caller')
	for requested in ['', caller, sha('other'), 'anonymous'] {
		own := requested == caller
		allowed, use_filter := contracts.activity_scope(false, requested, own)
		assert allowed == (requested == '' || own)
		assert !use_filter
		auditor_allowed, auditor_filter := contracts.activity_scope(true, requested, own)
		assert auditor_allowed && auditor_filter
	}
}

fn test_execution_routes_reject_malformed_envelopes_and_restricted_skills() {
	for restricted in [false, true] {
		for by_workflow in [false, true] {
			for by_skill in [false, true] {
				for fields in [0, 1, 2, 3, max_int] {
					for object in [false, true] {
						valid, workflow, direct := contracts.execution_routes(fields, object, by_workflow, by_skill,
							restricted)
						assert valid == (fields == 2 && object && by_workflow != by_skill)
						assert workflow == (valid && by_workflow)
						assert direct == (valid && by_skill && !restricted)
					}
				}
			}
		}
	}
}

fn test_oauth_expiry_caps_lifetime_and_rejects_clock_overflow() {
	assert contracts.oauth_expiry(100, 1) == 101
	assert contracts.oauth_expiry(100, 86400) == 86500
	assert contracts.oauth_expiry(100, max_i64) == 86500
	assert contracts.oauth_expiry(max_i64 - 1, 1) == max_i64
	assert contracts.oauth_expiry(max_i64 - 1, 2) == 0
	assert contracts.oauth_expiry(max_i64 - 86400, max_i64) == max_i64
	assert contracts.oauth_expiry(max_i64 - 86399, max_i64) == 0
	assert contracts.oauth_expiry(min_i64, 1) == 0
	assert contracts.oauth_expiry(100, min_i64) == 0
	assert contracts.oauth_expiry(100, 0) == 0
}
