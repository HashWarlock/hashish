module roomplugins

import hashish.internal.model
import os
import rand

@[heap]
struct InstallTrace {
	lost  string
	reply string
mut:
	sent []string
}

fn test_pinned_creation_answers_and_single_install_request() ! {
	fixture := model.parse_json($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-plugin-creation.json').to_string())!
	assert source_text(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := source_list(fixture, 'cases')
	assert cases.len == 4
	mut count := 0
	for group in cases {
		for call in source_list(group, 'calls') {
			name := source_text(call, 'name')
			made := MadeSource{source_text(call, 'folder'), model.string_list(call.as_map(), 'files')}
			mut trace := &InstallTrace{ lost: source_text(call, 'lost'), reply: model.encode(source_value(call, 'reply')) }
			out := create_and_add(name, made, source_text(call, 'restart'), fn [mut trace] (request string) !string {
				trace.sent << request
				if trace.lost != '' { return error(trace.lost) }
				return trace.reply
			})
			assert trace.sent.len == 1
			assert trace.sent.len == source_value(call, 'attempts').int()
			request := source_body(trace.sent[0])!
			assert model.render(request, .canonical) == model.render(source_value(call, 'request'), .canonical)
			got := source_body(out)!
			assert model.render(got, .canonical) == model.render(source_value(call, 'expected'), .canonical), source_text(group, 'title')
			count++
		}
	}
	assert count == 5
}

fn writer_host(root string) !SourceHost {
	return source_host(root, 'checkout', model.sha('owner'), 100, fn () i64 { return 1 }, fn () i64 {
		return 1000
	}, fn (_ string, _ string) !SourceReview {
		return error('Approval needed')
	})!
}

fn test_new_plugin_survives_refusal_without_overwriting_another_writer() ! {
	root := os.join_path(os.temp_dir(), 'vroom-author-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	first := writer_host(root)!
	defer { first.close() }
	second := writer_host(root)!
	defer { second.close() }
	request := '{"folder":"~/release-notes","name":"acme.release-notes","description":"Publish notes"}'
	outcome := source_body(first.create_plugin(root, [], request)!)!
	assert source_kind(outcome) == 'made'
	assert source_flag(outcome, 'failed')
	assert source_kind(source_value(outcome, 'install')) == 'refused'
	assert model.string_list(outcome.as_map(), 'lines')[0].contains('release_notes')
	dir := os.join_path(root, 'release-notes')
	assert source_text(outcome, 'folder') == dir
	assert model.string_list(outcome.as_map(), 'files') == ['plugin.json', 'server.v']
	manifest := os.join_path(dir, 'plugin.json')
	text := os.read_file(manifest)!
	meta := read_manifest(text, false)
	assert meta.problem == '' && meta.title == 'Release notes' && meta.description == 'Publish notes'
	file := os.join_path(dir, 'server.v')
	body := os.read_file(file)!
	assert body.contains("'acme.release-notes'") && !body.contains('@NAME@') && !body.contains('Publish notes')
	if os.getenv('HASHISH_STARTER_SAMPLE') == '1' { print(body) }
	os.write_file(file, 'owned by first writer')!
	if _ := second.create_plugin(root, [], request) {
		assert false
	}
	assert os.read_file(file)! == 'owned by first writer'
	assert os.read_file(manifest)! == text
	assert !second.status()!.contains('acme.release-notes')
}

fn test_plugin_targets_cannot_cross_protected_roots_or_escape_workspace() ! {
	root := os.join_path(os.temp_dir(), 'vroom-workspace-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	host := writer_host(root)!
	defer { host.close() }
	work := os.join_path(root, 'work')
	os.mkdir(work, mode: 0o700)!
	owned := os.join_path(work, 'owned')
	os.mkdir(owned, mode: 0o700)!
	protected := [owned, os.join_path(work, 'snapshot', 'managed')]
	for name in ['~/owned/child', '~/snapshot', '~/../escape', './relative', '~/missing/child',
		'~/.hidden', '~/a/../x'] {
		request := '{"folder":"${name}","name":"team.poll","description":"Read polls"}'
		if _ := host.create_plugin(work, protected, request) {
			assert false, name
		}
	}
	for path in ['plugins', 'plugin-sources', 'plugin-copies', '.git', '.hashstack'] {
		request := '{"folder":"~/${path}","name":"team.poll","description":"Read polls"}'
		if _ := host.create_plugin(root, [], request) {
			assert false, path
		}
	}
	for args in ['"name":"pi.poll","description":"Read polls"',
		'"name":"team.poll","description":"## Heading"',
		'"name":"team.poll","description":"Read polls","required":true',
		'"name":"team.poll","title":"","description":"Read polls"'] {
		if _ := host.create_plugin(work, [], '{"folder":"~/draft",${args}}') {
			assert false, args
		}
	}
	$if !windows {
		os.symlink(owned, os.join_path(work, 'alias'))!
		if _ := host.create_plugin(work, [], '{"folder":"~/alias/draft","name":"team.poll","description":"Read polls"}') {
			assert false
		}
	}
	assert os.ls(owned)!.len == 0
	for dir in ['snapshot', 'draft', 'x'] {
		assert !os.exists(os.join_path(work, dir))
	}
	assert !os.exists(os.join_path(root, 'escape'))
}
