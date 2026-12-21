module hashish

import hashish.internal.dpapi

fn oauth_dpapi(value string, decrypt bool) !string {
	return dpapi.transform(value, decrypt) or { return error(oauth_cache_error) }
}
