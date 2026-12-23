module roomplugins

fn test_workspace_reincludes_by_matching_pattern_text_before_paths() ! {
	mut budget := ListingBudget{}
	path := 'plugins/reader'
	assert !budget.workspace_member(path, [])!
	assert !budget.workspace_member(path, ['!plugins/draft'])!
	assert !budget.workspace_member(path, ['!plugins/reader', 'plugins/*'])!
	assert budget.workspace_member(path, ['plugins/*', '!plugins/reader', 'plugins/reader'])!
	// A later literal removes the earlier wildcard exclusion altogether.
	assert budget.workspace_member('plugins/parser', ['plugins/*', '!plugins/*', path])!
	// A negation can match the literal '*' in a positive pattern without
	// matching the full path. Changing their order reverses the result.
	assert !budget.workspace_member(path, ['plugins/*', '!plugins/?'])!
	assert budget.workspace_member(path, ['!plugins/?', 'plugins/*'])!
	assert !budget.workspace_member(path, ['plugins/*', '!plugins/reader', 'plugins/parser'])!
	assert budget.workspace_member(path, ['plugins/*', '!plugins/reader', 'plugins/parser', path])!
}

fn test_workspace_normalizes_only_pinned_slashes_and_bangs() ! {
	mut budget := ListingBudget{}
	for pattern in ['./apps/*/', '//apps/*//', '././apps/*', './//apps/*///', '!!apps/*',
		'!!!!./apps/*/'] {
		assert budget.workspace_member('apps/ui', [pattern])!, pattern
	}
	for pattern in ['apps//ui', 'apps/./ui', '/./apps/*', './././apps/*', '!!!apps/*'] {
		assert !budget.workspace_member('apps/ui', [pattern])!, pattern
	}
	assert budget.workspace_member('..generated', ['..generated'])!
	assert budget.workspace_member('packages/@org/tools', ['{apps,packages}/@*/*'])!
	assert budget.workspace_member('apps/ui', ['apps/**', '!!!apps/*', '!!./apps/ui'])!
	assert !budget.workspace_member('apps/ui', ['apps/**', '!!!apps/*'])!
	assert !budget.workspace_member('apps/ui', ['apps/UI'])!
}

fn test_install_top_ascends_only_to_repository_and_from_the_original_member() ! {
	mut budget := ListingBudget{}
	dir := 'repo/packages/@acme/review'
	roots := {
		'.':                          ['**']
		'repo':                       ['packages/@*/*']
		'repo/packages':              ['@acme/*']
		'repo/packages/@acme':        ['*', '!review']
		'repo/packages/@acme/review': ['**']
	}
	assert budget.install_top(dir, roots)! == 'repo/packages'
	assert budget.install_top(dir, {
		'.':    ['repo/packages/**']
		'repo': ['apps/*']
	})! == '.'
	assert budget.install_top(dir, {
		'repo/packages/@acme/review': ['**']
		'..':                         ['**']
	})! == dir
	assert budget.install_top('.', {
		'.':  ['**']
		'..': ['**']
	})! == '.'
	assert budget.install_top('packages/reader', {
		'packages': ['*']
		'.':        ['[z-a]']
	})! == 'packages'
}

fn test_workspace_cache_shares_compilation_but_charges_every_candidate() ! {
	mut budget := ListingBudget{ patterns: 2, alternatives: 2, checks: 257 }
	globs := ['plugins/*', '!plugins/draft']
	// One comparison filters the pattern list, then two per candidate.
	for i in 0 .. 128 {
		assert budget.workspace_member('plugins/member-' + i.str(), globs)!
	}
	assert budget.patterns == 0 && budget.alternatives == 0
	assert budget.checks == 0 && budget.workspaces.len == 1
	if _ := budget.workspace_member('plugins/new', globs) {
		assert false
	} else {
		assert err.msg() == folder_limit_error
	}
	// An invalid pattern cannot borrow the cache key of two valid entries.
	if _ := budget.workspace_member('plugins/new', ['plugins/*\x00!plugins/draft']) {
		assert false
	} else {
		assert err.msg() == folder_listing_error
	}
}

fn test_workspace_limits_are_checked_before_unsupported_matches() ! {
	mut budget := ListingBudget{}
	for path in ['', '/absolute', 'packages/', 'a/../b', 'a/./b', 'a//b', r'a\b', 'a:b', 'NUL',
		'a\x00b', 'a\nb', 'café', 'x/'.repeat(64) + 'p', 'x'.repeat(4097)] {
		if _ := budget.workspace_member(path, ['**']) {
			assert false, path
		}
		if _ := budget.install_top(path, {
			'.': ['**']
		}) {
			assert false, path
		}
	}
	for pattern in ['../x', './../x', 'a/../b', r'pkg\*', 'C:/pkg', 'private\ncontent', 'café',
		'z'.repeat(257), '!'.repeat(257), '[z-a]', '{a,b}'.repeat(7)] {
		if _ := budget.workspace_member('demo', ['**', pattern]) {
			assert false, pattern
		} else {
			assert err.msg() in [folder_listing_error, folder_limit_error]
		}
	}
	assert budget.workspace_member('x/'.repeat(63) + 'p', ['**'])!
	assert budget.workspace_member('a'.repeat(256), ['a'.repeat(256)])!
	mut too_many := ListingBudget{}
	if _ := too_many.workspace_member('apps/ui', []string{len: 65, init: '*'}) {
		assert false
	}
	assert too_many.workspaces.len == 0
	mut expansion := ListingBudget{ alternatives: 1 }
	if _ := expansion.workspace_member('demo', ['{demo,other}']) {
		assert false
	}
	assert expansion.workspaces.len == 0
	mut work := ListingBudget{ match_work: 1 }
	if _ := work.workspace_member('demo', ['**']) {
		assert false
	}
	mut comparisons := ListingBudget{ checks: 0 }
	if _ := comparisons.workspace_member('demo', ['!x', '*']) {
		assert false
	}
	assert comparisons.workspaces.len == 0
}

fn test_package_hash_preserves_raw_hex_and_install_order() {
	// SHA-256 of the two original manifest byte streams, including LF.
	own := '9c4bc41988155102f8e5d9ce380b7a80e0688dd90db9f9457392fdea1fe0055c'
	above := '1b67971944229b93cdcebe71b98a0de6c031cbac55972e46013bc8658dd0445c'
	assert package_hash(own, '') == own
	assert package_hash(own, above) == '49cd892e0ef7a35fb838ed81ec56b9c1d75c55ff14899677e6b11ef157838b26'
	assert package_hash(above, own) == '7a6d0cd137baef34114bb70ff5dee1f21b88ff7ede0c1daa1c4a96c3f86da9cf'
}
