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

fn test_mcp_credential_scope_and_header_alphabet() ! {
	for bad in ['', session_account, 'github-v1', 'a'.repeat(63), 'Z'.repeat(64), '0'.repeat(65)] {
		if _ := mcp_account(bad) { assert false }
	}
	scope := rand.uuid_v4().replace('-', '') + rand.uuid_v4().replace('-', '')
	assert mcp_account(scope)! == 'mcp-http-v1-' + scope
	assert mcp_account(scope)! != job_account(scope)!
	for invalid in ['', '=', 'ab=c', 'a b', 'x\r\nExtra: value', 'a\x00b', 'a'.repeat(2049), '✓'] {
		assert !bearer_token(invalid)
	}
	assert bearer_token('ABcd09-._~+/==')
	assert bearer_token('a'.repeat(2048))
	if os.getenv('HASHISH_TEST_KEYSTORE') != '1' { return }
	name := mcp_account(scope)!
	defer { erase_mcp(scope) or {} }
	assert platform_get(name)! == ''
	store_mcp(scope, 'synthetic')!
	value, first := load_mcp(scope)!
	assert value == 'synthetic' && first.len == 32
	store_mcp(scope, 'synthetic')!
	again, next := load_mcp(scope)!
	assert again == value && next != first
	platform_put(name, 'f'.repeat(64) + '\n' + next + '\nsynthetic')!
	load_mcp(scope) or { return }
	assert false
}
