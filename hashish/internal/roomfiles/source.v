module roomfiles

import hashish.internal.contracts

// A suggestion names a logical machine path. Opening or sending it still
// requires a fresh grant, just like a FileSpot read from a saved message.
pub struct FileSuggestion {
pub:
	key          string
	subject      FileSpot
	kind         string
	label        string
	typed        string
	hint         string
	score        int
	continuation string
}

pub struct FileSuggestions {
pub:
	items   []FileSuggestion
	partial bool
}

@[params]
pub struct FileSuggestOptions {
pub:
	folder         string
	other          bool
	hint           string
	mention_folder string = 'Mention this folder'
	cancelled      fn () bool = not_cancelled
}

struct FileSource {
	mode    int
	machine string
	home    string
	start   string
	query   string
	folder  string
	term    string
	typed   string
	hint    string
	action  string
}

fn source_mode(query string, other bool) !int {
	if query.len > 4096 || !clean(query) { return error(unavailable) }
	return contracts.file_source_mode(other, file_path_query(query))
}

fn file_source(mode int, machine string, home string, query string, opts FileSuggestOptions) !FileSource {
	start := if opts.folder == '' { home } else { opts.folder }
	if !mention_machine(machine) || !placed_path(start) || !clean(start)
		|| (home != '' && (!placed_path(home) || !clean(home)))
		|| opts.hint.len > 255 || !clean(opts.hint) || opts.mention_folder.len > 255
		|| !clean(opts.mention_folder) { return error(unavailable) }
	step := if mode == 3 { file_path_step(query, home, start)! } else { FilePathStep{start, query, ''} }
	return FileSource{mode, machine, home, start, query, step.folder, step.prefix, step.typed,
		if mode == 2 { opts.hint } else { '' }, opts.mention_folder}
}

fn source_label(name string, is_folder bool) string {
	return if is_folder && !name.ends_with('/') { name + '/' } else { name }
}

fn (src FileSource) item(path string, kind string, label string, typed string, hint string,
	score int, continuation string) !FileSuggestion {
	subject := FileSpot{machine: src.machine, path: path}
	if !subject.mention_subject() { return error(unavailable) }
	return FileSuggestion{src.machine + ' ' + path, subject, kind, label,
		if typed == label { '' } else { typed }, hint, score, continuation}
}

fn (src FileSource) hit(hit FileHit, canonical string, count int, index int) !FileSuggestion {
	step := src.mode == 3
	base := if step { canonical } else { src.folder }
	names := split_names(hit.path, !base.starts_with('/'))
	if hit.kind !in ['directory', 'file'] || (step && names.len != 1)
		|| names.any(it in ['', '.', '..']) || (!step && hit.score !in 1 .. 101) {
		return error(unavailable)
	}
	listed := appended_path(base, hit.path)!
	path := if step && hit.placed != '' { hit.placed } else { listed }
	is_folder := hit.kind == 'directory'
	said := match src.mode {
		3 { machine_path(listed)!.step_label(src.typed, src.start, src.home) }
		2 { machine_path(path)!.label('', src.home) }
		else { hit.path }
	}
	label := source_label(said, is_folder)
	entered := source_label(src.typed + hit.path, is_folder)
	ends := hit.path.contains_any(',;:!?"') || hit.path.runes().any(mention_space(it))
	more := contracts.file_source_continue(src.mode, is_folder, ends)
	score := if step { contracts.file_source_score(count, index, src.term == '') } else { hit.score }
	return src.item(path, hit.kind, label, if step { entered } else { '' }, src.hint, score,
		if more { entered } else { '' })
}

// Preserve cross-place scores. In completion order the containing folder
// ranks first on entry and last once a name is being typed.
fn (src FileSource) suggestions(canonical string, matches FileMatches, current bool, cancelled bool,
	kind string) !FileSuggestions {
	count := matches.entries.len
	reply := contracts.file_source_reply(src.mode, current, cancelled, kind in ['missing', 'file'],
		kind == 'folder', count)
	if reply == 0 { return error(unavailable) }
	if reply == 1 { return FileSuggestions{} }
	if !placed_path(canonical) || !clean(canonical) { return error(unavailable) }
	mut items := []FileSuggestion{cap: count + 1}
	for i, hit in matches.entries {
		items << src.hit(hit, canonical, count, i)!
	}
	if src.mode == 3 {
		name := machine_path(canonical)!.step_label(src.typed, src.start, src.home)
		typed := if src.term == '' { src.query } else { src.typed }
		items << src.item(canonical, 'directory', source_label(name, true), typed, src.action,
			contracts.file_source_score(count, count, src.term == ''), '')!
	}
	return FileSuggestions{items, matches.partial}
}

// Ordinary file reads can use a folder grant. The composer requires Use
// for every lookup. Narrow this copy only, including index and link reads.
fn (h FileHold) source_hold() !FileHold {
	held := h.grant
	if !held.use_machine || held.home == '' { return error(unavailable) }
	folders := held.folders.clone()
	ws := h.server.workspace
	check := ws.authorize
	guard := fn [check, held, folders] (req Request) Grant {
		g := check(req)
		stable := req.action != 'hold' || (g.home == held.home && g.folders == folders)
		if !contracts.file_source_access(held.use_machine, g.use_machine, stable
			&& held.tools == g.tools, held.generation, g.generation) {
			return Grant{}
		}
		return g
	}
	limited := Workspace{ ...ws, authorize: guard }
	server := FileServer{ ...h.server, workspace: limited }
	return FileHold{ ...h, server: server }
}

// A path-shaped query never reaches another place, even for authorization.
// Retain the placement lease through the lookup so a changed source grant
// or a revoked link destination cannot release rows or signal absence.
pub fn (origin FileHold) suggest_files(query string, opts FileSuggestOptions) !FileSuggestions {
	mode := source_mode(query, opts.other)!
	if mode == 0 { return FileSuggestions{} }
	if opts.cancelled() { return error(unavailable) }
	h := origin.source_hold()!
	initial := h.active()!
	src := file_source(mode, h.request.machine, initial.home, query, opts)!
	step := mode == 3
	found := h.select_path(src.folder, if step { 'complete' } else { 'search' })!
	canonical := found.access.lease.request.path
	mut matches := FileMatches{}
	if found.at.kind == 'folder' {
		lookup := LookupOptions{cancelled: opts.cancelled}
		if step {
			ws := h.completion_workspace(found.access)!
			matches = ws.complete(src.machine, canonical, src.term, lookup)!
		} else {
			matches = h.server.workspace.search(src.machine, canonical, src.term, lookup)!
		}
	}
	cancelled := opts.cancelled()
	h.active()!
	current := h.server.allowed(found.access)
	return src.suggestions(canonical, matches, current, cancelled, found.at.kind)
}
