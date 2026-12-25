module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, str_field }
import json2

const summary_page_size = 100
const summary_byte_limit = 64 * 1024

// Only committed, projected user and assistant text reaches this planner.
// No worker usage counters or task fields participate in a context estimate.
fn summary_model_message(role string, message string) json2.Any {
	return {
		'role':    json2.Any(role)
		'content': [json2.Any({
			'type': json2.Any('text')
			'text': message
		})]
	}
}

fn summary_token_sum(a i64, b i64) !i64 {
	n := contracts.durable_counter(a, b)
	if n < 0 || n > compaction_safe { return error('Vroom context estimate exceeds safe range') }
	return n
}

struct SummaryPrefix {
mut:
	items         []json2.Any
	records       []json2.Any
	left          int
	full          bool
	suffix_tokens i64
}

// The first entry beyond the review limit stays in the compaction view.
// It is the earliest possible retained entry for a partial cut. Later rows
// contribute to the budget without filling memory with a long transcript.
fn (mut prefix SummaryPrefix) append(item json2.Any) ! {
	row := item.as_map()
	text := str_field(row, 'message')
	if prefix.full {
		// Each projected entry has one plain text block and no usage or
		// tool calls. Count it directly without constructing a model row.
		prefix.suffix_tokens = summary_token_sum(prefix.suffix_tokens,
			compaction_estimate(compaction_units(text)))!
		return
	}
	message := summary_model_message(str_field(row, 'role'), text)
	size := encode(item).len + 1
	prefix.full = prefix.items.len == summary_page_size || size > prefix.left
	if prefix.full && prefix.items.len == 0 {
		return error('Vroom summary review exceeds byte limit')
	}
	if !prefix.full { prefix.left -= size }
	prefix.items << item
	prefix.records << json2.Any({
		'id':    field(row, 'id')
		'kind':  json2.Any('message')
		'model': [message]
	})
}

// Confirm a retained ordinal at its original commit. Descending revision
// order alone cannot detect a damaged pointer back into a hidden prefix.
fn check_retained_index(root string, product string, source string, ordinal int, revision int) ! {
	key := 'message-' + ordinal.str()
	index := chord.select_at(root, product, source, revision, [key])!
	if number(field(index.docs, key))! != revision {
		return error('Inconsistent Vroom summary boundary')
	}
}

fn summary_prefix(root string, product string, summary map[string]json2.Any, total int,
	previous int, text string, wrap_marker bool) !SummaryPrefix {
	// Reserve 1 KiB for the closed envelope, including its digest, bounded
	// product ID, room ID and numeric fields. Count escaped JSON bytes.
	mut prefix := SummaryPrefix{
		left: summary_byte_limit - 1024 - encode(json2.Any(text)).len
	}
	if previous > 0 {
		// Charge Pi's rendered marker for generation. Keep the original
		// review envelope and its digest stable for existing draft receipts.
		marker := if wrap_marker { summary_prefix_text + text + summary_suffix_text } else { text }
		prefix.records << json2.Any({
			'id':    json2.Any(previous)
			'head':  previous
			'kind':  'summary'
			'model': [summary_model_message('user', marker)]
		})
	}
	mut cursor := previous
	mut source_revisions := map[string]int{}
	for cursor < total {
		n := int_min(total - cursor, summary_page_size)
		mut page := []json2.Any{cap: n}
		collect_entries(root, product, summary, cursor + 1, cursor + n, 0, mut page)!
		if page.len != n { return error('Incomplete Vroom summary page') }
		for item in page {
			cursor++
			row := item.as_map()
			source := str_field(row, 'sourceId')
			revision := number(field(row, 'revision'))!
			// collect_entries checks index order within each page. Extend
			// that invariant over page boundaries, including inherited rows.
			if number(field(row, 'id'))! != cursor || revision <= source_revisions[source] {
				return error('Inconsistent Vroom summary sequence')
			}
			if previous > 0 && cursor == previous + 1 {
				check_retained_index(root, product, source, cursor, revision)!
			}
			source_revisions[source] = revision
			prefix.append(item)!
		}
	}
	return prefix
}

