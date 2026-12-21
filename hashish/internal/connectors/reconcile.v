module connectors

import hashish.internal.catalog { GraphBuilder }
import hashish.internal.contracts
import hashish.internal.model { Graph, digest, encode, field, sorted_keys, str_field, strings_any }
import hashish.internal.schema { CatalogSchema, catalog_blank, catalog_schema }
import json2

// Publish the shape to MCP clients. Driver results bypass the request schema,
// so reconcile also validates every record at the point of use.
pub fn source_schema() json2.Any {
	text := json2.Any({
		'type':    json2.Any('string')
		'pattern': r'\S'
	})
	return {
		'type':                 json2.Any('object')
		'required':             json2.Any(strings_any(['productId', 'system', 'recordId', 'outcome',
			'fields']))
		'additionalProperties': false
		'properties':           json2.Any({
			'productId': text
			'system':    text
			'recordId':  text
			'outcome':   text
			'fields':    json2.Any({
				'type':                 json2.Any('object')
				'description':          'Observed strings by product.json path, e.g. people.productOwner.id or dataObjects.0.retention'
				'minProperties':        1
				'maxProperties':        64
				'additionalProperties': json2.Any({
					'type': json2.Any('string')
				})
			})
		})
	}
}

// Only declared string leaves can be compared. Use concrete indexes in evidence
// but the same wildcard schema paths and generated-field restrictions as rules.
fn catalog_text(product_schema CatalogSchema, product map[string]json2.Any, path string) !string {
	mut spec := product_schema.root
	mut value := json2.Any(product)
	mut keys := []string{}
	for key in path.split('.') {
		rule := product_schema.resolve(spec)!
		if 'items' in rule {
			if key == '' || key.len > 9 || !key.bytes().all(it.is_digit()) || key.int().str() != key {
				return error('Expected a zero-based index in ${path}')
			}
			keys << '*'
			spec = field(rule, 'items')
			value = value.as_array()[key.int()] or { return error('Missing array item in ${path}') }
		} else {
			keys << key
			spec = field(rule, 'properties').as_map()[key] or { return error('Unknown field: ${path}') }
			value = field(value.as_map(), key)
		}
	}
	product_schema.check_path(keys.join('.'))!
	leaf := product_schema.resolve(spec)!
	if 'string' !in field(leaf, 'type').as_array().map(it.str()) && 'enum' !in leaf {
		return error('Expected a string field: ${path}')
	}
	if value is json2.Null { return '' }
	if value !is string { return error('Invalid catalog field: ${path}') }
	return value.str()
}

// Route by the reviewed catalog only. Source values never select recipients.
fn update_owner(product map[string]json2.Any, path string) (string, string) {
	people := field(product, 'people').as_map()
	owner := match contracts.source_owner(path.all_before('.')) {
		contracts.owner_person { path.split('.')[1] or { '' } }
		contracts.owner_approver { 'approver' }
		contracts.owner_technical { 'technicalOwner' }
		contracts.owner_product { 'productOwner' }
		else { return 'unassigned', '' }
	}
	for role in [owner, 'productOwner', 'approver'] {
		person := if role == 'approver' { field(product, role) } else { field(people, role) }
		id := str_field(person.as_map(), 'id')
		if !catalog_blank(id) { return id, 'person:' + role }
	}
	return 'unassigned', ''
}

fn source_text(record map[string]json2.Any, key string, limit int) !string {
	value := str_field(record, key)
	if value.len > limit || catalog_blank(value) || value.trim_space() != value
		|| value.contains_any('\r\n\x00') {
		return error('Invalid source ${key}')
	}
	return value
}

// Return a graph delta and one current finding per (product, system, record,
// field). Keeping observed values out of IDs makes repeat publications upserts.
pub fn reconcile(product map[string]json2.Any, records []json2.Any) !(Graph, []json2.Any) {
	if records.len > contracts.max_source_records
		|| !contracts.source_batch_allowed(records.len, encode(records).len) {
		return error('Expected at most 100 source records within 1 MiB')
	}
	product_id := str_field(field(product, 'meta').as_map(), 'id')
	if catalog_blank(product_id) { return error('Missing catalog product ID') }
	product_schema := catalog_schema($embed_file('@VMODROOT/schemas/product.schema.json').to_string())!
	mut graph := GraphBuilder{ main_id: 'product:' + product_id }
	mut update_budget := 3 * 1024 * 1024 - 2
	for record in records {
		if record !is map[string]json2.Any || record.as_map().len != 5 {
			return error('Invalid source record')
		}
		row := record.as_map()
		if !contracts.connector_product(product_id, str_field(row, 'productId') == product_id) {
			return error('Source product ID mismatch')
		}
		system := source_text(row, 'system', 128)!
		record_id := source_text(row, 'recordId', 256)!
		outcome := source_text(row, 'outcome', 512)!
		values := field(row, 'fields')
		count := if values is map[string]json2.Any { values.len } else { 0 }
		if !contracts.source_fields_allowed(values is map[string]json2.Any, count) {
			return error('Expected 1 to 64 source fields')
		}
		fields := values.as_map()
		mut sorted := map[string]json2.Any{}
		for key in sorted_keys(fields.keys()) {
			item := field(fields, key)
			text := if item is string { item } else { '' }
			if !contracts.source_value_allowed(key.len, item is string, text.len, text.contains('\x00')) {
				return error('Invalid source field or value')
			}
			sorted[key] = item
		}
		evidence := system + ' / ' + record_id
		key := digest(strings_any([product_id, system, record_id]))
		source := graph.own('collects', 'source', key, evidence, {
			'productId': json2.Any(product_id)
			'system':    system
			'recordId':  record_id
			'outcome':   outcome
			'fields':    sorted
		}, evidence)!
		outcome_key := digest(strings_any([product_id, outcome]))
		target := 'outcome:' + outcome_key
		if target !in graph.nodes {
			graph.own('pursues', 'outcome', outcome_key, outcome, {
				'outcome': json2.Any(outcome)
			}, 'catalog.records')!
		}
		graph.link(source, 'informs', target)
		for path, entry in sorted {
			expected := catalog_text(product_schema, product, path)!
			observed := entry.str()
			issue := match contracts.source_issue(catalog_blank(expected), catalog_blank(observed),
				expected == observed) {
				contracts.missing_catalog { 'missing_catalog' }
				contracts.missing_source { 'missing_source' }
				contracts.source_mismatch { 'mismatch' }
				else { continue }
			}
			stakeholder, person := update_owner(product, path)
			id := digest(strings_any([source, path]))
			update := {
				'id':          json2.Any(id)
				'productId':   product_id
				'system':      system
				'recordId':    record_id
				'outcome':     outcome
				'stakeholder': stakeholder
				'field':       path
				'issue':       issue
				'expected':    expected
				'observed':    observed
			}
			update_budget = contracts.context_reserve(update_budget, encode(update).len, true)
			if update_budget < 0 { return error('Stakeholder updates exceed 3 MiB') }
			node := graph.add('update', id, '${issue} ${path}', update, evidence)!
			graph.link(node, 'corrects', source)
			graph.link(node, 'affects', target)
			if person != '' { graph.link(node, 'assignedTo', person) }
		}
	}
	delta := graph.snapshot(map[string]json2.Any{}, '')
	return delta, delta.nodes.filter(it.kind == 'update').map(it.data)
}
