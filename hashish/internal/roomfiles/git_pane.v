module roomfiles

import hashish.internal.roomgitcomments
import hashish.internal.roomgitpane

// Dispatch a request emitted by a trusted native pane. The workspace
// fixes the machine and root. Never accept the operation from browser HTML.
pub fn (w Workspace) answer_git_pane(machine string, path string, c roomgitpane.Call) !roomgitpane.Event {
	if c.id <= 0 || c.generation <= 0 { return error(unavailable) }
	response := roomgitpane.Event{ op: 'result', id: c.id }
	discussion := w.git_comments(machine, path)!
	match c.method {
		'stack' {
			reviewer := w.review(machine, path, 'git_stack')!
			stack := reviewer.stack() or { return error(unavailable) }
			mut notes := []roomgitpane.Note{}
			for row in discussion.list()! {
				notes << roomgitpane.Note{row.comment, row.parent, row.body, row.anchor.path, discussion.mine(row)}
			}
			reviewer.check()!
			return roomgitpane.Event{ ...response, stack: stack, notes: notes }
		}
		'files' {
			return roomgitpane.Event{ ...response, files: w.git_files(machine, path, c.range, c.folder)! }
		}
		'patch' {
			return roomgitpane.Event{ ...response, patch: w.git_patch(machine, path, c.range, c.path, c.full)! }
		}
		'comment' {
			discussion.comment(roomgitcomments.Selection{
				path:     c.path
				side:     c.side
				line:     c.line
				end_line: c.end_line
				quote:    c.quote
				review:   c.range.review
				from:     c.range.from
				to:       c.range.to
			}, c.body)!
		}
		'edit' { discussion.edit(c.comment, c.body)! }
		'reply' { discussion.reply(c.comment, c.body)! }
		else { return error(unavailable) }
	}
	return response
}
