module roomplugins

// The pinned tests supply reviewed manifests and local Git identities.
// This bridge is built only as a test and is never a production endpoint.
import hashish.internal.model
import json2
import os
import rand

@[heap]
struct PublicationFixture {
	root string
mut:
	reviews    map[string]SourceReview
	generation i64 = 1
}

fn (f &PublicationFixture) open() !SourceHost {
	return source_host(f.root, 'checkout', model.sha('ann'), 100, fn [f] () i64 {
		return f.generation
	},
		fn () i64 { return 1000 }, fn [f] (request string, target string) !SourceReview {
			return f.reviews[request] or { return error('not approved') }
		})!
}

fn (mut f PublicationFixture) approve(request string, folder string, artifact string) ! {
	text := source_file(f.root, folder + '/plugin.json', plugin_file_bytes)!
	f.reviews[request] = SourceReview{folder, model.sha(text), artifact, false}
}

fn (mut f PublicationFixture) process(host SourceHost, line string) !string {
	data := source_body(line)!
	match source_text(data, 'op') {
		'approve' {
			f.approve(source_text(data, 'request'), source_text(data, 'folder'), source_text(data, 'artifact'))!
			return '{}'
		}
		'status' { return host.status()! }
		'create' {
			roots := model.string_list(data.as_map(), 'protected')
			return host.create_plugin(f.root, roots, model.encode(source_value(data, 'args')))!
		}
		'call' {
			return host.call(source_text(data, 'name'), model.encode(source_value(data, 'args')))!
		}
		else { return error(source_invalid) }
	}
}

fn test_publication_fixture() ! {
	replay := os.getenv('HASHISH_PUBLICATION_TEST') == '1'
	root := if replay {
		os.getenv('HASHISH_PUBLICATION_ROOT')
	} else {
		os.join_path(os.temp_dir(), 'vroom-publish-' + rand.uuid_v4())
	}
	if !replay { os.mkdir_all(root)! }
	defer { if !replay { os.rmdir_all(root) or {} } }
	mut fixture := &PublicationFixture{ root: root }
	host := fixture.open()!
	defer { host.close() }
	if !replay {
		dir := os.join_path(root, 'base')
		os.mkdir_all(dir)!
		os.write_file(os.join_path(dir, 'plugin.json'), '{"name":"z.base","title":"Base","description":"Base","version":"1.0.0"}')!
		fixture.approve('dir:' + dir, 'base', '')!
		out := host.call('plugin-install', '{"kind":"source","source":"./base","turnOn":[]}')!
		assert source_kind(source_body(out)!) == 'installed', out
		first := host.status()!
		assert first.contains('z.base')
		host.close()
		view := fixture.open()!
		defer { view.close() }
		assert view.status()! == first
		return
	}
	println('{"ready":true}')
	flush_stdout()
	for {
		line := os.get_raw_line()
		if line.len == 0 { break }
		answer := fixture.process(host, line.trim_space()) or {
			println(model.encode({
				'error': json2.Any(err.msg())
			}))
			flush_stdout()
			continue
		}
		println(answer)
		flush_stdout()
	}
}
