module connectors

import hashish.internal.contracts
import hashish.internal.model { parse_json, sha }
import json2
import time

fn test_connectors_reject_invalid_scope_before_launch() ! {
	if _ := connector_pull('sql', 'orders') {
		assert false
	}
	catalog := parse_json('{"meta":{"id":"orders"}}')!.as_map()
	if _ := connector_publish('mongodb', 'other', catalog, []) {
		assert false
	}
	if _ := connector_publish('neo4j', 'orders', catalog, [parse_json('{"productId":"other","id":"a"}')!]) {
		assert false
	}
}

fn test_connector_routing_and_approval_boundaries() {
	pin := sha('review')
	for backend in ['mongodb', 'neo4j', 'sql', ''] {
		known := backend in ['mongodb', 'neo4j']
		for action in ['pull', 'publish', 'replace', ''] {
			driver := contracts.connector_driver(backend, action, 'orders', 4194304)
			assert (driver != 0) == (known && action in ['pull', 'publish'])
		}
		assert contracts.connector_driver(backend, 'pull', '', 1) == 0
		assert contracts.connector_driver(backend, 'publish', 'orders', 4194305) == 0
		assert contracts.publication_allowed('catalog.review', backend, pin, true) == known
		assert !contracts.publication_allowed('catalog.compare', backend, pin, true)
		assert !contracts.publication_allowed('catalog.review', backend, '', true)
		assert !contracts.publication_allowed('catalog.review', backend, pin, false)
	}
}

fn test_connector_response_and_reconciliation_limits() {
	assert contracts.connector_in_budget(20 * time.second, 1398104)
	assert !contracts.connector_in_budget(20 * time.second + 1, 0)
	assert !contracts.connector_in_budget(1, 1398105)
	assert contracts.connector_payload_allowed(0, 1048576)
	assert !contracts.connector_payload_allowed(0, 1048577)
	assert !contracts.connector_payload_allowed(0, 0)
	assert !contracts.connector_payload_allowed(1, 100)
	assert !contracts.publication_acknowledged('', true, true)
	assert !contracts.publication_acknowledged('orders', false, true)
	assert !contracts.publication_acknowledged('orders', true, false)
	assert contracts.source_batch_allowed(100, 1048576)
	assert !contracts.source_batch_allowed(100, 1048577)
	assert !contracts.source_fields_allowed(false, 1)
	assert contracts.source_fields_allowed(true, 64)
	assert !contracts.source_fields_allowed(true, 65)
	assert contracts.source_value_allowed(256, true, 8192, false)
	assert !contracts.source_value_allowed(257, true, 0, false)
	assert !contracts.source_value_allowed(1, true, 1, true)
	assert contracts.source_issue(true, true, true) == contracts.missing_catalog
}

fn test_connector_frames_require_canonical_base64_and_success() ! {
	assert connector_reply(0, 'e30=')! is map[string]json2.Any
	for invalid in ['', 'e30', 'e31=', 'e30=\n', '!!!!', 'bm90IGpzb24='] {
		if _ := connector_reply(0, invalid) {
			assert false, invalid
		} else {
			assert err.msg() == connector_failure
		}
	}
	if _ := connector_reply(1, 'e30=') {
		assert false
	}
}
