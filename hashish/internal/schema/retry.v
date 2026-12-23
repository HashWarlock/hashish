module schema

import hashish.internal.contracts
import hashish.internal.model { field }
import json2

pub struct RetryPolicy {
pub:
	enabled bool
	limit   int
	base_ms int
	cap_ms  int
}

// Validate both the reviewed manifest and the task snapshot before
// narrowing JSON integers. A missing field cannot turn into a default.
pub fn retry_policy(value json2.Any) !RetryPolicy {
	if value !is map[string]json2.Any { return error('Expected a model retry policy') }
	spec := value.as_map()
	limit, bad_limit := schema_integer(field(spec, 'maxRetries'))
	base, bad_base := schema_integer(field(spec, 'baseDelayMs'))
	cap_ms, bad_cap := schema_integer(field(spec, 'maxAgentDelayMs'))
	if spec.len != 4 || field(spec, 'enabled') !is bool || bad_limit != 0 || bad_base != 0
		|| bad_cap != 0 || !contracts.retry_bounds(limit, base, cap_ms) {
		return error('Invalid model retry policy')
	}
	return RetryPolicy{field(spec, 'enabled').bool(), int(limit), int(base), int(cap_ms)}
}
