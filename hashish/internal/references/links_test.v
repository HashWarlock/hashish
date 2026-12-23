module references

import json2

const sample_room = '348a0a4b-bccb-404c-89dd-8512251e61c2'

fn test_only_exact_canonical_links() ! {
	base := 'vroom://my-team/' + sample_room
	assert room('my-team', sample_room)!.uri == base
	assert parse(base + '/entry/1')!.revision == 1
	assert parse(base + '/summary/2')!.revision == 2
	assert parse(base + '/record/' + 'd'.repeat(64))!.hash == 'sha256:' + 'd'.repeat(64)
	for text in ['file:///folder', base + '/', base + '?grant=true', base + '#key', base.to_upper(),
		base.replace('my-team', 'my--team'), base.replace('my-team', 'a%2fb'),
		base.replace('my-team', '..'), base + '/entry/0', base + '/entry/+1', base + '/entry/01',
		base + '/entry/2147483648', base + '/summary/-1', base + '/task/1',
		base + '/record/' + 'a'.repeat(65), base + '/entry/1/extra'] {
		if _ := parse(text) {
			assert false, text
		}
	}
	if _ := room('my-team', sample_room + '/entry/1') {
		assert false
	}
	for raw in [[json2.Any(base)], [json2.Any(base + '/entry/1'), json2.Any(base + '/entry/1')],
		[json2.Any(0)]] {
		if _ := inputs(raw) {
			assert false
		}
	}
	if _ := inputs([]json2.Any{}) {
		assert false
	}
	if _ := inputs([]json2.Any{len: 13, init: json2.Any(base + '/entry/' + (index + 1).str())}) {
		assert false
	}
}

fn test_policies_bind_one_source_and_one_room() ! {
	base := 'vroom://product/' + sample_room
	dest := 'vroom://peer/' + sample_room
	uri := base + '/summary/7'
	row := json2.Any({
		'reference': json2.Any(uri)
		'to':        dest
	})
	policy := {
		'referenceGrants': json2.Any([row])
	}
	validate_policy('product', policy)!
	assert granted(policy, uri, dest)
	assert !granted(policy, uri, base)
	assert !granted(policy, base + '/summary/8', dest)
	if _ := validate_policy('peer', policy) {
		assert false
	}
	if _ := validate_policy('product', {
		'referenceGrants': json2.Any([row, row])
	}) {
		assert false
	}
}

fn test_exact_scalar_field_paths() ! {
	root := 'vroom://shop/' + sample_room + '/context/' + 'e'.repeat(64)
	addr := parse(root + '/messages/0/body')!
	assert addr.path == ['messages', '0', 'body']
	data := json2.Any({
		'messages': json2.Any([json2.Any({
			'body':    json2.Any('selected')
			'private': 'ignored'
		})])
	})
	assert scalar(data, addr.path)! == 'selected'
	for invalid_path in ['/../actor', '//body', '/a%20b', '/x/', '/a/b/c/d/e/f/g/h/i', ''] {
		if _ := parse(root + invalid_path) {
			assert false
		}
	}
	for path in [['messages'], ['messages', '00', 'body'], ['messages', '1'],
		['messages', '0', 'missing']] {
		if _ := scalar(data, path) {
			assert false
		}
	}
}

fn test_lifecycle_file_links_pin_a_single_path_and_room_revision() ! {
	base := 'vroom://delivery/' + sample_room + '/file/'
	selected := parse(base + '2/plan/outcome.md')!
	assert selected.path == ['plan', 'outcome.md']
	assert selected.kind == 'file' && selected.revision == 2
	for path in ['2', '0/plan/outcome.md', '03/build/module.md', '1/plan/../title',
		'1/verify/a%2eb.md', '1/design/SAMPLE.json', '1/other/file.md', '2/plan/nul.md'] {
		if _ := parse(base + path) { assert false, path }
	}
}
