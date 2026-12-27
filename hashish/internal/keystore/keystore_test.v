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

fn test_provider_jobs_are_scoped_and_never_address_session_or_integration_accounts() ! {
	for bad in ['', session_account, 'github-v1', 'a'.repeat(63), 'x'.repeat(64), '0'.repeat(65)] {
		if _ := job_account(bad) { assert false }
	}
	scope := rand.uuid_v4().replace('-', '') + rand.uuid_v4().replace('-', '')
	assert job_account(scope)! == 'deferred-v1-' + scope
	for bad in ['', 'line\nextra', 'x\x00y', 'X'.repeat(3501)] {
		store_job(scope, bad) or { continue }
		assert false
	}
	if os.getenv('HASHISH_TEST_KEYSTORE') != '1' { return }
	name := job_account(scope)!
	defer { erase_job(scope) or {} }
	assert platform_get(name)! == ''
	for size in [1, 2494, 3500] {
		value := 'x'.repeat(size)
		store_job(scope, value)!
		assert load_job(scope)! == value
	}
	platform_put(name, 'f'.repeat(64) + '\nprivate')!
	if _ := load_job(scope) { assert false }
	erase_job(scope)!
	if _ := load_job(scope) { assert false }
}
