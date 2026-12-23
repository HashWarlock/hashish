module roomplugins

import crypto.sha256

const sample_plugin_json = '{"name":"tools.board","version":"1.0","title":"Board","description":"Draw."}'
const sample_maker_text = 'export const board = plugin("tools.board");'

fn test_manifest_distinguishes_name_validity_and_ownership() {
	for name in ['a', 'a-0', 'a2.v3', 'my-app.a-2b3.c-d', 'pi.insights', 'earendil', 'mcp-tools',
		'acme.mcp', 'z'.repeat(128)] {
		assert valid_plugin_name(name), name
	}
	for name in ['', '.', 'A', 'a..b', 'a.-b', 'a.0', '-a', 'b-', 'b-.c', 'b--1', 'b.', '.b', 'a.b_',
		'a/b', 'b ', 'c\n', 'π.tools', '0abc', 'pi', 'mcp', 'mcp.a', 'z'.repeat(129)] {
		assert !valid_plugin_name(name), name
	}
	for name in ['pi.a.b', 'earendil', 'earendil.tools'] {
		assert reserved_name(name)
	}
	for name in ['pie.x', 'pi-extra', 'earendils', 'tools.pi', 'a.earendil'] {
		assert !reserved_name(name)
	}
}

fn test_manifest_defaults_and_explicit_fields() {
	assert read_manifest(sample_plugin_json, false) == Manifest{
		name:        'tools.board'
		version:     '1.0'
		title:       'Board'
		description: 'Draw.'
		default_on:  true
	}
	text := r'{"name":"pi.board","title":" Board ","description":"Draw.","$schema":"schema.json","icon":"view_column_2","requires":["pi.backup","tools.api"],"default":"off"}'
	assert read_manifest(text, true) == Manifest{
		name:        'pi.board'
		version:     '1.11.0'
		title:       ' Board '
		description: 'Draw.'
		icon:        'view_column_2'
		requires:    ['pi.backup', 'tools.api']
	}
	assert read_manifest(text, false) == Manifest{ name: 'pi.board', problem: 'version' }
}

fn test_manifest_warning_precedence_and_pinned_icons() {
	text := r'{"name":"pi.board","$schema":false,"unsafe-key":{"a":1},"title":"Board","icon":"secret","version":null,"other":4,"description":"Draw."}'
	report := read_manifest(text, true)
	assert report.problem == ''
	assert report.version == '1.11.0'
	assert report.icon == ''
	assert report.warnings == ['version', 'icon', 'unknown', 'unknown', 'schema']
	// SHA-256 of the reference PLUGIN_ICONS in source order, joined with LF.
	assert plugin_icons.len == 96
	assert sha256.hexhash(plugin_icons.join('\n')) == '3bf2f13fa7517089ca8891ef06721850e9710d8e208f918b2f27d491ebc8acb8'
	for icon in plugin_icons {
		row := read_manifest(sample_plugin_json[..sample_plugin_json.len - 1] + ',"icon":"' + icon + '"}', false)
		assert row.icon == icon && row.warnings.len == 0
	}
}

fn test_manifest_returns_only_valid_name_and_first_error() {
	for invalid in ['', '{', '{"unknown":1,}', '{"a":2}{}', '{"a":01}', '{"a":"x\ny"}',
		'{"a":"header\tvalue"}', r'{"a":"\u000g"}', r'{"a":"\x00"}', '{"a":\x0b0}',
		'['.repeat(4000) + ']'.repeat(4000)] {
		assert read_manifest(invalid, false) == Manifest{ problem: 'json' }, invalid
	}
	for scalar in ['[]', 'null', '"name"', '0', 'true'] {
		assert read_manifest(scalar, false) == Manifest{ problem: 'object' }
	}
	for text in ['{}', '{"name":[]}', '{"name":"Bad"}', '{"name":"mcp.api","title":0}'] {
		assert read_manifest(text, false) == Manifest{ problem: 'name' }
	}
	for suffix, reason in {
		'':                                               'version'
		',"version":3':                                   'version'
		',"version":"v"':                                 'title'
		',"version":"v","title":true':                    'title'
		',"version":"v","title":"t"':                     'description'
		',"version":"v","title":"t","description":["x"]': 'description'
	} {
		assert read_manifest('{"name":"a"' + suffix + '}', false) == Manifest{ name: 'a', problem: reason }
	}
	for suffix, reason in {
		'"icon":false,"requires":false':        'icon'
		'"icon":null':                          'icon'
		'"requires":"a"':                       'requires'
		'"requires":null':                      'requires'
		'"requires":[false]':                   'requires'
		'"requires":["mcp"]':                   'requires'
		'"requires":["a","b","a"],"default":3': 'requires'
		'"default":true':                       'default'
		'"default":"ON"':                       'default'
		'"default":null,"icon":"unknown"':      'default'
	} {
		// Shipped version and icon warnings must not survive refusal.
		text := sample_plugin_json[..sample_plugin_json.len - 1] + ',' + suffix + '}'
		assert read_manifest(text, true) == Manifest{ name: 'tools.board', problem: reason }, suffix
	}
}

