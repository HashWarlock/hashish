module testing

import json2
import os
import time

struct ExitCases {
	revision string
	cases    []ExitCase
}

struct ExitCase {
	action string
	code   int
	files  []string
}

fn exercise_exit_case(action string) ! {
	tree := make_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	dir := os.join_path(root, 'apps', 'roam', 'src')
	page := os.join_path(dir, 'page.tsx')
	style := os.join_path(dir, 'style.css')
	dep := os.join_path(dir, 'node_modules', 'view', 'view.js')
	put_source(page, 'original')!
	put_source(style, 'original')!
	put_source(dep, 'original')!
	put_source(os.join_path(dir, 'plugin.json'),
		'{"name":"demo.page","title":"Screen","description":"Test only","version":"1"}')!
	put_source(os.join_path(dir, 'web.v'), 'module main\n')!
	input := facet_inputs(root, 'apps/roam/src', .standalone)![0]
	link := LinkedFacet{
		input: input
		build: fn [action] () !Plugin {
			if action == 'failed' { return error('sensitive callback message') }
			return Plugin{ name: 'demo.page' }
		}
	}
	loader := facet_loader(root, 'apps/roam/src', .standalone, [link])!
	defer { loader.close() }
	loader.run_checked(fn [action, page, style, dep] (l FacetLoader) ! {
		if action == 'unused' {
			os.write_file(page, 'unused')!
			return
		}
		if action == 'failed' {
			if _ := l.plugin_facet('src', 'web') { return error('unexpected build') }
			os.write_file(page, 'failed')!
			return
		}
		l.plugin_facet('src', 'web')!
		if action == 'teardown' {
			defer { os.write_file(page, 'teardown') or { panic('edit failed') } }
			return
		}
		match action {
			'clean' {}
			'edit' { os.write_file(page, 'edited')! }
			'delete' { os.rm(page)! }
			'early_close' {
				l.close_checked()!
				os.write_file(page, 'edited after close')!
			}
			'pair' {
				os.write_file(style, 'css')!
				os.write_file(page, 'page')!
			}
			'restore' {
				os.write_file(page, 'edited')!
				os.write_file(page, 'original')!
			}
			'installed' { os.write_file(dep, 'reinstalled')! }
			'body_error', 'both' {
				if action == 'both' { os.write_file(page, 'private file body')! }
				return error('sensitive callback message')
			}
			'nested' {
				if _ := l.run_checked(fn (_ FacetLoader) ! {}) {
					return error('nested runner accepted')
				}
			}
			else { return error('unknown case') }
		}
	})!
	if _ := loader.changed_inputs() { return error('loader stayed open') }
	if _ := loader.run_checked(fn (_ FacetLoader) ! {}) { return error('reopened loader') }
}

fn testsuite_begin() {
	if os.args.len != 3 || os.args[1] != '--vroom-check-exit' { return }
	exercise_exit_case(os.args[2]) or {
		eprintln(err.msg())
		exit(1)
	}
	exit(0)
}

fn exit_case_child(action string, code int) !string {
	mut child := os.new_process(os.executable())
	child.set_args(['--vroom-check-exit', action])
	child.set_redirect_stdio()
	child.run()
	defer {
		if child.is_alive() { child.signal_kill() }
		child.wait()
		child.close()
	}
	if child.pid <= 0 { return error('could not start exit fixture') }
	timer := time.new_stopwatch()
	for child.is_alive() {
		if timer.elapsed() > 30 * time.second { return error('exit fixture timed out') }
		time.sleep(5 * time.millisecond)
	}
	child.wait()
	result := child.stderr_slurp().trim_space()
	assert child.code == code, action
	assert child.stdout_slurp() == ''
	return result
}

fn test_exit_status_and_only_relative_changed_paths_reach_stderr() ! {
	trace := json2.decode[ExitCases]($embed_file('@VMODROOT/hashish/testing/testdata/pi-facet-exit.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.cases.len == 10
	for row in trace.cases {
		output := exit_case_child(row.action, row.code)!
		if row.files.len == 0 {
			assert output == '', row.action
		} else {
			assert output == 'The checkout changed during this process. Review ' + row.files.join(', '), row.action
		}
	}
	assert exit_case_child('body_error', 1)! == 'Vroom fixture failed'
	assert exit_case_child('both', 1)! == 'The checkout changed during this process. Review apps/roam/src/page.tsx'
	assert exit_case_child('nested', 0)! == ''
	println('Matched 10 Pi exit outcomes and 3 V runner cases in child processes.')
}
