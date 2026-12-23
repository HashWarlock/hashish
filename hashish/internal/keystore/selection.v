module keystore

import os
import hashish.internal.contracts

// Only the operator's launcher selects a credential source. A product, worker
// or tool request cannot select a vault account or enable credential loading.
pub fn selected(service string) !bool {
	if !contracts.credential_command(service, 'store') { return error('Invalid integration') }
	key := 'HASHISH_' + service.to_upper() + '_CREDENTIAL'
	return match os.getenv(key) {
		'' { false }
		'system' { true }
		else { return error('Expected system for ' + key) }
	}
}
