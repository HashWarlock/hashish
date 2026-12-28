module roombackup

import hashish.internal.contracts
import hashish.internal.nativefs
import os
import rand

fn outside_product(product string, folder string) bool {
	mut root := os.real_path(product)
	mut target := os.real_path(folder)
	if root == '' || target == '' { return false }
	$if windows || macos {
		root = root.to_lower()
		target = target.to_lower()
	}
	return target != root && !target.starts_with(root.trim_right(os.path_separator) + os.path_separator)
}

// No target resolution through request-controlled product paths. The
// destination is an existing, private folder selected by the local owner.
fn folder(root string, target string) !string {
	if target == '' || target.contains('\x00') { return error('Invalid backup folder') }
	full := os.is_abs_path(target)
	present := full && os.exists(target)
	directory := present && os.is_dir(target)
	safe := directory && !os.is_link(target)
	status := contracts.backup_folder(full, true, present, directory,
		directory && outside_product(root, target), safe)
	if status == 0 { return error('Backup folder unavailable') }
	if status != 1 { return error('Use an absolute backup folder outside the product') }
	path := os.real_path(target)
	nativefs.check_service_dir(path) or { return error('Use a private backup folder') }
	return path
}

fn destination(name string) !string {
	if name.len !in 1 .. 65 || !name.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it == `-`) {
		return error('Expected a short lowercase backup name')
	}
	return 'vroom-' + name
}

fn save(target string, name string, data []u8, guard fn () !Authorization) ! {
	final_name := destination(name)!
	auth := guard()!
	auth.publish(contracts.backup_envelope(data.len, data.bytestr().starts_with(magic)),
		!os.exists(os.join_path(target, final_name)))!
	nativefs.publish_archive(target, '.vroom-' + rand.uuid_v4(), final_name, data.bytestr())!
}

fn load(target string, name string) ![]u8 {
	archive := nativefs.snapshot_under(target, [destination(name)!, 'workspace.vrb'], 16777252, none) or {
		return error('Cannot read workspace backup')
	}
	return archive.data
}
