module roomfiles

// Trusted bindings are fixed when a signed-in host opens this handle.
// Callers can only select logical paths on explicitly mounted machines.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.roomimages
import hashish.internal.security
import json2
import os
import time

const unavailable = 'Workspace context unavailable'

pub struct Scope {
pub:
	root         string
	product      string
	room         string
	principal    string
	mounts       map[string]string
	provider     string
	model_id     string
	vision       bool
	image_limits roomimages.Limits
	git          string
}

pub struct Request {
pub:
	principal string
	product   string
	room      string
	machine   string
	path      string
	action    string
	provider  string
	model_id  string
}

pub struct Grant {
pub:
	generation    i64
	expires_ms    i64
	member        bool
	read          bool
	use_machine   bool
	replace_files bool
	git_review    bool
	git_author    string
	git_name      string
	attachments   string
	home          string
	folders       []string
	work          bool
	context       bool
	model         bool
	tools         string
}

@[noinit]
pub struct Workspace {
	scope     Scope
	authorize fn (Request) Grant                        @[required]
	generate  fn (string, string, json2.Any) !json2.Any @[required]
	index     ?fn (FileIndexRequest) !FileIndexResult
	place     ?fn (string) !FileIndexLink
	lookups   chan bool = chan bool{cap: 8}
}

struct Lease {
	request Request
	grant   Grant
}

pub fn open(scope Scope, authorize fn (Request) Grant,
	generate fn (string, string, json2.Any) !json2.Any) !Workspace {
	if !model.valid_digest(scope.principal) || !roomfs.valid_product(scope.product)
		|| !roomfs.valid_room(scope.room) || !directory(scope.root)
		|| !model.valid_model_id(scope.provider) || !model.valid_model_id(scope.model_id)
		|| !scope.image_limits.valid() || scope.mounts.len > 128 {
		return error(unavailable)
	}
	mut mounts := map[string]string{}
	for machine, root in scope.mounts {
		if !model.plan_id(machine) || !directory(root) { return error(unavailable) }
		mounts[machine] = os.abs_path(root)
	}
	return Workspace{
		scope:     Scope{ ...scope, root: os.abs_path(scope.root), mounts: mounts }
		authorize: authorize
		generate:  generate
	}
}

fn directory(root string) bool {
	return root != '' && !root.contains_u8(0) && os.is_dir(root) && !os.is_link(root)
}

fn clean(value string) bool {
	if !utf8.validate_str(value) || value.bytes().any(it == 127 || (it < 32 && it !in [
		9,
		10,
		13,
	]))
		|| !security.outcome_matches('noCredentials', json2.Any(json2.null), value) {
		return false
	}
	if value.trim_space().starts_with('{') || value.trim_space().starts_with('[') {
		decoded := model.parse_json(value) or { return true }
		return security.outcome_matches('noCredentials', json2.Any(json2.null), decoded)
	}
	return true
}

// Portable component rules also exclude alternate data streams, reserved
// Windows devices and the harness's own durable and credential stores.
fn component(name string) bool {
	return portable_name(name, 255)
}

fn portable_name(name string, maximum int) bool {
	if name.len == 0 || name.len > maximum || !utf8.validate_str(name) || name.ends_with(' ') || name.ends_with('.')
		|| name.bytes().any(it < 32 || it == 127 || it in [`/`, `\\`, `:`, `*`, `?`, `"`, `<`,
			`>`, `|`]) {
		return false
	}
	// A Win32 short alias could bypass a reserved long name.
	$if windows {
		if name.contains('~') { return false }
	}
	lower := name.to_lower_ascii()
	if lower in ['.hashstack', '.ssh', '.gnupg', '.aws', '.azure', '.kube', '.git', '.netrc', '.npmrc',
		'.env']
		|| lower.starts_with('.vroom-upload-') || lower.starts_with('.env.') || lower.ends_with('.pem') || lower.ends_with('.key') {
		return false
	}
	stem := lower.all_before('.').trim_right(' ')
	if stem in ['aux', 'con', 'nul', 'prn', 'conin$', 'conout$'] { return false }
	return !((stem.starts_with('com') || stem.starts_with('lpt')) && stem[3..] in ['0', '1', '2',
		'3', '4', '5', '6', '7', '8', '9', '¹', '²', '³'])
}

fn parts(path string) ![]string {
	if path == '/' { return []string{} }
	if !path.starts_with('/') || path.len > 4096 { return error(unavailable) }
	names := path[1..].split('/')
	if names.len > 64 || !names.all(component(it)) || !clean(path) { return error(unavailable) }
	return names
}

fn inside(folders []string, path string) bool {
	for folder in folders {
		parts(folder) or { continue }
		if folder == '/' || path == folder || path.starts_with(folder + '/') { return true }
	}
	return false
}

fn admitted(req Request, g Grant) bool {
	doc := req.machine == ''
	mention := req.action in ['preview', 'send']
	active := g.generation > 0 && contracts.workspace_admit(g.member, g.read, !doc && g.use_machine,
		doc || inside(g.folders, req.path), mention, doc || g.work, g.context, time.now().unix_milli(), g.expires_ms)
		&& contracts.workspace_dispatch(req.action == 'send', g.model, false, false, 0)
	if req.action in ['git_stack', 'git_files', 'git_patch', 'git_comments', 'git_send'] {
		if req.action in ['git_comments', 'git_send'] {
			return contracts.git_comment_access(contracts.git_access(active, g.read, g.git_review,
				!doc && inside(g.folders, req.path)), g.git_author == 'person', g.git_author == 'agent',
				req.action == 'git_send', g.context && g.work, g.model)
		}
		return contracts.git_access(active, g.read, g.git_review, !doc && inside(g.folders, req.path))
	}
	return active
}

fn (w Workspace) acquire(machine string, path string, action string) !Lease {
	if machine == '' {
		if action !in ['preview', 'send'] || !roomfs.valid_path(path) || !path.ends_with('.md') {
			return error(unavailable)
		}
	} else {
		if machine !in w.scope.mounts { return error(unavailable) }
		parts(path)!
	}
	req := Request{w.scope.principal, w.scope.product, w.scope.room, machine, path, action, w.scope.provider, w.scope.model_id}
	g := w.authorize(req)
	if !admitted(req, g) { return error(unavailable) }
	return Lease{req, Grant{ ...g, folders: g.folders.clone() }}
}

fn (w Workspace) recheck(lease Lease) ! {
	w.validate_grant(lease, w.authorize(lease.request))!
}

fn (w Workspace) validate_grant(lease Lease, fresh Grant) ! {
	if lease.request.action in ['git_comments', 'git_send']
		&& (lease.grant.git_author != fresh.git_author || lease.grant.git_name != fresh.git_name) {
		return error(unavailable)
	}
	if lease.request.action in ['upload', 'attach', 'page', 'download']
		&& !contracts.transfer_reach(lease.grant.use_machine, fresh.use_machine, lease.grant.folders == fresh.folders) {
		return error(unavailable)
	}
	if !contracts.workspace_release(admitted(lease.request, lease.grant), admitted(lease.request, fresh),
		lease.grant.tools == fresh.tools, lease.grant.generation, fresh.generation) {
		return error(unavailable)
	}
}
