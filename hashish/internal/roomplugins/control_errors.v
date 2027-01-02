module roomplugins

// Pi control/page-error-lines.ts. Call only on an authorized, public
// projection. The display layer never looks up a person or a session.
import time

const control_prefix = 'pi__control__plugins__'

// Names are metadata. A name does not grant access to the tool.
pub fn control_tool_names() []string {
	return ['apply', 'config', 'errors', 'restart', 'list', 'switch', 'sources', 'install', 'remove',
		'update', 'retry', 'check_updates', 'new'].map(control_prefix + it)
}

pub struct PageErrorRow {
pub:
	plugin    string
	kind      string
	message   string
	where     string
	component string
	stack     []string
	count     i64
	pages     int
	last      i64
	actor     string
	name      string
	owner     bool
}

pub struct AppliedErrors {
pub:
	plugin string
	errors int
}

pub fn applied_errors_line(applied []AppliedErrors) ?string {
	if applied.len == 0 { return none }
	each := applied.map('${it.plugin} ${it.errors}').join(', ')
	return 'page errors: ${each} (${control_prefix}errors)'
}

pub fn page_error_lines(errors []PageErrorRow, dropped i64) []string {
	mut lines := []string{}
	for e in errors {
		plugin := if e.plugin == '' { 'the page' } else { e.plugin }
		person := if e.name == '' { e.actor } else { e.name }
		owner := if e.owner { ', owner' } else { '' }
		source := if e.component == '' { '' } else { '${e.component} threw ' }
		place := if e.where == '' { '' } else { ' at ${e.where}' }
		pages := if e.pages == 1 { '1 page' } else { '${e.pages} pages' }
		message := e.message.all_before('\n')
		when := time.unix_milli(e.last).hhmmss()
		lines << '${plugin}: ${source}(${e.kind}) ${message}${place}, ×${e.count} in ${pages} (${person}${owner}), last ${when}Z'
		for frame in e.stack { lines << '    ${frame}' }
	}
	if lines.len == 0 { lines << 'No page errors.' }
	if dropped > 0 { lines << "${dropped} more dropped by the pages' and the server's bounds" }
	return lines
}
