module hashish

import os
import rand

// Exercise the public module as an embedding application would, including
// the original Index handle and the read-only lookup methods.
fn test_catalog_api_and_snapshot_handle() ! {
	root := os.join_path(os.temp_dir(), 'hashish-api-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	init_catalog(root, {
		'seed': os.join_path(@VMODROOT, 'examples', 'dispatch.seed.json')
	})!
	assert check(root)!.as_map()['ok']!.bool()
	index := open_graph(root)!
	defer { index.close() }
	assert index.digest == check(root)!.as_map()['digest']!.str()
	assert pretty(index.get('product:dispatch')!).contains('"id": "product:dispatch"')
	assert index.search('dispatch', '', 10)!.as_array().len > 0
	assert index.neighbors('product:dispatch')!.as_array().len > 0
	assert version != ''
}
