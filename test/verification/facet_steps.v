module contracts

fn facet_changed_bytes(size int) bool
	ensures
		!result
{
	return facet_pin(true, true, false) && facet_source(true, false, false, true, size)
}

fn facet_wrong_origin(get bool, published bool) bool
	ensures
		!result
{
	return facet_route(false, get, published)
}

fn facet_reused_approval(size int) bool
	ensures
		!result
{
	return facet_set(2, 2) && facet_source(true, false, true, true, size)
		&& facet_source(true, true, true, true, size)
}

fn facet_publish_one(size int, exact bool) bool
	ensures
		result == (exact && size > 0 && size <= 1048576)
{
	ready := facet_set(1, 1) && facet_pin(true, true, false)
		&& facet_source(true, false, true, true, size)
	return facet_route(true, true, ready && exact)
}

fn facet_revoke_access(changed bool, retained bool) bool
	ensures
		result == (!changed && retained)
{
	granted := facet_components(true, true, true, true)
	return granted && facet_components(true, !changed, retained, true)
}
