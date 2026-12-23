module keystore

import os
import rand

fn test_system_credential_roundtrip_in_disposable_account() ! {
	if os.getenv('HASHISH_TEST_KEYSTORE') != '1' { return }
	account := 'test-' + rand.uuid_v4()
	defer { platform_delete(account) or {} }
	assert platform_get(account)! == ''
	platform_put(account, 'first')!
	assert platform_get(account)! == 'first'
	data := 'value-✓'.repeat(1024)
	platform_put(account, data)!
	assert platform_get(account)! == data
	platform_delete(account)!
	assert platform_get(account)! == ''
	platform_delete(account)!
}
