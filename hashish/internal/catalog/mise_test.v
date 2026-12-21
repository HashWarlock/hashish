module catalog

import hashish.internal.model { sha, str_field }

fn test_mise_tool_order_and_hash() ! {
	source := '[tools]\nnode = "24.22.3"\n"a:tool" = { version = "1.2.3" }\n[tasks.test]\nrun = "exit 1"\n'
	pins := mise_pins(source)!
	assert pins.len == 2
	assert str_field(pins[0].as_map(), 'name') == 'Node.js'
	assert str_field(pins[1].as_map(), 'name') == 'a:tool'
	assert str_field(pins[1].as_map(), 'version') == '1.2.3'
	for pin in pins {
		assert str_field(pin.as_map(), 'pinHash') == sha(source)
		assert str_field(pin.as_map(), 'pinFile') == 'mise.toml'
	}
}

fn test_mise_rejects_missing_and_floating_versions() {
	for value in ['', '[tools]', '[tools]\nvlang = "latest"', '[tools]\nvlang = { version = 0.5 }',
		'[tools]\nvlang = "0.5.3-rc1"', '[tools]\nvlang = "0..3"', '[tools]\nvlang = ["0.5.3"]'] {
		mise_pins(value) or {
			assert err.msg().contains('mise.toml')
			continue
		}
		assert false, 'invalid tools accepted'
	}
}
