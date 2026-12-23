module productmap

import hashish.internal.model { Graph, field, str_field, string_list, strings_any }
import json2

// map.view already exposes person and record labels. Keep the rest of the
// profile and record contents behind the product's direct context.get grant.
fn profile(product map[string]json2.Any, readable bool) json2.Any {
	people := field(product, 'people').as_map()
	mut result := map[string]json2.Any{}
	for role in ['technicalOwner', 'supportTeam'] {
		result[role] = str_field(field(people, role).as_map(), 'name')
	}
	result['approver'] = str_field(field(product, 'approver').as_map(), 'name')
	if readable {
		classification := field(product, 'classification').as_map()
		for key in ['portfolio', 'productFamily', 'productTopic', 'tier', 'lifecycle', 'sourcing'] {
			result[key] = str_field(classification, key)
		}
		result['stack'] = str_field(product, 'stack')
		result['status'] = str_field(field(product, 'meta').as_map(), 'status')
	}
	return result
}

// Only direct design documents belong with the product's design spaces.
// An API contract is a document too, but may be unrelated to design.
fn catalog_records(catalog Graph, product_id string, readable bool) []json2.Any {
	mut designs := map[string]string{}
	for edge in catalog.edges {
		if edge.from == 'product:' + product_id && edge.relation in ['sad', 'tad', 'networkDiagram'] {
			designs[edge.to] = edge.relation
		}
	}
	mut nodes := []json2.Any{}
	for node in catalog.nodes {
		mut record := {
			'id':     json2.Any(node.id)
			'title':  json2.Any(node.title)
			'kind':   json2.Any(node.kind)
			'source': json2.Any(node.source)
			'hash':   json2.Any(node.hash)
		}
		if node.kind == 'document' && node.id in designs {
			record['designRole'] = designs[node.id]
		}
		if readable {
			// Do not serialize raw data, document bodies, or unrelated metadata.
			match node.kind {
				'component' {
					item := node.data.as_map()
					record['componentKind'] = str_field(item, 'kind')
					record['language'] = str_field(item, 'language')
					record['description'] = str_field(item, 'description')
					record['archived'] = field(item, 'archived').bool()
				}
				'chat', 'designSpace' {
					for key in ['provider', 'description', 'url'] {
						record[key] = str_field(node.data.as_map(), key)
					}
				}
				'trait' {
					record['rules'] = strings_any(string_list(node.data.as_map(), 'rules'))
				}
				else {}
			}
		}
		nodes << json2.Any(record)
	}
	return nodes
}
