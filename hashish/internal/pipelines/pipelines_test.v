module pipelines

import hashish.internal.contracts
import hashish.internal.model { digest, field, parse_json, render, str_field, valid_digest }
import hashish.internal.storage { private_sqlite_writer }
import json2
import os
import rand

// All persisted state and exports belong to a fresh private test root.
// The two checked-in portfolios are read only and require no remote systems.
fn pipeline_test_root() !string {
	dir := os.join_path(os.temp_dir(), 'hashish-pipelines-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	return dir
}

fn fixture(name string) string {
	return os.join_path(@VMODROOT, 'products', 'fixtures', name + '.json')
}

fn runs(root string) ![]json2.Any {
	return field(execute(root, ['history'])!.as_map(), 'runs').as_array()
}

fn rejects(root string, args []string) {
	if _ := execute(root, args) {
		assert false, 'Unexpected successful pipeline action'
	}
}

fn test_pipeline_preview_and_invalid_requests_never_initialize_storage() ! {
	root := pipeline_test_root()!
	defer { os.rmdir_all(root) or {} }
	for args in [['latest'], ['history'], ['show', digest(json2.Any('missing'))],
		['export', os.join_path(root, 'missing.html')], ['unknown'], ['show'], ['run'],
		['latest', 'extra'], ['inventory', root], ['delivery', fixture('ready')]] {
		rejects(root, args)
	}
	assert os.ls(root)!.len == 0
	input := execute(root, ['inventory', fixture('portfolio')])!
	assert str_field(input.as_map(), 'schema') == 'hashish.system-inventory/v1'
	path := os.join_path(root, 'handoff.json')
	os.write_file(path, render(input, .canonical))!
	plan := execute(root, ['delivery', path])!.as_map()
	assert str_field(plan, 'schema') == 'hashish.delivery-pipeline/v1'
	assert str_field(plan, 'inventoryDigest') == str_field(input.as_map(), 'digest')
	assert !field(plan, 'ready').bool()
	assert contracts.pipeline_status('delivery', false) == 2
	assert contracts.pipeline_status('inventory', false) == 0
	rejects(root, ['run', path])
	os.write_file(path, '{"version":1,')!
	rejects(root, ['run', path])
	assert !os.exists(os.join_path(root, database))
}

fn test_latest_history_show_and_consecutive_retry_idempotency() ! {
	root := pipeline_test_root()!
	defer { os.rmdir_all(root) or {} }
	blocked := execute(root, ['run', fixture('portfolio')])!
	blocked_id := str_field(blocked.as_map(), 'digest')
	assert valid_digest(blocked_id)
	assert !field(blocked.as_map(), 'ready').bool()
	assert execute(root, ['latest'])! == blocked
	assert execute(root, ['run', fixture('portfolio')])! == blocked
	assert runs(root)!.len == 1
	ready := execute(root, ['run', fixture('ready')])!
	ready_id := str_field(ready.as_map(), 'digest')
	assert valid_digest(ready_id) && ready_id != blocked_id
	assert field(ready.as_map(), 'ready').bool()
	assert execute(root, ['run', fixture('ready')])! == ready
	assert execute(root, ['latest'])! == ready
	assert execute(root, ['show', blocked_id])! == blocked
	assert execute(root, ['show', ready_id])! == ready
	for invalid in ['', 'not-a-digest', blocked_id.to_upper(), digest(json2.Any('other'))] {
		rejects(root, ['show', invalid])
	}
	// A real state transition back to an earlier digest is still a new event.
	assert execute(root, ['run', fixture('portfolio')])! == blocked
	entries := runs(root)!
	assert entries.len == 3
	assert entries.map(str_field(it.as_map(), 'digest')) == [blocked_id, ready_id, blocked_id]
	assert entries.map(field(it.as_map(), 'sequence').int()) == [3, 2, 1]
	assert entries.all(str_field(it.as_map(), 'at').ends_with('Z'))
	assert !field(execute(root, ['history'])!.as_map(), 'truncated').bool()
	assert execute(root, ['show', ready_id])! == ready
	assert execute(root, ['latest'])! == blocked
}

fn test_history_bounds_and_retry_after_concurrent_writers() ! {
	root := pipeline_test_root()!
	defer { os.rmdir_all(root) or {} }
	blocked := execute(root, ['run', fixture('portfolio')])!
	ready := build(input_file(fixture('ready'))!)!
	a := spawn persist(root, ready)
	b := spawn persist(root, ready)
	a.wait()!
	b.wait()!
	assert runs(root)!.len == 2
	assert execute(root, ['latest'])! == parse_json(render(ready, .canonical))!
	// Seed valid alternating historical snapshots without paying for all
	// 99 extra delivery evaluations. Row 101 is an odd, blocked state.
	mut db := private_sqlite_writer(root, database)!
	defer { db.close() }
	db.exec('WITH RECURSIVE numbered(i) AS (
		SELECT 3 UNION ALL SELECT i+1 FROM numbered WHERE i<101
	) INSERT INTO runs(at,digest,body)
	SELECT at,digest,body FROM numbered JOIN runs ON seq=2-(i%2) ORDER BY i')!
	db.close()
	history_doc := execute(root, ['history'])!.as_map()
	entries := field(history_doc, 'runs').as_array()
	assert field(history_doc, 'truncated').bool()
	assert entries.len == 100
	assert field(entries.first().as_map(), 'sequence').int() == 101
	assert field(entries.last().as_map(), 'sequence').int() == 2
	assert execute(root, ['latest'])! == blocked
}

fn test_snapshot_integrity_and_failed_export_are_fail_closed() ! {
	root := pipeline_test_root()!
	defer { os.rmdir_all(root) or {} }
	original := execute(root, ['run', fixture('portfolio')])!
	newer := execute(root, ['run', fixture('ready')])!
	id := str_field(newer.as_map(), 'digest')
	for bad in ['ready', 'link', 'inventory', 'delivery'] {
		mut body := newer.as_map().clone()
		body.delete('digest')
		if bad == 'ready' {
			body['ready'] = false
		} else if bad == 'link' {
			mut plan := field(body, 'delivery').as_map().clone()
			plan['inventoryDigest'] = digest(json2.Any('another inventory'))
			plan.delete('digest')
			plan['digest'] = digest(plan)
			body['delivery'] = plan
		} else {
			mut document := field(body, bad).as_map().clone()
			document['services'] = []json2.Any{}
			body[bad] = document
		}
		// Even a matching outer digest must not excuse inconsistent links.
		rehashed := digest(body)
		body['digest'] = rehashed
		if _ := checked(render(body, .canonical), rehashed) {
			assert false
		}
	}
	mut db := private_sqlite_writer(root, database)!
	defer { db.close() }
	db.exec("UPDATE runs SET body='{}' WHERE seq=2")!
	db.close()
	export_file := os.join_path(root, 'bad.html')
	rejects(root, ['latest'])
	rejects(root, ['show', id])
	rejects(root, ['export', export_file])
	rejects(root, ['run', fixture('ready')])
	assert !os.exists(export_file)
	assert execute(root, ['show', str_field(original.as_map(), 'digest')])! == original
	mut damaged := private_sqlite_writer(root, database)!
	defer { damaged.close() }
	damaged.exec("UPDATE runs SET digest='invalid' WHERE seq=2")!
	damaged.close()
	rejects(root, ['history'])
}

fn test_export_embeds_only_the_latest_verified_data_and_never_overwrites() ! {
	root := pipeline_test_root()!
	defer { os.rmdir_all(root) or {} }
	execute(root, ['run', fixture('portfolio')])!
	expected := execute(root, ['run', fixture('ready')])!
	path := os.join_path(root, 'board.html')
	receipt := execute(root, ['export', path])!.as_map()
	assert str_field(receipt, 'file') == path
	assert str_field(receipt, 'digest') == str_field(expected.as_map(), 'digest')
	file := os.read_file(path)!
	assert file == html(expected)
	pieces := board.split('%%HASHISH_DATA%%')
	assert pieces.len == 2 && !file.contains('%%HASHISH_DATA%%')
	assert parse_json(file[pieces[0].len..file.len - pieces[1].len])! == expected
	os.write_file(path, 'existing operator file')!
	rejects(root, ['export', path])
	assert os.read_file(path)! == 'existing operator file'
	// JSON text stays inert even when a contract description contains markup.
	marker := json2.Any({
		'example': json2.Any('</script><em>alpha & beta</em>')
	})
	document := html(marker)
	data := document[pieces[0].len..document.len - pieces[1].len]
	assert !data.contains('<') && !data.contains('>') && !data.contains('&')
	assert parse_json(data)! == marker
}
