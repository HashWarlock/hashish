module roomplugins

import hashish.internal.model
import hashish.internal.storage
import os
import rand
import time

const deployment_empty = '{"plugins":[],"problems":[]}'

fn empty_rollout(root string) !PluginDeployment {
	return plugin_deployment(root, 'billing', model.sha('owner'), fn () i64 { return 1 }, fn (_ string) !string {
		return error('Unexpected dispatch')
	}, deployment_empty)!
}

fn test_deployment_crash_boundaries_and_old_server_fence() ! {
	for finished in 0 .. 3 {
		root := os.join_path(os.temp_dir(), 'deploy-restore-' + rand.uuid_v4())
		os.mkdir(root, mode: 0o700)!
		defer { os.rmdir_all(root) or {} }
		original := empty_rollout(root)!
		panel := original.owner_panel()!
		defer { panel.close() }
		view := panel.hold('person', model.sha('owner'))!
		assert original.apply(1, '', '')! == 1
		before := source_value(source_body(original.snapshot()!)!, 'lastApply')
		rev := original.inspect(deployment_empty)!
		ticket := original.begin(rev, '', '')!
		assert ticket == 2
		if _ := original.begin(rev, '', '') {
			assert false
		}
		if _ := original.step(2, 'workers') {
			assert false
		}
		if _ := original.step(1, 'server') {
			assert false
		}
		for k in 0 .. finished { original.step(ticket, deployment_stages[k])! }
		assert source_value(source_body(original.snapshot()!)!, 'lastApply') == before
		fresh := empty_rollout(root)!
		defer { fresh.close() }
		if _ := original.step(ticket, deployment_stages[finished]) {
			assert false
		}
		if _ := original.snapshot() {
			assert false
		}
		if _ := view.poll() {
			assert false
		}
		recovered := fresh.snapshot()!
		assert recovered.contains('"seq":2') && recovered.contains('Interrupted before confirmation')
		if _ := fresh.step(ticket, 'web') {
			assert false
		}
		assert fresh.apply(1, '', '')! == 3
		assert !fresh.snapshot()!.contains('Interrupted before confirmation')
		if _ := fresh.step(3, 'web') {
			assert false
		}
		original.close()
		if _ := plugin_deployment(root, 'checkout', model.sha('owner'), fn () i64 { return 1 }, fn (_ string) !string {
			return '{}'
		}, deployment_empty) {
			assert false
		}
		assert fresh.snapshot()!.contains('"seq":3')
	}
}

fn test_deployment_serializes_competing_attempts() ! {
	root := os.join_path(os.temp_dir(), 'deploy-race-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	host := empty_rollout(root)!
	defer { host.close() }
	results := chan int{cap: 8}
	for _ in 0 .. 8 {
		spawn fn [host, results] () {
			seq := host.apply(1, '', '') or {
				results <- 0
				return
			}
			results <- seq
		}()
	}
	mut count := 0
	for _ in 0 .. 8 {
		select {
			seq := <-results {
				count += seq
			}
			30 * time.second {
				assert false
			}
		}
	}
	assert count == 1
	assert host.apply(host.inspect(deployment_empty)!, '', '')! == 2
}

fn test_deployment_refuses_corrupt_or_lost_records() ! {
	for attack in ['tamper', 'fractional term', 'oversized term', 'empty', 'absent', 'marker',
		'trigger'] {
		dir := os.join_path(os.temp_dir(), 'deploy-loss-' + rand.uuid_v4())
		os.mkdir(dir, mode: 0o700)!
		defer { os.rmdir_all(dir) or {} }
		h := empty_rollout(dir)!
		defer { h.close() }
		h.apply(1, '', '')!
		target := os.join_path(dir, deployment_file)
		$if !windows {
			assert os.stat(target)!.mode & 0o077 == 0
		}
		assert !os.read_bytes(target)!.bytestr().contains(model.sha('owner'))
		match attack {
			'empty' { os.write_file(target, '')! }
			'absent' { os.rm(target)! }
			'marker' { os.rm(os.join_path(dir, deployment_marker))! }
			else {
				mut db := storage.private_sqlite_writer(dir, deployment_file)!
				match attack {
					'tamper' { db.exec("UPDATE rollout SET record='{}'")! }
					'fractional term' { db.exec('UPDATE rollout SET term=term+0.5')! }
					'oversized term' { db.exec('UPDATE rollout SET term=term+4294967296')! }
					else {
						db.exec('CREATE TRIGGER wrong AFTER UPDATE ON rollout BEGIN SELECT 1; END;')!
					}
				}
				db.close()
			}
		}
		if _ := h.snapshot() {
			assert false, attack
		}
		if _ := empty_rollout(dir) {
			assert false, attack
		}
	}
}
