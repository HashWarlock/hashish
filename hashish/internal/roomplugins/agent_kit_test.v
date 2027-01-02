module roomplugins

import hashish.internal.model
import hashish.internal.storage
import json2
import os
import rand

fn test_plugin_kit_rechecks_publication_and_disallows_extra_files() ! {
	root := os.join_path(os.temp_dir(), 'kit-publish-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	args := source_body('{"folder":"~/code/made","name":"ana.made","description":"Made by the agents."}')!
	files := agent_starter(creation_manifest(args)!, 'ana.made')
	assert files.len == 14
	$if linux || macos {
		// A default mkdir under umask 022 can leave a readable parent.
		// Keep the fixture below a private root and refuse publication.
		parent := os.join_path(root, 'shared')
		os.mkdir(parent, mode: 0o700)!
		os.chmod(parent, 0o755)!
		if _ := storage.create_plugin_kit(parent, 'exposed', files, fn () bool { return true }) {
			assert false
		}
		assert os.ls(parent)!.len == 0
	}
	mut unsafe_files := files.clone()
	unsafe_files.delete('view.v')
	unsafe_files['../view.v'] = 'outside'
	if _ := storage.create_plugin_kit(root, 'safety', unsafe_files, fn () bool { return true }) {
		assert false
	}
	assert !os.exists(os.join_path(root, 'safety'))
	if _ := storage.create_plugin_kit(root, 'revoked', files, fn () bool { return false }) {
		assert false
	}
	assert !os.exists(os.join_path(root, 'revoked'))
	storage.create_plugin_kit(root, 'fresh', files, fn () bool { return true })!
	if _ := storage.create_plugin_kit(root, 'fresh', files, fn () bool { return true }) {
		assert false
	}
	assert os.ls(os.join_path(root, 'fresh'))!.len == 14
	for name, text in files {
		assert os.read_file(os.join_path(root, 'fresh', name))! == text
	}
	if os.getenv('HASHISH_KIT_INSPECT') == '1' { println(json2.encode(files)) }
}

fn test_catalog_worker_persists_switch_without_claiming_activation() ! {
	root := os.join_path(os.temp_dir(), 'kit-control-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	worker := ControlWorker{'product', 'session', model.sha('agent'), 1, 1}
	agent := agent_control(root, worker, ControlRuntime{
		catalog_only: true
		workspace:    root
		clock:        fn () i64 { return 200 }
		authorize:    fn (_ ControlCheck) ControlGrant {
			return ControlGrant{'worker', 'session', model.sha('agent'), 1, 4, true, true, true, true}
		}
		base:         fn (_ ControlInvocation) !string { return error('unexpected base call') }
		review:       fn [root] (request string, _ string) !SourceReview {
			if request != 'dir:' + os.join_path(root, 'made') { return error('unapproved') }
			constant := '{"description":"Counter","name":"a.made","title":"Made","version":"0.1.0"}\n'
			return SourceReview{'made', model.sha(constant), '', false}
		}
	})!
	args := '{"folder":"~/made","name":"a.made","description":"Counter"}'
	made := agent.call('main', 'first', control_prefix + 'new', args)!
	assert made.status == 'ok', made.body
	assert source_kind(source_value(source_body(made.body)!, 'install')) == 'installed', made.body
	assert agent.call('main', 'first', control_prefix + 'new', args)!.status == 'error'
	switched := agent.call('main', 'second', control_prefix + 'switch', '{"plugins":["a.made"],"on":false}')!
	assert switched.status == 'error' && switched.body.contains('"kind":"owed"'), switched.body
	assert agent.call('main', 'view', control_prefix + 'list', '{}')!.body.contains('"on":false')
	for name in ['sources', 'check_updates', 'update'] {
		query := agent.call('main', name, control_prefix + name, '{}')!
		assert query.status == 'ok', query.body
	}
	assert agent.call('main', 'retry', control_prefix + 'retry', '{"source":"./missing"}')!.status == 'error'
	assert agent.call('main', 'remove', control_prefix + 'remove', '{"source":"./made"}')!.status == 'ok'
	assert !agent.call('main', 'later', control_prefix + 'list', '{}')!.body.contains('a.made')
	assert os.is_dir(os.join_path(root, 'made'))
}
