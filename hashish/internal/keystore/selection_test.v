module keystore

import os

fn test_integration_store_requires_explicit_launcher_selection() ! {
	for service in ['mongodb', 'github', 'neo4j'] {
		key := 'HASHISH_' + service.to_upper() + '_CREDENTIAL'
		prior := os.getenv_opt(key)
		defer {
			if value := prior {
				os.setenv(key, value, true)
			} else {
				os.unsetenv(key)
			}
		}
		os.unsetenv(key)
		assert !selected(service)!
		os.setenv(key, 'system', true)
		assert selected(service)!
		os.setenv(key, 'file', true)
		if _ := selected(service) { assert false }
	}
	if _ := selected('session-v1') { assert false }
}
