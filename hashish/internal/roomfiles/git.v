module roomfiles

import hashish.internal.model { sha }
import hashish.internal.roomgit
import hashish.internal.roomgitcomments
import json2

fn eligible_git_path(file string) bool {
	if file == '' || file.starts_with('/') { return false }
	parts('/' + file) or { return false }
	return true
}

fn (w Workspace) review(machine string, path string, action string) !roomgit.Host {
	if w.scope.git == '' { return error(unavailable) }
	return w.review_host(w.acquire(machine, path, action)!)
}

fn (w Workspace) review_host(lease Lease) !roomgit.Host {
	machine := lease.request.machine
	path := lease.request.path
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

// Acquire a grant before joining the pane queue. Its generation may
// change while a different file loads. Check again at dispatch and delivery.
pub fn (w Workspace) queued_git_patch(request roomgit.PatchRequest, machine string, path string,
	selected roomgit.Range, file string, full bool) !roomgit.Patch {
	reviewer := w.review(machine, path, 'git_patch')!
	return request.run(fn [reviewer, selected, file, full] () !roomgit.Patch {
		reviewer.check()!
		answer := reviewer.patch(selected, file, full)!
		reviewer.check()!
		return answer
	}) or { return error(unavailable) }
}

pub fn (w Workspace) git_repository(machine string, path string) !roomgit.Repository {
	reviewer := w.review(machine, path, 'git_stack')!
	return reviewer.repository() or { return error(unavailable) }
}

// The authenticated host supplies the actor. No review message may set
// a name, principal or role. Recheck the same binding at every handoff.
pub fn (w Workspace) git_comments(machine string, path string) !roomgitcomments.Session {
	if w.scope.git == '' { return error(unavailable) }
	lease := w.acquire(machine, path, 'git_comments')!
	return roomgitcomments.open(roomgitcomments.Scope{
		root:      w.scope.root
		product:   w.scope.product
		session:   w.scope.room
		principal: w.scope.principal
		machine:   machine
		kind:      lease.grant.git_author
		name:      lease.grant.git_name
		repo:      w.review_host(lease)!
		send:      fn [w, lease] () bool {
			req := Request{ ...lease.request, action: 'git_send' }
			fresh := w.authorize(req)
			return admitted(req, fresh) && fresh.git_author == lease.grant.git_author
				&& fresh.git_name == lease.grant.git_name && fresh.tools == lease.grant.tools
				&& fresh.generation == lease.grant.generation
		}
	}) or { return error(unavailable) }
}
