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

fn test_mcp_file_activation_and_abandoned_credential_cleanup() ! {
	scope := rand.uuid_v4().replace('-', '') + rand.uuid_v4().replace('-', '')
	for bad in [McpTokens{}, McpTokens{'ok', 'a\nb', 0}, McpTokens{'ok', 'fine', -1},
		McpTokens{'ok', 's'.repeat(8193), 1}, McpTokens{'no spaces', '', 0}] {
		assert !bad.valid()
	}
	if os.getenv('HASHISH_TEST_KEYSTORE') != '1' { return }
	root := os.join_path(os.temp_dir(), 'mcp-keyring-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	g := mcp_grant(os.real_path(root), scope)!
	one, two := g.key + '-1', g.key + '-2'
	defer {
		for key in [g.key, one, two] { platform_delete(key) or {} }
	}
	yes := fn () bool { return true }
	// A crash between the first put and the first selector write.
	platform_put(one, 'unselected')!
	assert g.read(true)!.revision == '' && platform_get(one)! == ''
	a := McpTokens{'first', 'renew', 500}
	v1 := g.change('', a, false, yes)!
	platform_put(two, 'unselected')!
	assert g.read(true)!.tokens == a && platform_get(two)! == ''
	mut calls := chan int{cap: 2}
	if _ := g.change(v1, McpTokens{'denied', '', 0}, false, fn [calls] () bool {
		calls <- 1
		return calls.len == 1
	}) { assert false }
	assert calls.len == 2 && g.read(true)!.revision == v1
	assert platform_get(two)! == ''
	platform_put(two, 'unselected')!
	b := McpTokens{'second', '', 0}
	v2 := g.change(v1, b, false, yes)!
	assert v2 != v1 && g.read(false)!.tokens == b
	assert platform_get(one)! == ''
	// A crash after selection but before the retired credential left.
	platform_put(one, 'retired')!
	assert g.read(true)!.tokens == b && platform_get(one)! == ''
	if _ := g.change(v1, McpTokens{}, true, yes) { assert false }
	out := g.change(v2, McpTokens{}, true, yes)!
	assert g.read(true)! == McpRecord{out, McpTokens{}}
	assert platform_get(one)! == '' && platform_get(two)! == ''
	if _ := g.change('', a, false, yes) { assert false }
	platform_put(g.key, 'invalid')!
	platform_put(one, 'untouched')!
	if _ := g.read(true) { assert false }
	assert platform_get(one)! == 'untouched'
	println('PASS first put crash, replacement, revoked write, orphan cleanup, sign-out, stale exchange and corrupt selector')
}
