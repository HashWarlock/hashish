module roomterminal

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativeprocess
import json2

struct RuntimeCheck {
	version  string
	admitted bool
}

struct SandboxChecks {
	revision string
	maximum  int
	rows     []RuntimeCheck
	flags    []string
}

fn test_pinned_runtime_and_limits() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/pi-sandbox.json').to_string()
	ref := json2.decode[SandboxChecks](data, strict: true)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.rows.len == 10 && ref.maximum == 8388608
	for row in ref.rows {
		assert sandbox_version(row.version) == row.admitted
	}
	assert nativeprocess.terminal_flags('/test/bootstrap.cjs') == ref.flags
	for value in ['v26.5.1', '26.5.1-rc.1', '26', '26.x.1', '-27.0.1', '26.5.1\n', '26.05.1,extra'] {
		assert !sandbox_version(value)
	}
	assert contracts.sandbox_admit(true, true, true, ref.maximum)
	assert !contracts.sandbox_admit(true, true, true, ref.maximum + 1)
	assert contracts.sandbox_limit(9999, 1048576, 65536, 256)
	assert !contracts.sandbox_limit(10000, 0, 0, 0)
	assert !contracts.sandbox_limit(1, 1048577, 0, 0)
	assert !contracts.sandbox_limit(1, 0, 65537, 0)
	assert !contracts.sandbox_limit(1, 0, 0, 257)
}

fn test_rejected_or_expired_bundle_cannot_start() ! {
	scope := PluginScope{'sha256:' + 'a'.repeat(64), 'billing', '00000000-0000-0000-0000-000000000001', model.sha('bundle')}
	if _ := run_isolated(scope, '', 'tampered', fn (_ PluginScope) PluginGrant {
		panic('tampered bundle reached authorization')
	}) {
		assert false
	}
	for g in [PluginGrant{}, PluginGrant{true, true, false, 1, max_i64},
		PluginGrant{true, false, true, 1, max_i64}, PluginGrant{true, true, true, 1, 1},
		PluginGrant{false, true, true, 1, max_i64}, PluginGrant{true, true, true, 0, max_i64}] {
		if _ := run_isolated(scope, '', 'bundle', fn [g] (_ PluginScope) PluginGrant { return g }) {
			assert false
		}
	}
}
