module roommigration

import hashish.internal.model { digest, field, str_field }

fn test_pinned_values() ! {
	c := catalog()!
	assert c.pre.tables['pi.tools.coding'].version == 2
	assert c.target.tables['pi.tools.coding'].version == 1
	assert c.pre.durable_tasks['pi.subagents.reporter'].version == 3
	values := strict_json($embed_file('@VMODROOT/hashish/internal/roommigration/testdata/pi-values.json').to_string())!.as_array()
	assert values.len == 25
	for value in values {
		row := value.as_map()
		key := str_field(row, 'key')
		got := legacy(key, field(row, 'old'), field(row, 'version').int())!
		assert digest(got) == digest(field(row, 'expected')), key
	}
}
