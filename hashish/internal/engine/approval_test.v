module engine

import hashish.internal.model { pretty }
import hashish.internal.storage { read_object, write_new }
import os
import rand

fn test_broker_omitted_optional_maps() ! {
	root := os.join_path(@VMODROOT, 'examples', 'dispatch')
	mut policy := read_object(os.join_path(@VMODROOT, 'examples', 'harness', 'dispatch.json'))!
	policy.delete('workflows')
	policy.delete('securityPacks')
	policy.delete('principals')
	path := os.join_path(os.temp_dir(), 'broker-' + rand.uuid_v4() + '.json')
	write_new(path, pretty(policy))!
	defer { os.rm(path) or {} }
	h := load_harness(root, path)!
	assert h.plans.len == 0 && h.broker.packs.len == 0
	if _ := h.grants('sha256:' + 'a'.repeat(64), 'orchestrator') {
		assert false
	}
}
