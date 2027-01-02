module roomgitpane

import encoding.html
import hashish.internal.roomgit
import strings

fn attr(condition bool, name string) string {
	return if condition { ' ' + name } else { '' }
}

fn digits(n int) string {
	s := n.str()
	mut out := ''
	for i, ch in s {
		if i > 0 && (s.len - i) % 3 == 0 { out += ',' }
		out += ch.ascii_str()
	}
	return out
}

fn count(n i64, compact bool) string {
	if n < 1000 || !compact { return n.str() }
	divisor := if n >= 1000000000 {
		1000000000
	} else if n >= 1000000 {
		1000000
	} else {
		1000
	}
	suffix := if divisor == 1000 {
		'K'
	} else if divisor == 1000000 {
		'M'
	} else {
		'B'
	}
	tenths := (n * 10 + divisor / 2) / divisor
	tail := if tenths % 10 != 0 { '.' + (tenths % 10).str() } else { '' }
	return (tenths / 10).str() + tail + suffix
}

fn counts(added i64, removed i64, compact bool) string {
	mut label := ''
	if added > 0 { label += '+' + count(added, compact) }
	if removed > 0 { label += '−' + count(removed, compact) }
	return label
}

fn detail(f roomgit.Change) string {
	if f.additions < 1000 && f.deletions < 1000 { return '' }
	mut parts := []string{}
	if f.additions > 0 { parts << 'Added: ' + digits(f.additions) }
	if f.deletions > 0 { parts << 'Removed: ' + digits(f.deletions) }
	return parts.join(' · ')
}

fn (p Pane) tree(mut out strings.Builder, nodes []roomgit.TreeNode, depth int) ! {
	if depth > 64 { return error(invalid) }
	for node in nodes {
		path := html.escape(node.path)
		name := html.escape(node.name)
		if node.kind == 'file' {
			f := node.file
			info := detail(f)
			hint := if info == '' { '' } else { ' aria-description="' + info + '"' }
			out.write_string('<button data-action="pick" data-path="${path}" data-vcs-tree-file="${path}" data-vkey="pick:${path}"${hint}><span>${name}</span>${counts(f.additions, f.deletions, true)}</button>')
			if info != '' { out.write_string('<span role="tooltip">' + info + '</span>') }
		} else if node.kind == 'new' {
			open := p.open_folders[node.path]
			out.write_string('<button data-vcs-tree-folder="${path}" data-action="folder" data-path="${path}" aria-expanded="${open}" data-vkey="folder:${path}">${name} (${node.files})</button>')
			if open {
				out.write_string('<div data-vkey="children:${path}" aria-disabled="${p.waiting(node.path)}">')
				if failure := p.folder_errors[node.path] {
					out.write_string('<p role="alert">${html.escape(failure)}</p>')
				} else if nested := p.listings[node.path] {
					p.tree(mut out, nested.tree(node.path)!, depth + 1)!
				}
				out.write_string('</div>')
			}
		} else {
			out.write_string('<div data-vkey="group:${path}"><strong>${name}</strong>')
			p.tree(mut out, node.children, depth + 1)!
			out.write_string('</div>')
		}
		if out.len > 8388608 { return error(invalid) }
	}
}

fn (p Pane) header(mut out strings.Builder) {
	out.write_string('<header data-vkey="controls"><button data-vcs-refresh data-action="refresh" data-vkey="refresh">Refresh</button>')
	for layout in ['unified', 'split'] {
		out.write_string('<button data-action="layout" data-key="${layout}" data-vcs-layout="${layout}" aria-pressed="${p.layout == layout}">${layout.capitalize()}</button>')
	}
	if p.working() && p.stack.revisions.len > 1 {
		for scope in ['uncommitted', 'branch'] {
			out.write_string('<button data-vcs-scope data-action="scope" data-key="${scope}" aria-pressed="${p.branch == (scope == 'branch')}">${scope.capitalize()}</button>')
		}
	}
	if !p.working() || p.branch {
		commits := p.stack.revisions.filter(it.kind == 'commit')
		if commits.len > 0 {
			out.write_string('<button data-action="revision">All changes</button>')
		}
		for i, r in commits {
			if i == 5 && !p.all_commits {
				out.write_string('<button data-vcs-all-commits data-action="commits">Show all ${commits.len} commits</button>')
				break
			}
			id := html.escape(r.revision)
			out.write_string('<button data-action="revision" data-vcs-revision="${id}" data-key="${id}">${html.escape(r.short)} ${html.escape(r.title)}</button>')
		}
	}
	out.write_string('</header>')
}

fn (p Pane) render() !string {
	mut out := strings.new_builder(1024)
	out.write_string('<section data-vcs-pane data-layout="${p.layout}" aria-label="Changes">')
	p.header(mut out)
	if p.failure != '' {
		out.write_string('<p role="alert">${html.escape(p.failure)}</p>')
	} else if root := p.listings[''] {
		mut a, mut d := i64(0), i64(0)
		for f in root.files {
			a += f.additions
			d += f.deletions
		}
		out.write_string('<button data-vcs-navigator data-action="navigate" aria-expanded="${p.navigating}">Files ${counts(a, d, false)}</button>')
		out.write_string('<nav data-vkey="files" aria-label="Files" aria-disabled="${p.loading}">')
		p.tree(mut out, root.tree('')!, 0)!
		out.write_string('</nav>')
		items, mode := p.shown()
		out.write_string('<div data-vkey="list" data-vcs-file-list${attr(p.loading, 'data-stale')}>')
		if mode == 3 && root.files.len <= 100 {
			out.write_string('<button data-action="all">All files</button>')
		}
		if mode == 2 {
			out.write_string('<p>Many files changed: pick one in the file list to see its diff.</p>')
		} else if mode == 0 && root.folders.len == 0 {
			out.write_string('<p>Nothing changed in this range.</p>')
		} else {
			for file in items {
				p.section(mut out, file, mode == 3)
				if out.len > 8388608 { return error(invalid) }
			}
		}
		out.write_string('</div>')
	} else if p.loading {
		out.write_string('<p>Loading…</p>')
	} else {
		out.write_string('<p>Nothing changed in this range.</p>')
	}
	out.write_string('</section>')
	return out.str()
}
