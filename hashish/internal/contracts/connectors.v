module contracts

pub const driver_mongodb = 1
pub const driver_neo4j = 2

// Only a bounded, product-scoped request may select a driver and its credentials.
// No unknown backend or operation can fall through to a default driver.
pub fn connector_driver(backend string, operation string, product string, size int) int
	ensures
		result >= 0 && result <= 2
		(result != 0) == ((backend == 'mongodb' || backend == 'neo4j')
			&& (operation == 'pull' || operation == 'publish')
			&& product != '' && size >= 1 && size <= 4194304)
		result != 1 || backend == 'mongodb'
		result != 2 || backend == 'neo4j'
{
	if product == '' || size < 1 || size > 4 * 1024 * 1024 {
		return 0
	}
	if operation != 'pull' && operation != 'publish' {
		return 0
	}
	if backend == 'mongodb' {
		return driver_mongodb
	}
	if backend == 'neo4j' {
		return driver_neo4j
	}
	return 0
}

// The caller compares approval to a fresh digest of the policy, backend,
// catalog and pulled evidence. A local comparison must never authorize a remote write.
pub fn publication_allowed(first string, backend string, approval string, matches bool) bool
	ensures
		result == (first == 'catalog.review' && (backend == 'mongodb' || backend == 'neo4j')
			&& approval.len == 71 && matches)
{
	if first != 'catalog.review' || approval.len != 71 || !matches {
		return false
	}
	return backend == 'mongodb' || backend == 'neo4j'
}

// Limit the ASCII base64 frame both while streaming and after the final drain.
pub fn connector_in_budget(elapsed_ns i64, wire_bytes int) bool
	ensures
		result == (elapsed_ns >= 0 && elapsed_ns <= 20000000000
			&& wire_bytes >= 0 && wire_bytes <= 1398104)
{
	return elapsed_ns >= 0 && elapsed_ns <= 20000000000
		&& wire_bytes >= 0 && wire_bytes <= 1398104
}

// The final quartet may cover two bytes beyond 1 MiB. Check the actual length.
pub fn connector_payload_allowed(status int, decoded_bytes int) bool
	ensures
		result == (status == 0 && decoded_bytes > 0 && decoded_bytes <= 1048576)
{
	return status == 0 && decoded_bytes > 0 && decoded_bytes <= 1024 * 1024
}

// Empty, missing and non-string JSON identifiers are normalized to ''.
pub fn connector_product(expected string, same bool) bool
	ensures
		result == (expected != '' && same)
{
	return expected != '' && same
}

// Compare the encoded JSON count to the decimal integer sent. No coercion of
// a quoted, missing or fractional count to a successful acknowledgement.
pub fn publication_acknowledged(product string, same_product bool, same_count bool) bool
	ensures
		result == (product != '' && same_product && same_count)
{
	return connector_product(product, same_product) && same_count
}

pub const max_source_records = 100

pub fn source_batch_allowed(count int, size int) bool
	ensures
		result == (count >= 0 && count <= 100 && size >= 2 && size <= 1048576)
{
	return count >= 0 && count <= max_source_records && size >= 2 && size <= 1024 * 1024
}

pub fn source_fields_allowed(object bool, count int) bool
	ensures
		result == (object && count >= 1 && count <= 64)
{
	return object && count > 0 && count <= 64
}

pub fn source_value_allowed(path_bytes int, text bool, value_bytes int, nul bool) bool
	ensures
		result == (path_bytes >= 1 && path_bytes <= 256 && text
			&& value_bytes >= 0 && value_bytes <= 8192 && !nul)
{
	if !text || nul || path_bytes < 1 || path_bytes > 256 {
		return false
	}
	return value_bytes >= 0 && value_bytes <= 8192
}

pub const missing_catalog = 1
pub const missing_source = 2
pub const source_mismatch = 3

// Missing catalog data takes priority even when both sides are blank. Only
// equal, nonblank values suppress an update.
pub fn source_issue(catalog_blank bool, source_blank bool, equal bool) int
	ensures
		(result == 1) == catalog_blank
		(result == 2) == (!catalog_blank && source_blank)
		(result == 3) == (!catalog_blank && !source_blank && !equal)
		(result == 0) == (!catalog_blank && !source_blank && equal)
{
	if catalog_blank {
		return missing_catalog
	}
	if source_blank {
		return missing_source
	}
	if !equal {
		return source_mismatch
	}
	return 0
}

pub const owner_person = 1
pub const owner_approver = 2
pub const owner_technical = 3
pub const owner_product = 4

// Choose the preferred role solely from the validated catalog path. The
// connector has no source-supplied identity or observed value to route to.
pub fn source_owner(section string) int
	ensures
		result >= 1 && result <= 4
		(result == 1) == (section == 'people')
		(result == 2) == (section == 'approver')
		(result == 3) == (section == 'components' || section == 'apis' || section == 'mcps'
			|| section == 'integrations' || section == 'hosting' || section == 'technology'
			|| section == 'dataObjects')
{
	if section == 'people' {
		return owner_person
	}
	if section == 'approver' {
		return owner_approver
	}
	if section == 'components' || section == 'apis' || section == 'mcps'
		|| section == 'integrations' || section == 'hosting' || section == 'technology'
		|| section == 'dataObjects' {
		return owner_technical
	}
	return owner_product
}
