module roomgit

import encoding.utf16
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.nativefs

pub struct Change {
pub:
	path      string
	status    string
	previous  string @[omitempty]
	additions int
	deletions int
	binary    bool
}

pub struct Folder {
pub:
	path  string
	files int
}

pub struct Files {
pub:
	files   []Change
	folders []Folder
	cut     bool
}

struct Batch {
	rows  []Change
	fresh map[string]bool
}

struct Counts {
	plus   int
	minus  int
	binary bool
	old    string
}

fn records(text string) ![]string {
	if text == '' { return []string{} }
	if !text.ends_with('\x00') || text.count('\x00') > 98304 { return error(unavailable) }
	return text[..text.len - 1].split('\x00')
}

fn decimal(value string) !int {
	count := value.int()
	if count < 0 || count > 2147483647 || count.str() != value { return error(unavailable) }
	return count
}

// A rename ends the numstat header with a tab, followed by two NUL records.
// Never infer that a missing or inconsistent count means an unchanged file.
fn numstat(text string) !map[string]Counts {
	items := records(text)!
	mut counts := map[string]Counts{}
	for i := 0; i < items.len; {
		header := items[i].split_nth('\t', 3)
		i++
		if header.len != 3 { return error(unavailable) }
		mut path := header[2]
		mut previous := ''
		if path == '' {
			if i + 1 >= items.len { return error(unavailable) }
			previous, path = items[i], items[i + 1]
			i += 2
			if previous == '' { return error(unavailable) }
		}
		if path == '' || path in counts { return error(unavailable) }
		if header[0] == '-' && header[1] == '-' {
			counts[path] = Counts{ binary: true, old: previous }
		} else {
			counts[path] = Counts{decimal(header[0])!, decimal(header[1])!, false, previous}
		}
	}
	return counts
}

fn name_status(status string) ![]Change {
	fields := records(status)!
	mut rows := []Change{}
	mut seen := map[string]bool{}
	for i := 0; i < fields.len; {
		code := fields[i]
		i++
		if code == '' || i >= fields.len { return error(unavailable) }
		kind := match code[0] {
			`A` { 'added' }
			`M`, `U` { 'modified' }
			`D` { 'deleted' }
			`T` { 'typechange' }
			`R` { 'renamed' }
			`C` { 'copied' }
			else { return error(unavailable) }
		}
		mut previous := ''
		if kind in ['copied', 'renamed'] {
			if code.len != 4 || !code[1..].bytes().all(it.is_digit()) || code[1..].int() > 100
				|| i + 1 >= fields.len || fields[i] == '' { return error(unavailable) }
			previous = fields[i]
			i++
		} else if code.len != 1 {
			return error(unavailable)
		}
		path := fields[i]
		i++
		if path in seen { return error(unavailable) }
		seen[path] = true
		rows << Change{path: path, status: kind, previous: previous}
	}
	return rows
}

fn (row Change) measured(count Counts) Change {
	return Change{...row, additions: count.plus, deletions: count.minus, binary: count.binary}
}

fn tracked(status string, stats string) ![]Change {
	mut rows := name_status(status)!
	counts := numstat(stats)!
	if rows.len != counts.len { return error(unavailable) }
	for i, row in rows {
		count := counts[row.path]
		if !contracts.git_count_source(row.path in counts, count.old == row.previous) { return error(unavailable) }
		rows[i] = row.measured(count)
	}
	return rows
}

fn (ends Ends) arguments() []string {
	return if ends.after == '' { [ends.before] } else { [ends.before, ends.after] }
}

fn (repo Repo) changes(ends Ends, folder string) !Batch {
	mut args := ['diff', '--no-ext-diff', '--no-textconv', '--ignore-submodules=all', '-M', '-z']
	mut paths := ['--']
	if folder != '' {
		if !repo.host.valid(folder) { return error(unavailable) }
		paths << folder
	}
	mut tail := ends.arguments()
	tail << paths
	args << '--name-status'
	args << tail
	status := repo.must(args, 8388608)!
	args[6] = '--numstat'
	stats := repo.must(args, 8388608)!
	mut rows := tracked(status, stats)!
	mut fresh := map[string]bool{}
	if ends.after == '' {
		mut files := ['ls-files', '--others', '--exclude-standard', '-z']
		files << paths
		for file in records(repo.must(files, 8388608)!)! {
			if file == '' || file in fresh { return error(unavailable) }
			fresh[file] = true
			rows << Change{ path: file, status: 'added' }
		}
	}
	if rows.len > 32768 { return error(unavailable) }
	return Batch{rows.filter(it.path !in ends.hidden), fresh}
}

