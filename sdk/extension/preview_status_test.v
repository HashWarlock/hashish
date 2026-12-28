module extension

import json2

fn test_preview_thinking_is_one_status_bit() ! {
	wire := thinking_frame('ext.model-local', 'demo')!
	assert wire[0] == 0x1e && wire.ends_with('\n')
	data := json2.decode[map[string]json2.Any](wire[1..wire.len - 1])!
	assert data.len == 4 && data['thinking']! == json2.Any(true)
	assert data['protocol']!.int() == 1 && data['name']!.str() == 'ext.model-local'
	assert data['model']!.str() == 'demo'
	for bad in ['', 'x y', '\n', 'a'.repeat(129)] {
		if _ := thinking_frame('ext.model-local', bad) {
			assert false
		}
	}
	if _ := thinking_frame('ext.not-model', 'demo') {
		assert false
	}
}
