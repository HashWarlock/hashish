module roomgit

// See docs/vroom/PI-LICENSE. The revision list follows Roam's Git backend.
// Working edits form a single live entry before the current branch history.
import encoding.utf16
import hashish.internal.contracts
import hashish.internal.model { sha }
import json2
import os
import time

pub struct Revision {
pub:
	revision string
	kind     string
	short    string
	title    string
	author   string
	at       i64
}

pub struct Base {
pub:
	name     string
	revision string
}

pub struct Stack {
pub:
	root      string
	backend   string
	branch    string
	base      ?Base
	revisions []Revision
	cut       bool
	review    string
}

pub struct Range {
pub:
	review string
	from   string
	to     string
}

struct View {
	stack Stack
	head  string
	hidden map[string]bool
}

struct Ends {
	before string
	after  string
	hidden map[string]bool
}

fn commit_id(value string) bool {
	return value.len in [40, 64] && value.bytes().all(it.is_hex_digit() && !it.is_capital())
}

fn (repo Repo) ref(name string) !string {
	out := repo.capture(['rev-parse', '--verify', '--quiet', name + '^{commit}'], 4096, false)!
	if out.code == 1 { return '' }
	id := out.text.trim_space()
	if out.code != 0 || !commit_id(id) { return error(unavailable) }
	return id
}

fn (repo Repo) symbolic(name string) !string {
	out := repo.capture(['symbolic-ref', '--quiet', '--short', name], 4096, false)!
	if out.code == 1 { return '' }
	value := out.text.trim_space()
	if out.code != 0 || value == '' || value.starts_with('-') || !repo.host.clean(value) {
		return error(unavailable)
	}
	return value
}

fn (repo Repo) base_of(branch string, head string) !Base {
	origin := repo.symbolic('refs/remotes/origin/HEAD')!
	mut names := ['origin/main', 'origin/master', 'main', 'master']
	if origin.starts_with('origin/') { names.prepend(origin) }
	for name in names {
		if name == branch { continue }
		ref := if name.starts_with('origin/') { 'refs/remotes/' + name } else { 'refs/heads/' + name }
		target := repo.ref(ref)!
		if target == '' { continue }
		out := repo.capture(['merge-base', head, target], 4096, false)!
		if out.code == 1 { continue }
		id := out.text.trim_space()
		if out.code != 0 || !commit_id(id) { return error(unavailable) }
		return Base{name, id}
	}
	return Base{}
}

fn clipped(text string, limit int) string {
	if text.len <= limit { return text }
	units := utf16.encode(text)
	if units.len <= limit { return text }
	count := if units[limit] >= 0xdc00 && units[limit] <= 0xdfff { limit - 1 } else { limit }
	return utf16.decode(units[..count])
}

// A display record is never a Git selector. Validate source identity
// separately before allowing a revision into the executable timeline.
fn revision_row(fields []string, clean fn (string) bool) !Revision {
	if fields.len != 5 { return error(unavailable) }
	author, title := fields[2], fields[4]
	seconds := fields[3].i64()
	if seconds < 0 || seconds > 9223372036854775 || seconds.str() != fields[3]
		|| !clean(author) || !clean(title) { return error(unavailable) }
	return Revision{fields[0], 'commit', clipped(fields[1], 40), clipped(title, 500),
		clipped(author, 200), seconds * 1000}
}

// NUL terminates the subject as well as separating fields, so a control
// character in a commit message cannot synthesize another record.
fn revisions(text string, clean fn (string) bool) ![]Revision {
	if text == '' { return []Revision{} }
	if !text.ends_with('\x00') { return error(unavailable) }
	fields := text[..text.len - 1].split('\x00')
	if fields.len % 5 != 0 || fields.len > 1005 { return error(unavailable) }
	mut rows := []Revision{}
	for i := 0; i < fields.len; i += 5 {
		id, short := fields[i], fields[i + 1]
		if !contracts.git_revision_source(commit_id(id), short != '', id.starts_with(short)) {
			return error(unavailable)
		}
		rows << revision_row(fields[i..i + 5], clean)!
	}
	return rows
}