fn (repo Repo) allowed(change Change) bool {
	return repo.host.valid(change.path) && (change.previous == '' || repo.host.valid(change.previous))
}

// The first 200 visible untracked files are counted in Git's enumeration
// order, before sorting. Never read more than 1 MiB from one regular file.
fn (repo Repo) counted(row Change, index int) Change {
	if index >= 200 { return row }
	snap := nativefs.prefix_under(repo.root, row.path.split('/'), 1048576) or { return row }
	if !contracts.git_count_untracked(index, snap.file.size, snap.file.size == snap.data.len) {
		return row
	}
	body := snap.data.bytestr()
	if body.contains_u8(0) { return Change{ ...row, binary: true } }
	if !utf8.validate_str(body) || body == '' { return row }
	lines := body.count('\n') + if body.ends_with('\n') { 0 } else { 1 }
	return Change{ ...row, additions: lines }
}

fn path_order(a string, b string) int {
	if a.is_pure_ascii() && b.is_pure_ascii() {
		return if a == b { 0 } else if a < b { -1 } else { 1 }
	}
	x, y := utf16.encode(a), utf16.encode(b)
	for i in 0 .. int_min(x.len, y.len) {
		if x[i] != y[i] { return int(x[i]) - int(y[i]) }
	}
	return x.len - y.len
}

fn sort_file(a &Change, b &Change) int {
	return path_order(a.path, b.path)
}

fn sort_folder(a &Folder, b &Folder) int {
	return path_order(a.path, b.path)
}

pub fn (host Host) files(selected Range, folder string) !Files {
	repo := host.open()!
	ends := repo.ends(selected)!
	batch := repo.changes(ends, folder)!
	visible := batch.rows.filter(repo.allowed(it))
	groups := repo.groups(visible, folder, ends.before)!
	folders := group_entries(groups)
	mut rows := []Change{}
	mut counted := 0
	for item in visible {
		if under(item.path, groups) { continue }
		if item.path in batch.fresh {
			rows << repo.counted(item, counted)
			counted++
		} else {
			rows << item
		}
	}
	rows.sort_with_compare(sort_file)
	size := contracts.git_visible(rows.len, false)
	shown := contracts.git_visible(folders.len, false)
	repo.release(selected.review)!
	return Files{rows[..size].clone(), folders[..shown].clone(), size < rows.len || shown < folders.len}
}

fn (repo Repo) authorized() bool {
	repo.current() or { return false }
	return true
}

pub fn (host Host) patch(selected Range, path string, full bool) !Patch {
	if !host.valid(path) { return error(unavailable) }
	repo := host.open()!
	ends := repo.ends(selected)!
	batch := repo.changes(ends, '')!
	found := batch.rows.filter(it.path == path)
	if found.len != 1 { return error(unavailable) }
	row := found[0]
	if !contracts.git_patch_allowed(row.path == path, host.valid(row.path),
		row.previous == '' || host.valid(row.previous), repo.authorized()) {
		return error(unavailable)
	}
	untracked := path in batch.fresh
	mut args := ['diff']
	if untracked {
		// The native open rejects links, special files and path traversal.
		nativefs.prefix_under(repo.root, path.split('/'), 0)!
		args << '--no-index'
	}
	args << ['--no-color', '--no-ext-diff', '--no-textconv', '-M']
	args << if full { '--unified=1000000000' } else { '--unified=3' }
	if untracked {
		args << ['--', '/dev/null', path]
	} else {
		args << '--ignore-submodules=all'
		args << ends.arguments()
		args << '--'
		if row.previous != '' { args << row.previous }
		args << path
	}
	out := repo.capture(args, 1048576, true)!
	if !contracts.git_patch_exit(untracked, out.code) || !host.clean(out.text) {
		return error(unavailable)
	}
	repo.release(selected.review)!
	return Patch{out.text, out.cut}
}
