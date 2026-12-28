module roomfiles

import hashish.internal.model { sha }
import hashish.internal.roomgit
import json2

fn eligible_git_path(file string) bool {
	if file == '' || file.starts_with('/') { return false }
	parts('/' + file) or { return false }
	return true
}

fn (w Workspace) review(machine string, path string, action string) !roomgit.Host {
	if w.scope.git == '' { return error(unavailable) }
	lease := w.acquire(machine, path, action)!
	mount := w.scope.mounts[machine] or { return error(unavailable) }
	return roomgit.Host{
		program: w.scope.git
		mount:   mount
		folder:  parts(path)!
		binding: sha(json2.encode([w.scope.principal, w.scope.product, w.scope.room, machine,
			path, mount, lease.grant.tools, lease.grant.generation.str()]))
		valid:   eligible_git_path
		clean:   clean
		check:   fn [w, lease] () ! {
			w.recheck(lease)!
		}
	}
}

// Each operation acquires a fresh grant. Repository paths use the machine's
// logical root. File paths in a review are relative to the repository.
pub fn (w Workspace) git_stack(machine string, path string) !roomgit.Stack {
	reviewer := w.review(machine, path, 'git_stack')!
	return reviewer.stack() or { return error(unavailable) }
}

pub fn (w Workspace) git_files(machine string, path string, selected roomgit.Range, folder string) !roomgit.Files {
	reviewer := w.review(machine, path, 'git_files')!
	return reviewer.files(selected, folder) or { return error(unavailable) }
}

pub fn (w Workspace) git_patch(machine string, path string, selected roomgit.Range, file string, full bool) !roomgit.Patch {
	reviewer := w.review(machine, path, 'git_patch')!
	return reviewer.patch(selected, file, full) or { return error(unavailable) }
}
