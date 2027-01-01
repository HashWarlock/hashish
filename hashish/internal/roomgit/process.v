module roomgit

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { sha }
import hashish.internal.nativefs
import hashish.internal.nativeprocess
import os
import strings
import time

const unavailable = 'Git review unavailable'

pub struct Host {
pub:
	program string
	mount   string
	folder  []string
	binding string
	valid   fn (string) bool @[required]
	clean   fn (string) bool @[required]
	check   fn () !          @[required]
}

struct Repo {
	host   Host
	root   string
	config string
	flags  []string
}

pub struct Patch {
pub:
	text string
	cut  bool
}

struct Output {
	code int
	text string
	cut  bool
}

fn git_environment() map[string]string {
	return {
		'GIT_CONFIG_GLOBAL':      '/dev/null'
		'GIT_CONFIG_NOSYSTEM':    '1'
		'GIT_ATTR_NOSYSTEM':      '1'
		'GIT_ALLOW_PROTOCOL':     'none'
		'GIT_PROTOCOL_FROM_USER': '0'
		'GIT_NO_LAZY_FETCH':      '1'
		'GIT_NO_REPLACE_OBJECTS': '1'
		'GIT_OPTIONAL_LOCKS':     '0'
		'GIT_TERMINAL_PROMPT':    '0'
		'GIT_PAGER':              'cat'
		'LC_ALL':                 'C'
	}
}

// Only the placed folder itself may name the root. Never search ancestors,
// accept a .git indirection file or enter a linked worktree.
fn (host Host) placed_root() !string {
	host.check()!
	if !os.is_abs_path(host.program) || !os.is_abs_path(host.mount)
		|| os.is_link(host.mount) || !os.is_dir(host.mount) { return error(unavailable) }
	mut root := host.mount
	if host.folder.len > 0 && !host.valid(host.folder.join('/')) { return error(unavailable) }
	for part in host.folder {
		root = os.join_path(root, part)
		if os.is_link(root) || !os.is_dir(root) { return error(unavailable) }
	}
	return root
}

fn (host Host) open() !Repo {
	root := host.placed_root()!
	for name in ['.git', '.git/refs', '.git/objects'] {
		dir := os.join_path(root, name)
		if os.is_link(dir) || !os.is_dir(dir) { return error(unavailable) }
	}
	for name in ['commondir', 'config.worktree', 'objects/info/alternates', 'objects/info/http-alternates'] {
		path := os.join_path(root, '.git', name)
		if os.exists(path) || os.is_link(path) { return error(unavailable) }
	}
	for name in ['config', 'index', 'HEAD', 'packed-refs', 'info', 'logs', 'shallow'] {
		if os.is_link(os.join_path(root, '.git', name)) { return error(unavailable) }
	}
	cfg := config_stamp(root)!
	base := Repo{host, root, cfg, []string{}}
	keys := base.must(['config', '--file', '.git/config', '--no-includes', '--null', '--name-only', '--list'], 65536)!
	return Repo{host, root, cfg, filter_flags(keys)!}
}

fn config_stamp(root string) !string {
	snap := nativefs.snapshot_under(root, ['.git', 'config'], 262144, none)!
	return sha(snap.data.bytestr())
}

// Includes could introduce filter drivers after enumeration. Block them
// rather than consulting paths outside the placed repository.
fn filter_flags(keys string) ![]string {
	mut args := []string{}
	mut seen := map[string]bool{}
	for key in keys.split('\x00') {
		if key == '' { continue }
		lower := key.to_lower_ascii()
		if lower.starts_with('include.') || lower.starts_with('includeif.')
			|| lower in ['extensions.worktreeconfig', 'core.worktree', 'core.alternaterefscommand',
			'core.attributesfile', 'core.excludesfile', 'core.sshcommand', 'core.gitproxy']
			|| lower.ends_with('.promisor') || lower.starts_with('extensions.partialclone') {
			return error(unavailable)
		}
		if !lower.starts_with('filter.') { continue }
		rest := key[7..]
		driver := rest.all_before_last('.')
		if !rest.contains('.') || driver.len !in 1 .. 65
			|| !driver.bytes().all(it.is_alnum() || it in [`-`, `_`, `.`]) {
			return error(unavailable)
		}
		if driver in seen { continue }
		if seen.len >= 32 { return error(unavailable) }
		seen[driver] = true
		for field in ['clean=', 'smudge=', 'process=', 'required=false'] {
			args << ['-c', 'filter.${driver}.${field}']
		}
	}
	return args
}

fn (repo Repo) current() ! {
	repo.host.check()!
	if config_stamp(repo.root)! != repo.config { return error(unavailable) }
}

// No shell, inherited Git configuration, network protocol, optional write,
// hook, filesystem watcher, filter, text conversion or external diff.
fn (repo Repo) capture(args []string, limit int, patch bool) !Output {
	repo.current()!
	mut argv := ['--no-pager', '--no-optional-locks', '--literal-pathspecs', '--no-replace-objects',
		'-C', repo.root, '--git-dir=.git', '--work-tree=.', '-c', 'core.fsmonitor=false',
		'-c', 'core.hooksPath=/dev/null', '-c', 'core.quotepath=off', '-c', 'core.untrackedCache=false',
		'-c', 'diff.external=', '-c', 'diff.noprefix=false', '-c', 'diff.mnemonicprefix=false',
		'-c', 'color.ui=false', '-c', 'log.showSignature=false', '-c', 'status.submoduleSummary=false',
		'-c', 'submodule.recurse=false']
	argv << repo.flags
	argv << args
	timer := time.new_stopwatch()
	mut child := nativeprocess.launch_git(repo.host.program, argv, git_environment())!
	defer { child.close() }
	child.shutdown()
	mut output := strings.new_builder(int_min(4096, limit))
	mut diagnostics := 0
	for {
		alive, chunk, bytes := child.poll()!
		diagnostics += bytes
		step := contracts.git_capture(timer.elapsed().milliseconds(), diagnostics, output.len, chunk.len,
			limit, patch)
		if step < 0 { return error(unavailable) }
		if step == 1 {
			child.kill()
			output.write_string(chunk[..limit - output.len])
			text := output.str()
			last := text.last_index('\n') or { return Output{0, '', true} }
			return Output{0, text[..last + 1], true}
		}
		if chunk.len > 0 { output.write_string(chunk) }
		if !alive { return Output{child.finish(), output.str(), false} }
		if chunk.len == 0 && bytes == 0 { time.sleep(time.millisecond) }
	}
	return error(unavailable)
}

fn (repo Repo) must(args []string, limit int) !string {
	reply := repo.capture(args, limit, false)!
	if reply.code != 0 || !utf8.validate_str(reply.text) { return error(unavailable) }
	return reply.text
}
