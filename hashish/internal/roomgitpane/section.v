module roomgitpane

import encoding.html
import hashish.internal.roomgit
import strings

fn (p Pane) notes_for(mut out strings.Builder, file string, disabled string) {
	path := html.escape(file)
	out.write_string('<div data-vcs-thread data-vkey="threads">')
	for note in p.notes {
		if note.path != file { continue }
		id := html.escape(note.id)
		tag := if note.parent == '' { 'div' } else { 'article' }
		out.write_string('<${tag} data-vkey="note:${id}"><p>${html.escape(note.body)}</p>')
		if note.parent == '' {
			out.write_string('<button data-vcs-reply data-action="reply" data-path="${path}" data-key="${id}"${disabled}>Reply</button>')
		}
		if note.mine {
			out.write_string('<button data-vcs-edit data-action="edit" data-path="${path}" data-key="${id}"${disabled}>Edit</button>')
		}
		out.write_string('</${tag}>')
	}
	out.write_string('</div>')
	for f in p.forms {
		if f.path != file { continue }
		mode := p.form_mode(f)
		out.write_string('<div data-vkey="form:${f.id}"${attr(mode == 0, 'inert')}>')
		if f.detached {
			out.write_string('<blockquote>${html.escape(f.quote.join('\n'))}</blockquote>')
		}
		if f.failed != '' { out.write_string('<p role="alert">${html.escape(f.failed)}</p>') }
		out.write_string('<textarea data-vcs-comment-text data-vkey="text:${f.id}" aria-label="Your comment" maxlength="8000" data-action="type" data-key="${f.id}"${attr(f.saving != 0, 'readonly')}>${html.escape(f.body)}</textarea>')
		out.write_string('<button data-vcs-comment-save data-action="save" data-key="${f.id}"${attr(mode != 2 || f.body.trim_space() == '', 'disabled')}>Save</button>')
		out.write_string('<button data-action="cancel" data-key="${f.id}">Cancel</button></div>')
	}
}

fn (p Pane) section(mut out strings.Builder, f roomgit.Change, single bool) {
	path := html.escape(f.path)
	section := p.sections[f.path]
	open := p.expanded(f, single)
	disabled := attr(p.busy(f.path), 'disabled')
	title := if open { 'Collapse' } else { 'Expand' }
	out.write_string('<section data-vcs-file="${path}" data-vkey="file:${path}"><header>')
	out.write_string('<button data-action="expand" aria-expanded="${open}" data-path="${path}">${title}</button>')
	if f.previous != '' { out.write_string(html.escape(f.previous) + ' → ') }
	out.write_string('${path} ${counts(f.additions, f.deletions, false)}')
	if p.offer(f) {
		out.write_string('<button data-vkey="whole" data-action="whole" data-vcs-whole data-path="${path}" aria-pressed="${section.full}" aria-label="All lines in ${path}">All lines</button>')
	}
	out.write_string('<input type="checkbox" data-vkey="viewed" aria-label="Viewed" data-action="viewed" data-path="${path}"${attr(p.viewed[f.path], 'checked')}></header>')
	if open {
		if section.failed != '' {
			out.write_string('<p role="alert">${html.escape(section.failed)}</p>')
		} else if section.held {
			out.write_string('<button data-action="reveal" data-path="${path}">Show diff</button>')
		} else if section.mode_only {
			out.write_string('<p>No change of the text (mode or name only).</p>')
		} else {
			out.write_string('<div data-vkey="patch" data-vcs-diff>')
			for row in section.patch.rows {
				if row.kind != 'line' { continue }
				side := if row.new > 0 { 'new' } else { 'old' }
				line := if row.new > 0 { row.new } else { row.old }
				key := '${side}:${line}'
				selected := p.forms.any(it.path == f.path && it.side == side && !it.detached && line >= it.first && line <= it.last)
				out.write_string('<button data-vkey="${key}" data-action="line" data-vcs-line="${key}" data-key="${key}" data-path="${path}" data-change="${row.change}"${disabled}${attr(selected, 'data-selected')}><code>${html.escape(row.text)}</code></button>')
			}
			if section.cut {
				out.write_string('<p>This diff is too large to show whole: it ends here.</p>')
			}
			out.write_string('</div>')
		}
		p.notes_for(mut out, f.path, disabled)
	}
	out.write_string('</section>')
}
