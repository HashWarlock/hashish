module nativeprocess

import os

// Private process group/job and pipes as used by native Vroom workers.
// No shell, inherited environment, PATH search or caller's working tree.
pub fn launch_metadata(path string, args []string, env map[string]string, dir string) !&RoomProcess {
	if !os.is_abs_path(path) || path.contains_u8(0) || !os.is_file(path)
		|| !os.is_abs_path(dir) || dir.contains_u8(0) || !os.is_dir(dir) {
		return error('Metadata reader unavailable')
	}
	match os.file_name(path).to_lower_ascii() {
		'git', 'git.exe' {
			if args.len < 9 || args[5] != 'ls-remote' || args[6] != '--' {
				return error('Metadata reader unavailable')
			}
		}
		'node', 'node.exe' {
			if args.len != 8 || !os.is_abs_path(args[0]) || os.file_name(args[0]) != 'npm-cli.js'
				|| !os.is_file(args[0]) || args[1..4] != ['view', '--json', '--'] {
				return error('Metadata reader unavailable')
			}
		}
		else { return error('Metadata reader unavailable') }
	}
	$if windows {
		folder := dir.to_wide()
		defer { unsafe { free(folder) } }
		mut block := env.clone()
		block['SystemRoot'] = os.getenv('SystemRoot')
		return launch_windows_room(path, args, block, folder)!
	} $else {
		return spawn_piped_at(path, args, env, true, '', dir)!
	}
}
