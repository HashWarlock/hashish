module nativefs

import os
import rand

fn test_notify_under_rejects_links_and_handles_close() ! {
	root := os.join_path(os.temp_dir(), 'notification-' + rand.uuid_v4())
	os.mkdir_all(os.join_path(root, 'demo'))!
	defer { os.rmdir_all(root) or {} }
	assert notify_under(root, ['..'], false) == none
	assert notify_under(root, ['missing'], false) == none
	$if !windows {
		os.symlink(os.join_path(root, 'demo'), os.join_path(root, 'alias'))!
		assert notify_under(root, ['alias'], false) == none
	}
	mut n := notify_under(root, ['demo'], false)!
	defer { n.close() }
	assert n.identity == environment_directory(os.join_path(root, 'demo'))!
	assert !wait_notifications([n], 0)!
	assert wait_notifications([n], -1) == none
	assert wait_notifications([n], 1001) == none
	os.write_file(os.join_path(root, 'demo', 'entry'), 'sample')!
	assert wait_notifications([n], 1000)!
	result := n.take()!
	assert !result.gone
	$if linux {
		assert result.names == ['entry']
	} $else {
		assert result.unknown || 'entry' in result.names
	}
	n.close()
	assert n.take() == none
	assert wait_notifications([n], 0) == none
}