// A staged rename followed by a large working edit can look like a
// deletion and addition in the combined diff. Keep the index's original
// path restriction even if the edited bytes no longer match the source.
fn hidden_renames(status string, valid fn (string) bool) !map[string]bool {
	fields := records(status)!
	mut hidden := map[string]bool{}
	for i := 0; i < fields.len; i++ {
		entry := fields[i]
		if entry.len < 4 || entry[2] != ` ` { return error(unavailable) }
		if !entry[..2].contains_any('RC') { continue }
		i++
		if i >= fields.len || fields[i] == '' { return error(unavailable) }
		if !valid(fields[i]) { hidden[entry[3..]] = true }
	}
	return hidden
}

fn (repo Repo) view() !View {
	branch := repo.symbolic('HEAD')!
	head := repo.ref('HEAD')!
	status := repo.must(['status', '--porcelain=v1', '--find-renames', '-z', '--untracked-files=normal',
		'--ignore-submodules=all'], 8388608)!
	mut rows := []Revision{}
	if status != '' {
		rows << Revision{ revision: 'working', kind: 'working', at: time.now().unix_milli() }
	}
	mut base := ?Base(none)
	mut cut := false
	mut span := head
	if head != '' {
		candidate := repo.base_of(branch, head)!
		if candidate.name != '' {
			base = candidate
			span = candidate.revision + '..' + head
		}
		text := repo.must(['log', '-z', '--format=%H%x00%h%x00%an%x00%at%x00%s', '-n', '201',
			span, '--'], 4194304)!
		commits := revisions(text, repo.host.clean)!
		count := contracts.git_visible(commits.len, true)
		cut = count < commits.len
		rows << commits[..count]
	}
	// Bind the review to the branch, worktree status, identity and live
	// grant, excluding the volatile timestamp. Patches are live reads.
	review := sha(json2.encode([repo.host.binding, repo.config, branch, head, span, sha(status)]))
	root := '/' + repo.host.folder.join('/')
	return View{Stack{root, 'git', branch, base, rows, cut, review}, head,
		hidden_renames(status, repo.host.valid)!}
}

pub fn (host Host) stack() !Stack {
	repo := host.open()!
	view := repo.view()!
	repo.current()!
	return view.stack
}

fn (repo Repo) ends(selected Range) !Ends {
	view := repo.view()!
	rows := view.stack.revisions
	ids := rows.map(it.revision)
	older, newer := ids.index(selected.from), ids.index(selected.to)
	if !contracts.git_range(rows.len, older, newer, selected.review == view.stack.review) {
		return error(unavailable)
	}
	first, last := ids[older], ids[newer]
	after := if last == 'working' { '' } else { last }
	hidden := if after == '' { view.hidden.clone() } else { map[string]bool{} }
	mut parent := ''
	mut verified := false
	mut root := false
	if first != 'working' {
		line := repo.must(['rev-list', '-n', '1', '--parents', first, '--'], 65536)!.trim_space().split(' ')
		verified = line.len > 0 && line[0] == first && line.all(commit_id(it))
		if line.len > 1 { parent = line[1] }
		root = line.len == 1 && !os.exists(os.join_path(repo.root, '.git', 'shallow'))
	}
	match contracts.git_before(first == 'working', view.head != '', verified, parent != '', root) {
		1 {
			tree := repo.must(['hash-object', '-t', 'tree', '--stdin'], 4096)!.trim_space()
			if commit_id(tree) { return Ends{tree, after, hidden} }
		}
		2 { return Ends{view.head, after, hidden} }
		3 { return Ends{parent, after, hidden} }
		else {}
	}
	return error(unavailable)
}

fn (repo Repo) release(review string) ! {
	if repo.view()!.stack.review != review { return error(unavailable) }
	repo.current()!
}

pub struct Repository {
pub:
	kind  string
	stack ?Stack
}

// Absence has a distinct result. An unsafe .git directory, unreadable
// metadata or revoked grant is still an error.
pub fn (host Host) repository() !Repository {
	root := host.placed_root()!
	os.lstat(os.join_path(root, '.git')) or {
		if !os.is_not_exist(err) { return error(unavailable) }
		host.check()!
		return Repository{kind: 'none'}
	}
	return Repository{kind: 'repository', stack: host.stack()!}
}
