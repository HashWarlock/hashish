module roomfs

import hashish.internal.contracts

pub struct DocumentSummary {
pub:
	text string
	cut  string
}

// The first line counts toward both budgets. Count lines without
// splitting the entire document, including the final empty line.
pub fn document_summary(markdown string, bytes int, lines int) DocumentSummary {
	head := 'Text now:'
	if bytes <= 0 || lines <= 0 { return DocumentSummary{} }
	mut left := bytes - head.len
	mut kept := 0
	mut start := 0
	mut end := 0
	mut total := 1
	for c in markdown {
		if c == `\n` { total++ }
	}
	for kept < total && kept + 1 < lines {
		next := markdown.index_after('\n', start) or { markdown.len }
		if !contracts.workspace_line(left, lines - kept - 1, next - start) { break }
		kept++
		left -= next - start + 1
		end = next
		start = next + 1
	}
	cut := if total == kept {
		''
	} else {
		'${total - kept} more lines; pi__markdown_documents__document__read gives the whole document'
	}
	return DocumentSummary{head + '\n' + markdown[..end], cut}
}
