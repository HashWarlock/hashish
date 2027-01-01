module roomgit

// Pi VCS changes-route.ts, tree-model.ts and send.ts (MIT, docs/vroom/PI-LICENSE).
// All inputs are in memory. A pane route never grants access to a repository.
import encoding.utf8
import encoding.utf16
import hashish.internal.contracts
import strings

const invalid_pane = 'Invalid Changes pane input'

pub struct ChangesRoute {
pub:
	conversation string
	inner        []string
}

pub fn changes_route(segments []string) !ChangesRoute {
	key := segments[0] or { '' }
	mode := contracts.pane_route(segments.len > 0, key.len, key.len > 0 && key[0] != `0`,
		key.len <= 20 && key.bytes().all(it.is_digit()))
	if mode == 1 { return ChangesRoute{} }
	if mode != 2 { return error(invalid_pane) }
	return ChangesRoute{key, segments[1..].clone()}
}

pub fn (r ChangesRoute) segments() ![]string {
	if r.conversation == '' {
		if r.inner.len != 0 { return error(invalid_pane) }
		return []
	}
	changes_route([r.conversation])!
	mut result := [r.conversation]
	result << r.inner
	return result
}

pub struct TreeNode {
pub:
	kind     string
	name     string
	path     string
	files    int
	file     Change
	children []TreeNode
}

struct TreeEntry {
	names []string
	count int
	node  TreeNode
}

fn pane_string(s string, limit int) bool {
	return s.len <= 4 * limit && !s.contains_u8(0) && utf8.validate_str(s)
		&& (s.len <= limit || utf16.encode(s).len <= limit)
}

// Preserve the machine's slash-separated paths on Windows as well. Opening
// a folder must not accidentally disclose any sibling in an unfiltered batch.
fn pane_parts(path string, within string) ![]string {
	if !pane_string(path, 4096) || path.count('/') >= 64
		|| (within != '' && !path.starts_with(within + '/')) { return error(invalid_pane) }
	parts := path.split('/')
	if parts.any(it in ['', '.', '..']) { return error(invalid_pane) }
	skip := if within == '' { 0 } else { within.count('/') + 1 }
	if skip >= parts.len { return error(invalid_pane) }
	return parts[skip..].clone()
}

fn tree_order(left &TreeNode, right &TreeNode) int {
	if (left.kind == 'file') != (right.kind == 'file') {
		return if left.kind == 'file' { 1 } else { -1 }
	}
	// Compare the original siblings before their single-child chains fold.
	return path_order(left.name.all_before('/'), right.name.all_before('/'))
}

fn pane_nodes(entries []TreeEntry, depth int, prefix string) ![]TreeNode {
	mut groups := map[string][]TreeEntry{}
	for item in entries { groups[item.names[depth]] << item }
	mut nodes := []TreeNode{cap: groups.len}
	for name, items in groups {
		path := prefix + name
		if items.len == 1 && items[0].names.len == depth + 1 {
			nodes << TreeNode{...items[0].node, name: name, path: path}
			continue
		}
		mut total := 0
		for child in items {
			// A leaf cannot be a parent or occur twice.
			if child.names.len <= depth + 1 { return error(invalid_pane) }
			total = contracts.pane_count(total, child.count)
			if total < 0 { return error(invalid_pane) }
		}
		children := pane_nodes(items, depth + 1, path + '/')!
		if children.len == 1 && children[0].kind != 'file' {
			nodes << TreeNode{...children[0], name: name + '/' + children[0].name}
		} else {
			nodes << TreeNode{kind: 'folder', name: name, path: path, files: total, children: children}
		}
	}
	nodes.sort_with_compare(tree_order)
	return nodes
}

// Use the Files returned by the authorized host. Collapsed new folders
// carry their full count and load their children only when opened.
pub fn (batch Files) tree(within string) ![]TreeNode {
	if batch.files.len > 3000 || batch.folders.len > 3000 { return error(invalid_pane) }
	if within != '' { pane_parts(within, '')! }
	mut entries := []TreeEntry{}
	for file in batch.files {
		entries << TreeEntry{pane_parts(file.path, within)!, 1, TreeNode{kind: 'file', file: file}}
	}
	for folder in batch.folders {
		if folder.files < 1 { return error(invalid_pane) }
		entries << TreeEntry{pane_parts(folder.path, within)!, folder.files, TreeNode{kind: 'new', files: folder.files}}
	}
	return pane_nodes(entries, 0, if within == '' { '' } else { within + '/' })!
}

pub struct SentComment {
pub:
	comment  string
	path     string
	side     string
	line     int
	end_line int
	quote    []string
	body     string
	reply    bool
}

fn review_escape(text string) string {
	return text.replace('&', '&amp;').replace('"', '&quot;').replace('<', '&lt;').replace('>', '&gt;')
}

// Format authorized review input only. Delivery and principal selection
// belong to the session host and cannot be supplied in an attribute.
pub fn comments_text(root string, notes []SentComment) !string {
	if root == '' || !pane_string(root, 4096) || notes.len > 3000 { return error(invalid_pane) }
	mut out := strings.new_builder(256)
	out.write_string('<review-comments root="${review_escape(root)}">\n')
	for index, note in notes {
		if note.comment == '' || !pane_string(note.comment, 4096) || note.body == ''
			|| !pane_string(note.body, 8000) || note.side !in ['old', 'new'] || note.line < 1
			|| note.end_line < note.line || note.quote.len > 50 { return error(invalid_pane) }
		pane_parts(note.path, '')!
		if index > 0 { out.write_u8(10) }
		span := if note.line == note.end_line { note.line.str() } else { '${note.line}-${note.end_line}' }
		reply := if note.reply { ' reply="true"' } else { '' }
		out.write_string('<comment id="${review_escape(note.comment)}" path="${review_escape(note.path)}" side="${note.side}" lines="${span}"${reply}>')
		if note.quote.len > 0 {
			for line in note.quote {
				if !pane_string(line, 4000) { return error(invalid_pane) }
			}
			quoted := review_escape(note.quote.join('\n'))
			out.write_string('\n<quote>\n${quoted}\n</quote>')
		}
		out.write_string('\n<text>${review_escape(note.body)}</text>\n</comment>')
		if out.len > 4 * 1024 * 1024 { return error(invalid_pane) }
	}
	out.write_string('\n</review-comments>')
	return out.str()
}
