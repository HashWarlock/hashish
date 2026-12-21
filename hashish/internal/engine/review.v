module engine

import hashish.internal.model { plan_id }
import json2

// Operator inspection uses the exact same plan that the authenticated runtime executes.
pub fn review_rules(root string, path string, workflow string, node string) !json2.Any {
	if !plan_id(workflow) || !plan_id(node) { return error('Invalid workflow or node ID') }
	h := load_harness(root, path)!
	entry := h.security.manifests[workflow + '/' + node] or { return error('Unknown workflow or node') }
	mut report := entry.as_map().clone()
	report['approvalDigest'] = h.broker.pin
	return report
}
