module testing

import context
import hashish.internal.contracts
import hashish.internal.model { sha }

struct WorkspaceHookFailure {
	Error
}

struct WorkspaceBinding {
	owner    string
	identity string
	bound    bool
	run      ?fn (string, context.Context) !
}

// Registered workspaces and items can both observe removals. Only the
// workspace kind itself can retire a deleted workspace. Legacy built-ins
// have a declaration and no setup hook.
fn (d &PeopleDirectory) workspace_binding(name string, broadcast bool) WorkspaceBinding {
	if broadcast {
		if kind := d.available_makers().kinds[name] {
			return WorkspaceBinding{kind.kind.workspace_owner, kind.kind.contribution, true, kind.kind.workspace_gone}
		}
	}
	if space := d.settings.jobs.spaces[name] {
		if broadcast {
			return WorkspaceBinding{space.workspace_owner, space.contribution, true, space.workspace_gone}
		}
		if setup := space.setup {
			return WorkspaceBinding{space.workspace_owner, space.contribution, true, setup.deleted}
		}
		return WorkspaceBinding{ owner: space.workspace_owner, identity: space.contribution, bound: true }
	}
	if !broadcast && workspace_maker(name) {
		return WorkspaceBinding{ owner: 'pi.things', identity: name, bound: true }
	}
	return WorkspaceBinding{}
}

fn (d &PeopleDirectory) sweep_signature(job WorkspaceJob) string {
	if job.key.starts_with(sweep_prefix) { return sha('pi.things.remove') }
	if job.key.starts_with(retire_space_prefix) {
		return sha(d.workspace_binding(job.kind, false).identity)
	}
	mut kinds := []string{}
	for name, entry in d.available_makers().kinds {
		kinds << 'item/' + name + '/' + entry.kind.contribution
	}
	for name, entry in d.settings.jobs.spaces {
		kinds << 'space/' + name + '/' + entry.contribution
	}
	kinds.sort()
	return sha(kinds.join('|'))
}

fn (j WorkspaceJobs) names(call SweepClaim, ctx context.Context) ![]string {
	d := j.d
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) || d.sweeps.active[call.key] != call.lease {
		return error(unavailable)
	}
	if call.kind != '' { return [call.kind] }
	mut names := []string{}
	for name, item in d.available_makers().kinds {
		if item.kind.workspace_gone != none { names << name }
	}
	for name, space in d.settings.jobs.spaces {
		if space.workspace_gone != none && name !in names { names << name }
	}
	names.sort()
	return names
}

fn (j WorkspaceJobs) binding(call SweepClaim, name string, ctx context.Context) !WorkspaceBinding {
	d := j.d
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) || d.sweeps.active[call.key] != call.lease {
		return error(unavailable)
	}
	return d.workspace_binding(name, call.kind == '')
}

// Snapshot names only. Resolve each declaration just before calling it.
// Approval may reenter the host, so check the identity again afterward.
// Authority loss stops delivery. A hook error still lets other kinds run.
fn (j WorkspaceJobs) tell_once(call SweepClaim, ctx context.Context) ! {
	names := j.names(call, ctx)!
	mut failed := false
	for name in names {
		binding := j.binding(call, name, ctx)!
		allowed := !binding.bound || j.d.host.allows_hooks(binding.owner)
		next := j.binding(call, name, ctx)!
		action := contracts.workspace_hook(j.d.host.live() && !thing_cancelled(ctx), binding.identity == next.identity
			&& binding.owner == next.owner, allowed, call.kind == '', next.bound, next.run != none)
		if action < 1 { return error(unavailable) }
		if action == 1 { continue }
		hook := next.run or { return error(unavailable) }
		hook(call.id, ctx) or { failed = true }
		if !j.d.host.allows_hooks(next.owner) { return error(unavailable) }
	}
	if failed { return WorkspaceHookFailure{} }
}

fn (j WorkspaceJobs) deliver(call SweepClaim, ctx context.Context, before ?fn (string, string) !) ! {
	mut authorised := j.d.host.allows_hooks('pi.things') && !thing_cancelled(ctx)
	mut failed := false
	if authorised && call.key.starts_with(sweep_prefix) {
		if check := before { check(call.target, call.kind) or { failed = true } }
	} else if authorised {
		calls := ThingCalls{j.d.host}
		calls.until_quiet(call.id, ctx, fn [j, call, ctx] () ! {
			j.tell_once(call, ctx)!
		}) or {
			if err is WorkspaceHookFailure {
				failed = true
			} else {
				authorised = false
			}
		}
	}
	j.finish(call, authorised && j.d.host.allows_hooks('pi.things'), failed, ctx)!
}