fn test_manifest_handles_unicode_escapes_and_counts_points_before_trim() {
	for field, bound in {
		'version':     256
		'title':       200
		'description': 600
	} {
		start := sample_plugin_json[..sample_plugin_json.len - 1] + ',"' + field + '":"'
		// Like JSON.parse, the reader judges the last value for a repeated key.
		value := '🌤'.repeat(bound)
		assert read_manifest(start + value + '"}', false).problem == ''
		assert read_manifest(start + ' ' + value + '"}', false).problem == field
		assert read_manifest(start + r'\u2028\ufeff\u00a0\t"}', false).problem == field
		assert read_manifest(start + r'\u0085"}', false).problem == ''
		assert read_manifest(start + r'\ud800"}', false).problem == field
	}
	escaped := r'{"name":"a","version":"v","title":"\ud83d\ude80","description":"\"[\\]\""}'
	result := read_manifest(escaped, false)
	assert result.title == '🚀'
	assert result.description == r'"[\]"'
}

fn test_manifest_and_maker_file_budgets() {
	exact := sample_plugin_json + ' '.repeat(16_384 - sample_plugin_json.len)
	assert read_manifest(exact, false).problem == ''
	assert read_manifest(exact + ' ', false).problem == 'json'
	source := sample_maker_text + ' '.repeat(16_384 - sample_maker_text.len)
	assert maker_name(source).name == 'tools.board'
	assert maker_name(source + ' ').declined
	bad := [u8(0xff)].bytestr()
	assert read_manifest(sample_plugin_json.replace('Board', bad), false).problem == 'json'
	assert maker_name(sample_maker_text + '//' + bad).declined
}

fn test_maker_unicode_17_identifier_classes() {
	// Node 24 reference across all code points. Class 2 matches
	// [\p{ID_Start}$_], class 1 otherwise matches [\p{ID_Continue}$].
	mut classes := []u8{len: 0x110000}
	for i in 0 .. classes.len { classes[i] = maker_identifier(rune(i)) }
	assert sha256.hexhash(classes.bytestr()) == '98a97adfcbd7cc248526c14b0c1941200bba9e99e97f7827c39030ee96e1b581'
}

fn test_maker_accepts_one_literal_amid_comments_and_multiline_tokens() {
	for identifier in ['board', 'café', 'Δ1', '𐐀', 'A\u0301\u200c\u200d', '_', r'$x', '℘'] {
		text := '// plugin("ignored")\u2028/* old plugin() */import {plugin} from "path/*.ts";\n' +
			'export/*doc*/const\ufeff' + identifier + ' = plugin\n(/*note*/"tools.board",\n)'
		assert maker_name(text) == Maker{ name: 'tools.board' }, identifier
	}
	for prefix in ['"preplugin("', r'"$plugin<"', '"πplugin("', r'"a\"b"', '`multi\nline`'] {
		assert maker_name(prefix + ';' + sample_maker_text).name == 'tools.board', prefix
	}
	// Name validity is judged separately from reading the declaration.
	assert maker_name('export const a=plugin("Not.A.Name")').name == 'Not.A.Name'
}

fn test_maker_declines_uncertain_or_ambiguous_source() {
	for source in ['', '// ' + sample_maker_text, '/*' + sample_maker_text + '*/', 'plugin("a")',
		'export const 2bad=plugin("a")', 'export const a=plugin(NAME)', 'export const a=plugin("")',
		"export const a=plugin('a')", 'export const a=plugin(`a`)', r'export const a=plugin("\u0061")',
		'export const a=plugin("a", "b")', 'export const a=plugin("a",', 'export const a=plugin<T>("a")'] {
		assert maker_name(source) == Maker{ declined: true }, source
	}
	for suffix in [sample_maker_text, 'plugin (name)', 'plugin/*x*/<T>(name)', '/*', '/', '/pattern/',
		'1/2', '"open', '"new\nline"', '`open', r'`${a}`', r'`\${a}`', '"plugin\u2029("',
		'`example plugin<T>(name)`', '"see plugin  (x)"'] {
		assert maker_name(sample_maker_text + suffix).declined, suffix
	}
	for ending in ['\n', '\r', '\r\n', '\u2028', '\u2029'] {
		assert maker_name(sample_maker_text + '// prior' + ending + 'plugin (other)').declined
	}
}