// Plan a contiguous prefix of active message ordinals on one exact revision.
// The caller must check authorization before reading and before release.
// This read neither places a summary nor advances the room revision.
pub fn summary_plan(root string, product string, id string, revision int, keep_recent int) !json2.Any {
	validate_scope(product)!
	validate_id(id)!
	if revision < 1 || keep_recent < 1 || keep_recent > 20000 {
		return error('Expected a committed revision and 1 to 20000 recent tokens')
	}
	snapshot := chord.select_docs(root, product, id, ['summary', 'context-summary'])!
	summary := checked_summary(snapshot, product)!
	if snapshot.revision != revision { return error('Revision conflict') }
	if field(summary, 'archived') != json2.Any(false) || number(field(summary, 'activeTasks'))! != 0
		|| number(field(summary, 'resetRevision'))! > revision {
		return error('Expected an open, idle Vroom')
	}
	if 'activeTaskIds' in summary {
		ids := field(summary, 'activeTaskIds')
		if ids !is []json2.Any || ids.len != 0 { return error('Inconsistent Vroom task queue') }
	}
	selection := summary_selection(root, product, snapshot, summary, keep_recent, false)!
	result := summary_envelope(product, id, revision, keep_recent, selection)!
	// A long scan can overlap appends, resets, task starts or archiving.
	if chord.select_docs(root, product, id, ['summary'])!.revision != revision {
		return error('Revision conflict')
	}
	return result
}

struct SummarySelection {
	total     int
	previous  int
	text      string
	entries   []json2.Any
	estimated i64
	retained  i64
}

// Use the identical cut for the pre-send check and for human review. Only
// the latter needs to be idle and on the current revision. A queued turn
// can replay an earlier, immutable cut.
fn summary_selection(root string, product string, snapshot chord.Snapshot, summary map[string]json2.Any,
	keep_recent int, wrap_marker bool) !SummarySelection {
	saved := saved_summary(snapshot, summary)!
	total := number(field(summary, 'messageCount'))!
	previous := if saved.len == 0 { 0 } else { number(field(saved, 'through'))! }
	text := str_field(saved, 'message')
	if previous > total { return error('Invalid Vroom summary position') }
	prefix := summary_prefix(root, product, summary, total, previous, text, wrap_marker)!
	view := context_range(prefix.records, true)!.plan
	estimated := summary_token_sum(compaction_estimate_context(view, [])!, prefix.suffix_tokens)!
	// Every projected entry is eligible for retention and has positive
	// token weight. If the suffix already covers the requested budget, the
	// extra row still enforces a reviewable prefix and a nonempty tail.
	needed := if prefix.suffix_tokens >= keep_recent {
		i64(1)
	} else {
		i64(keep_recent) - prefix.suffix_tokens
	}
	mut covered := 0
	mut retained := estimated
	if cut := compaction_select_cut(view, needed) {
		covered = cut - if previous > 0 { 1 } else { 0 }
		if covered < 1 || covered >= prefix.items.len || covered > summary_page_size {
			return error('Invalid Vroom summary cut')
		}
		retained = prefix.suffix_tokens
		for row in view.rows[cut..] { retained = summary_token_sum(retained, row.tokens)! }
		if retained < keep_recent { return error('Invalid retained Vroom context') }
	}
	return SummarySelection{
		total:     total
		previous:  previous
		text:      text
		entries:   prefix.items[..covered]
		estimated: estimated
		retained:  retained
	}
}

fn summary_envelope(product string, id string, revision int, keep_recent int, selection SummarySelection) !json2.Any {
	mut plan := {
		'product':          json2.Any(product)
		'id':               json2.Any(id)
		'revision':         json2.Any(revision)
		'keepRecentTokens': json2.Any(keep_recent)
		'total':            json2.Any(selection.total)
		'through':          json2.Any(selection.previous + selection.entries.len)
		'previousThrough':  json2.Any(selection.previous)
		'previousSummary':  json2.Any(selection.text)
		'entries':          json2.Any(selection.entries)
		'estimatedTokens':  json2.Any(selection.estimated)
		'retainedTokens':   json2.Any(selection.retained)
	}
	plan['hash'] = digest(plan)
	if encode(plan).len > summary_byte_limit {
		return error('Vroom summary plan exceeds byte limit')
	}
	return plan
}
