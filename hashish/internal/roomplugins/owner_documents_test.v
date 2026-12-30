module roomplugins

import hashish.internal.model
import hashish.internal.storage
import json2
import os
import rand

fn test_panel_restricts_document_paths_and_reads_real_size() ! {
	dir := os.join_path(os.temp_dir(), 'panel-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	defer { os.rmdir_all(dir) or {} }
	docs := os.join_path(dir, 'review', 'docs')
	os.mkdir_all(docs)!
	os.write_file(os.join_path(dir, 'review', 'README.md'), 'A'.repeat(65537))!
	os.write_file(os.join_path(dir, 'review', 'CHANGELOG.md'), 'History')!
	os.write_file(os.join_path(docs, 'two-parts.md'), 'b'.repeat(1048576))!
	os.write_file(os.join_path(docs, 'large.md'), 'b'.repeat(1048577))!
	os.write_file_array(os.join_path(docs, 'binary.md'), [u8(0xff), 0xb2])!
	for name in ['.private', 'private_key', 'Uppercase', 'not--valid', 'last-'] {
		os.write_file(os.join_path(docs, name + '.md'), 'not listed')!
	}
	panel := owner_panel(dir, model.sha('reader'), fn () i64 { return 1 }, fn (op string, _ string, _ i64) !string {
		if op == 'recordBases' { return '{}' }
		if op != 'snapshot' { return error(owner_invalid) }
		return '{"revision":1,"supervised":false,"discovery":{"plugins":[{"root":"local","plugin":"a","location":"review","verdict":{"kind":"chosen"},"manifest":null,"warnings":[],"docs":{"readme":true,"changelog":true}}]}}'
	})!
	defer { panel.close() }
	view := panel.hold('person', model.sha('reader'))!
	defer { view.release() }
	listing := source_body(view.call('topics', '{"root":"local","plugin":"a","after":null}')!)!
	rows := source_list(listing, 'topics')
	assert rows.map(source_text(it, 'topic')) == ['binary', 'large', 'two-parts']
	assert source_value(rows[1], 'bytes').int() == 1048577
	for name in ['readme', 'changelog', 'two-parts', 'binary', 'large'] {
		file := if name in ['readme', 'changelog'] {
			json2.Any({
				'kind': json2.Any(name)
			})
		} else {
			json2.Any({
				'kind':  json2.Any('topic')
				'topic': name
			})
		}
		request := model.encode({
			'root':   json2.Any('local')
			'plugin': 'a'
			'file':   file
		})
		// The response includes JSON framing in addition to the 1 MiB of text.
		item := model.parse_json(view.call('file', request)!)!
		match name {
			'readme' {
				assert source_text(item, 'text').len == 65537
			}
			'changelog' {
				assert source_text(item, 'text') == 'History'
			}
			'two-parts' {
				assert source_text(item, 'text').len == 1048576
			}
			'large' {
				assert source_text(item, 'why') == 'too_large' && source_value(item, 'bytes').int() == 1048577
			}
			else {
				assert source_text(item, 'why') == 'not_utf8'
			}
		}
	}
	for name in ['../README', '..', 'not listed', 'private_key', 'Uppercase', 'two-parts.md', 'unknown',
		'/file', ''] {
		if _ := view.call('file', '{"plugin":"a","root":"local","file":{"kind":"topic","topic":"${name}"}}') {
			assert false, name
		}
	}
	for file in ['{"kind":"readme","dir":"other"}', '{"kind":"maker"}',
		'{"kind":"path","name":"README.md"}'] {
		if _ := view.call('file', '{"plugin":"a","root":"local","file":${file}}') {
			assert false
		}
	}
	$if !windows {
		os.symlink(os.join_path(dir, 'review', 'README.md'), os.join_path(docs, 'alias.md'))!
		if _ := view.call('file', '{"plugin":"a","root":"local","file":{"kind":"topic","topic":"alias"}}') {
			assert false
		}
	}
	for leaf in ['server.ts', 'docs/../CHANGELOG.md', 'plugin.json', 'docs/.md', 'docs/keys.txt'] {
		if _, _ := storage.plugin_document(dir, 'review', leaf, false) {
			assert false, leaf
		}
	}
}
