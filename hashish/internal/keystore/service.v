module keystore

import hashish.internal.contracts

fn service_token(value string) bool {
	return contracts.service_id(value.len, value.bytes().all(it.is_digit() || (it >= `a` && it <= `f`)))
}

fn service_account(scope string) !string {
	if !service_token(scope) { return error(unavailable) }
	return 'vroom-v1-' + scope
}

// A single slot per canonical product root. A crash may leave this
// entry behind. A different generation can never redeem it.
pub fn store_service(scope string, instance string, key string) ! {
	if !service_token(instance) || !service_token(key) { return error(unavailable) }
	account := service_account(scope)!
	platform_put(account, instance + '.' + key) or { return error(unavailable) }
	if load_service(scope, instance)! != key { return error(unavailable) }
}

pub fn load_service(scope string, instance string) !string {
	if !service_token(instance) { return error(unavailable) }
	account := service_account(scope)!
	value := platform_get(account) or { return error(unavailable) }
	if value.len != 129 || !value.starts_with(instance + '.') || !service_token(value[65..]) {
		return error(unavailable)
	}
	return value[65..]
}

pub fn erase_service(scope string) ! {
	account := service_account(scope)!
	platform_delete(account) or { return error(unavailable) }
}
