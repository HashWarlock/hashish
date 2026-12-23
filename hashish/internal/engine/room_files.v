module engine

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, str_field }
import hashish.internal.roomcheckout
import json2

// Recheck signed-in identity and the approved product after a long read.
// The host already checked policy and input schema on entry.
fn (h Harness) recheck_room_read(host Host) ! {
	h.recheck_room_permission(host, 'vroom.read')!
}

fn (h Harness) recheck_room_permission(host Host, tool string) ! {
	if host.identify()!.principal()! != host.user { return error('Vroom account changed') }
	current := host.open(h.root, false)!
	access := current.grants(host.user, host.actor)!
	if current.broker.product_id != h.broker.product_id
		|| tool !in current.map_skills(host.actor, access.workflow_only) {
		return error('Vroom read access changed')
	}
}

fn (h Harness) room_files(host Host, args map[string]json2.Any) !json2.Any {
	id := str_field(args, 'id')
	list := 'files' in args
	if !contracts.room_file_read(id != '', list, 'path' in args, 'revision' in args, args.len)
		|| (list && field(args, 'files') != json2.Any(true)) {
		return error('Expected either a lifecycle file path or a directory listing')
	}
	revision := if 'revision' in args { field(args, 'revision').int() } else { 0 }
	product := h.broker.product_id
	result := if list {
		durable.files(h.root, product, id, revision)!
	} else {
		durable.file(h.root, product, id, str_field(args, 'path'), revision)!
	}
	h.recheck_room_read(host)!
	return result
}

// Only the local CLI may materialize a checkout. Neither a remote tool nor
// a file reference can choose an OS path. Verify each file against the
// manifest before publishing the immutable revision directory.
fn (h Harness) checkout(host Host, access UserAccess, args map[string]json2.Any) !json2.Any {
	skills := h.map_skills(host.actor, access.workflow_only)
	name := skills['vroom.read'] or { return error('Vroom access denied') }
	if 'files' !in args { return error('Vroom checkout requires a directory listing') }
	manifest := h.invoke(host, name, args)!.as_map()
	product := h.broker.product_id
	id := str_field(manifest, 'id')
	revision := field(manifest, 'revision').int()
	paths := field(manifest, 'files').as_array().map(str_field(it.as_map(), 'path'))
	contents := durable.checkout_files(h.root, product, id, revision, paths)!
	h.recheck_room_read(host)!
	directory := roomcheckout.materialize(h.root, manifest, contents)!
	return {
		'product': json2.Any(product)
		'id': id
		'revision': revision
		'directory': directory
		'files': contents.len
	}
}
