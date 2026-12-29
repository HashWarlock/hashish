module testing

import context
import hashish.internal.contracts
import hashish.internal.model { str_field }
import sync

const make_options = ['test.area', 'test.board', 'test.defaults', 'test.extra', 'test.guide',
	'test.leaf', 'test.login', 'test.seeded', 'test.session']

struct CatalogInput {
	boards   bool
	session  bool
	extra    bool
	children bool
}

struct CreationInput {
	rank          int
	worker        bool
	catalog       CatalogInput
	local_default bool
}

fn (v &PeopleView) creation_input(at string, r WorkspaceReader) CreationInput {
	mut occupied := false
	for key, row in v.docs {
		if key.starts_with('thing/') && str_field(row.as_map(), 'kind') == 'test.defaults'
			&& str_field(row.as_map(), 'workspace') == at {
			occupied = true
			break
		}
	}
	return CreationInput{r.rank, r.worker, CatalogInput{!v.boards_absent, !v.session_absent, !v.extra_absent, v.holds_children(v.row_kind(at))}, occupied}
}

fn (b CreationInput) permits(name string, workspace bool) bool {
	kind := match name {
		'test.board', 'test.seeded', 'test.login' { 1 }
		'test.area', 'test.extra', 'test.leaf', 'test.session' { 2 }
		'test.defaults', 'test.guide' { 3 }
		else { 0 }
	}
	if (kind == 2) != workspace { return false }
	installed := match name {
		'test.extra' { b.catalog.extra }
		'test.session' { b.catalog.session }
		'test.board' { b.catalog.boards }
		'test.login' { !b.worker }
		else { true }
	}
	return contracts.creation_offered(b.rank, b.worker, kind, installed, b.catalog.children, name == 'test.defaults' && b.local_default)
}

pub struct CreationOptions {
pub:
	kinds           []string
	computations    int
	catalog_updates int
}

@[heap]
struct CreationMemo {
	lock &sync.Mutex = sync.new_mutex()
mut:
	basis CreationInput
	value CreationOptions
}

@[noinit]
pub struct CreationMenu {
	held HeldWorkspace
	memo &CreationMemo
}

pub fn (w HeldWorkspace) creation_menu(ctx context.Context) !CreationMenu {
	m := CreationMenu{w, &CreationMemo{}}
	m.read(ctx)!
	return m
}

// A menu retains a list of names and its basis, never a grant.
pub fn (m CreationMenu) read(ctx context.Context) !CreationOptions {
	mut memo := m.memo
	memo.lock.lock()
	defer { memo.lock.unlock() }
	v, r, _, _ := m.held.read_workspace(ctx)!
	b := v.creation_input(m.held.at, r)
	same := memo.basis.catalog == b.catalog
	if contracts.creation_refresh(memo.value.computations > 0, memo.basis.rank == b.rank, same, memo.basis.local_default == b.local_default) {
		mut kinds := []string{}
		for name in make_options {
			if b.permits(name, name in ['test.area', 'test.extra', 'test.leaf', 'test.session']) {
				kinds << name
			}
		}
		updates := memo.value.catalog_updates + int(!same && memo.value.computations > 0)
		memo.value = CreationOptions{kinds, memo.value.computations + 1, updates}
		memo.basis = b
	}
	return CreationOptions{ ...memo.value, kinds: memo.value.kinds.clone() }
}

pub struct WorkspaceKindBinding {
pub:
	installed bool
	making    ?fn (context.Context) !
}

// The extra fixture accepts replaceable hooks. The session fixture
// retains its built-in behavior while installed.
pub fn (t TestThings) bind_workspace_kind(name string, binding WorkspaceKindBinding, ctx context.Context) !u64 {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if name !in ['test.session', 'test.extra'] || d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	if binding.making != none && (name != 'test.extra' || !binding.installed) {
		return error(unavailable)
	}
	mut settings := d.settings
	if name == 'test.session' {
		if settings.session_absent == binding.installed { settings.generation++ }
		settings.session_absent = !binding.installed
	} else {
		if settings.extra_absent == binding.installed { settings.generation++ }
		settings.extra_absent = !binding.installed
		settings.extra_making = binding.making
	}
	settings.kind_versions[name]++
	d.notify_workspace_catalog()
	return settings.kind_versions[name]
}

struct CreationTurn {
	binding    &PeopleDirectory
	generation u64
	hook       ?fn (context.Context) !
}

// Run the selected hook outside the writer. Recheck the binding and the
// selected registration on return, including hook-only replacements.
fn (w HeldWorkspace) prepare_creation(d &PeopleDirectory, q WorkspaceIntent, ctx context.Context) !CreationTurn {
	turn := d.creation_setup(q, ctx)!
	if q.kind == 'test.extra' {
		if run := turn.hook { run(ctx)! }
	}
	return turn
}

fn (d &PeopleDirectory) creation_setup(q WorkspaceIntent, ctx context.Context) !CreationTurn {
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	v := PeopleView{ config: d.config, now: d.config.clock()!, docs: d.settings.cache, boards_absent: d.settings.boards_absent, extra_absent: d.settings.extra_absent, session_absent: d.settings.session_absent }
	d.workspace_boundary(q, v, v.now)!
	return CreationTurn{d, d.settings.kind_versions[q.kind], d.settings.extra_making}
}
