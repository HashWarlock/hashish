module contracts

// Links convey no authority. A cross-product transfer requires the source
// principal's exact grant even for a master or a catalog reader.
pub fn reference_allowed(same_product bool, explicit_policy bool, exact_grant bool,
	same_user bool, source_allowed bool, destination_allowed bool, is_record bool, get bool) bool
	ensures
		result == (same_user && source_allowed && destination_allowed && (!is_record || get)
			&& (exact_grant || (same_product && !explicit_policy)))
		!result || same_product || exact_grant
		!result || !explicit_policy || exact_grant
{
	if !same_user || !source_allowed || !destination_allowed { return false }
	if is_record && !get { return false }
	if exact_grant { return true }
	return same_product && !explicit_policy
}

pub fn handoff_request(revision int, count int, size int, template string) bool
	ensures
		result == (revision >= 1 && revision <= 2147483647 && count >= 1 && count <= 12
			&& size >= 1 && size <= 512
			&& (template == 'brief' || template == 'decision' || template == 'review'))
{
	if revision < 1 || revision > 2147483647 || count <= 0 || count > 12 || size <= 0 || size > 512 {
		return false
	}
	return template == 'brief' || template == 'decision' || template == 'review'
}

pub fn handoff_ready(expected int, resolved int, size int, current bool, clean bool) bool
	ensures
		result == (expected >= 1 && expected <= 12 && expected == resolved && size > 0
			&& size <= 65536 && current && clean)
{
	if expected < 1 || expected > 12 || expected != resolved { return false }
	return size > 0 && size <= 65536 && current && clean
}
