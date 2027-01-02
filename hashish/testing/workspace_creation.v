module testing

import context
import hashish.internal.contracts
import hashish.internal.model { str_field }
import hashish.internal.roomroles
import sync

const make_options = ['pi.test-places.place', 'test.area', 'test.board', 'test.defaults', 'test.extra',
	'test.guide', 'test.leaf', 'test.login', 'test.seeded', 'test.session']

const making_items = ['test.poster', 'test.preset', 'test.switches', 'test.thread', 'test.tools']

fn workspace_maker(name string) bool {
	return name in ['pi.test-places.place', 'test.area', 'test.extra', 'test.leaf', 'test.session',
		'test.chat']
}

fn fixture_maker(name string) roomroles.CreationKind {
	workspace := workspace_maker(name)
	return roomroles.CreationKind{
		name:       name
		audience:   if (name !in make_options && name !in making_items) || name == 'test.tools' {
			0
		} else if name == 'test.login' {
			2
		} else {
			1
		}
		people:     if name == 'test.thread' { 2 } else { 3 }
		agents:     if name == 'test.thread' {
			2
		} else if name in ['test.defaults', 'test.guide', 'test.preset', 'test.switches'] {
			4
		} else {
			3
		}
		agent_tick: name != 'test.poster'
		workspace:  workspace
		leaf:       name in ['test.session', 'test.leaf', 'test.chat']
		session:    name == 'test.session'
		below:      name == 'test.preset'
		single:     name in ['test.defaults', 'test.preset', 'test.switches']
	}
}

struct CreationInput {
	rank     int
	worker   bool
	here     string
	catalog  roomroles.CreationCatalog
	occupied map[string]bool
}

fn (v &PeopleView) maker_installed(name string) bool {
	return match name {
		'test.extra' { !v.extra_absent }
		'test.session' { !v.session_absent }
		'test.board' { !v.boards_absent }
		'pi.test-places.place' { v.config.places }
		else { name in make_options || (v.config.making_rules && name in making_items) }
	}
}

fn (v &PeopleView) creation_input(at string, r WorkspaceReader) CreationInput {
	mut occupied := map[string]bool{}
	for key, row in v.docs {
		if !key.starts_with('thing/') || str_field(row.as_map(), 'workspace') != at { continue }
		name := str_field(row.as_map(), 'kind')
		if fixture_maker(name).single || v.creators[name].single { occupied[name] = true }
	}
	mut options := make_options.clone()
	if v.config.making_rules {
		options << making_items
		options.sort()
	}
	for name, _ in v.creators {
		if name !in options { options << name }
	}
	if v.creators.len > 0 { options.sort() }
	mut kinds := []roomroles.CreationKind{}
	mut limits := map[string]roomroles.CreationLimit{}
	scoped := v.config.session_items.len > 0 && v.row_kind(at) == 'test.session'
	for name in options {
		if scoped && name !in v.config.session_items { continue }
		if entry := v.creators[name] {
			kinds << entry
		} else {
			if !v.maker_installed(name) { continue }
			kinds << fixture_maker(name)
		}
		limit := v.make_limit(name)
		if limit.code != 0 { limits[name] = limit }
	}
	// The fixture names are unique and sorted. A missing parent kind
	// cannot safely be treated as a container.
	catalog := roomroles.CreationCatalog{kinds, limits}
	return CreationInput{r.rank, r.worker, v.row_kind(at), catalog, occupied}
}

// Keep the menu and the write on the same refusal ordering. Do not
// disclose a role shortfall when the kind has no maker for this caller.
fn (b CreationInput) reason(name string, workspace bool) int {
	for item in b.catalog.kinds {
		if item.name != name { continue }
		holds := b.catalog.holds(b.here)
		occupied := b.occupied[name]
		code := item.refusal(b.catalog.limits[name], b.rank, b.worker, holds, occupied)
		needs := if b.worker { item.agents } else { item.people }
		return contracts.making_reason(code, needs, workspace == item.workspace)
	}
	return 5
}

fn (b CreationInput) permits(name string, workspace bool) bool {
	if b.reason(name, workspace) != 0 { return false }
	// The original fixture has three Editor-or-higher families. The
	// optional catalog also has a Participant declaration.
	if name in making_items || name !in make_options { return true }
	item := fixture_maker(name)
	family := if workspace {
		2
	} else if item.agents == 4 {
		3
	} else {
		1
	}
	return contracts.creation_offered(b.rank, b.worker, family, true, b.catalog.holds(b.here), item.single && b.occupied[name])
}

fn (b CreationInput) refusal(name string, workspace bool) IError {
	code := b.reason(name, workspace)
	if code in [12, 13, 14, 15] {
		return error('forbidden/needs' + roomroles.ranks[code - 11].capitalize())
	}
	if code in [1, 2, 3, 4, 5, 6, 7, 8, 9, 11] {
		return error('forbidden/' + roomroles.creation_reasons[code])
	}
	return error('forbidden/notGiven')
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
	changes := memo.basis.catalog.changes(b.catalog)
	same := !changes.reload && changes.names.len == 0 && memo.basis.here == b.here
	if contracts.creation_refresh(memo.value.computations > 0, memo.basis.rank == b.rank, same, memo.basis.occupied == b.occupied) {
		kinds := b.catalog.offers(b.here, b.rank, b.worker, b.occupied)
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
	v := PeopleView{ locks: d.settings.locks, config: d.config, now: d.config.clock()!, docs: d.settings.cache, boards_absent: d.settings.boards_absent, extra_absent: d.settings.extra_absent, session_absent: d.settings.session_absent }
	d.workspace_boundary(q, v, v.now)!
	return CreationTurn{d, d.settings.kind_versions[q.kind], d.settings.extra_making}
}
