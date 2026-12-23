module durable

import hashish.internal.model { field, str_field }

// A changed task, document and entry must become visible together. No prefix
// of a new record can change the bytes or the contents of the first commit.
fn check_interrupted_append(input map[string]string, expected map[string]string, commits int, torn int,
	unconfirmed int) ! {
	plan := recover_jsonl(input)!
	assert plan.files == expected
	report := plan.report.as_map()
	assert field(report, 'commits').int() == commits
	assert field(report, 'lastSequence').int() == commits
	assert field(report, 'tornBytes').int() == torn
	assert field(report, 'unconfirmedRecords').int() == unconfirmed
	assert field(report, 'needsRecovery').bool() == (torn != 0 || unconfirmed != 0)
	rows := plan.state.snapshot().as_map()
	assert field(rows, 'conversations').as_array().len == 1
	tasks := field(rows, 'tasks').as_array()
	docs := field(rows, 'documents').as_array()
	entries := field(rows, 'entries').as_array()
	assert tasks.len == 1 && docs.len == 1 && entries.len == commits - 1
	state := field(tasks[0].as_map(), 'state').as_map()
	value := field(docs[0].as_map(), 'value').as_map()
	if commits == 1 {
		assert str_field(state, 'status') == 'pending'
		assert str_field(state, 'checkpoint') == 'queued'
		assert str_field(value, 'stage') == 'draft'
	} else {
		assert str_field(state, 'status') == 'running'
		assert str_field(state, 'checkpoint') == 'scan 🧭'
		assert str_field(value, 'stage') == 'review 🧭'
		assert str_field(entries[0].as_map(), 'data') == 'Plan 🧭'
	}
}

fn test_jsonl_interrupt_at_every_byte_of_both_sidecars_and_main_marker() ! {
	main := 'main.jsonl'
	task := 'task-2.jsonl'
	doc := 'doc-3.jsonl'
	first := {
		main: '{"format":1,"type":"commit","seq":1,"writes":[{"type":"conversation","value":{"id":1}},{"type":"task.sidecar","id":2,"ordinal":0},{"type":"document.create","record":{"id":3,"kind":"plan","scope":{"kind":"session"}},"ordinal":1}]}\n'
		task: '{"format":1,"type":"record","seq":1,"ordinal":0,"payload":{"type":"task","value":{"id":2,"conversationId":1,"state":{"status":"pending","checkpoint":"queued"}}}}\n'
		doc:  '{"format":1,"type":"record","seq":1,"ordinal":1,"payload":{"type":"document","id":3,"content":{"kind":"base","version":1,"value":{"stage":"draft"}}}}\n'
	}
	appendix := {
		main: '{"format":1,"type":"commit","seq":2,"writes":[{"type":"entry","value":{"id":4,"conversationId":1,"kind":"note","data":"Plan 🧭"}},{"type":"task.sidecar","id":2,"ordinal":0},{"type":"document.change","id":3,"ordinal":1}]}\n'
		task: '{"format":1,"type":"record","seq":2,"ordinal":0,"payload":{"type":"task","value":{"id":2,"conversationId":1,"state":{"status":"running","checkpoint":"scan 🧭"}}}}\n'
		doc:  '{"format":1,"type":"record","seq":2,"ordinal":1,"payload":{"type":"document","id":3,"content":{"kind":"delta","version":1,"ops":[["s",["stage"],"review 🧭"]]}}}\n'
	}
	mut complete := first.clone()
	for name, bytes in appendix { complete[name] += bytes }
	check_interrupted_append(first, first, 1, 0, 0)!
	check_interrupted_append(complete, complete, 2, 0, 0)!

	// Sidecars arrive before the marker. Test each as the last file to
	// finish, with the other sidecar already complete but unconfirmed.
	for name in [task, doc] {
		mut files := complete.clone()
		files.delete(name)
		if _ := recover_jsonl(files) {
			assert false, 'Missing committed sidecar ${name}'
		}
		bytes := appendix[name]
		for cut in 0 .. bytes.len {
			files[name] = first[name] + bytes[..cut]
			files[main] = first[main]
			check_interrupted_append(files, first, 1, cut, 1)!
			// If a marker survives without its sidecar, never roll back
			// silently to the earlier checkpoint.
			files[main] = complete[main]
			if _ := recover_jsonl(files) {
				assert false, 'Accepted committed ${name} cut at byte ${cut}'
			}
		}
	}

	// Even a parseable final JSON object needs its LF to publish the commit.
	mut files := complete.clone()
	for cut in 0 .. appendix[main].len {
		files[main] = first[main] + appendix[main][..cut]
		check_interrupted_append(files, first, 1, cut, 2)!
	}
}
