module roomplugins

fn test_glob_braces_expand_leftmost_with_independent_nested_groups() ! {
	assert glob_alternatives('suite/{a,{b,c},}/{1,2}')! == ['suite/a/1', 'suite/a/2', 'suite/b/1',
		'suite/b/2', 'suite/c/1', 'suite/c/2', 'suite//1', 'suite//2']
	assert glob_alternatives('x{y}{z{a,b}}')! == ['x{y}{za}', 'x{y}{zb}']
	assert glob_alternatives('a{b,{c,d}')! == ['a{b,c', 'a{b,d']
	assert glob_alternatives('}{a,,b}')! == ['}a', '}', '}b']
	assert glob_alternatives('{,}')! == ['', '']
	assert glob_alternatives('literal{a}')! == ['literal{a}']
}

fn test_glob_anchors_and_literal_punctuation() ! {
	for text in ['', '.', '@tools/Editor-1.0', 'x+y', r'()|^$~', '[missing', '[]', r'a\b'] {
		glob := compile_glob(text)!
		assert glob.matches(text), text
		assert !glob.matches('p' + text), text
		assert !glob.matches(text + 'p'), text
	}
	glob := compile_glob('@scope/{lib,app}/v?.*')!
	assert glob.matches('@scope/lib/v1.x')
	assert glob.matches('@scope/app/vX.')
	assert !glob.matches('@scope/app/v12.x')
	assert !glob.matches('@scope/app/v/.x')
	assert !glob.matches('@scope/lib/v1.x/y')
	assert !glob.matches('@scope/Lib/v1.x')
}

fn test_glob_character_classes_and_ranges() ! {
	mixed := compile_glob('[A-Z0-9][_a-c-][!x][^0]')!
	assert mixed.matches('Q_by')
	assert mixed.matches('7-/z')
	assert !mixed.matches('7-xz')
	assert !mixed.matches('7bz0')
	assert !mixed.matches('aaz1')
	assert !mixed.matches('Qdzz')
	// The leading ] inside a class is literal. A negated empty class
	// accepts any byte, even the separator excluded by question marks.
	assert compile_glob('[]a]')!.matches(']')
	assert compile_glob('[]a]')!.matches('a')
	assert compile_glob('[!]')!.matches('/')
	assert compile_glob('[^]')!.matches('~')
	assert compile_glob('[?]')!.matches('?')
	assert compile_glob('[{a,b}]')!.matches('b')
	assert !compile_glob('[{a,b}]')!.matches(',')
	assert !compile_glob('?')!.matches('/')
	for c in 32 .. 127 {
		value := u8(c).ascii_str()
		assert compile_glob('[ -~]')!.matches(value)
		assert !compile_glob('[! -~]')!.matches(value)
	}
}

fn test_glob_optional_directories_vs_cross_segment_wildcards() ! {
	g := compile_glob('deep/**/p?')!
	assert g.matches('deep/p1')
	assert g.matches('deep/a/b/p2')
	assert !g.matches('deep/abp1')
	assert !g.matches('deep/a/p1/x')
	assert compile_glob('a**b')!.matches('a/b/cb')
	assert compile_glob('a**/b')!.matches('ab')
	assert compile_glob('a**/b')!.matches('ax/y/b')
	assert !compile_glob('a**/b')!.matches('axb')
	assert compile_glob('**/')!.matches('')
	assert !compile_glob('**/')!.matches('x')
	assert compile_glob('***')!.matches('a/b')
	assert !compile_glob('*')!.matches('a/b')
	assert !compile_glob('*/*')!.matches('a')
	multi := compile_glob('x*/**/src/**/v[01]*')!
	for path in ['x/src/v1', 'x2/lib/src/docs/v0-next', 'x/src/m/src/v0'] {
		assert multi.matches(path), path
	}
	for path in ['x/src', 'x/src/v2', 'x/src/av1', 'x/src/v0/suffix', 'xsrclibv0'] {
		assert !multi.matches(path), path
	}
}

fn test_glob_prunes_using_original_segments() ! {
	simple := compile_glob('suite/{apps,tools}/p?')!
	assert simple.may_match_below('suite')
	assert simple.may_match_below('suite/apps')
	assert simple.may_match_below('suite/tools')
	assert !simple.may_match_below('suite/other')
	assert !simple.may_match_below('suite/tools/p1')
	assert !simple.may_match_below('suite/tools/p1/src')
	assert !compile_glob('*')!.may_match_below('x')
	glob := compile_glob('@scope/**/lib?')!
	assert glob.may_match_below('@scope/foo/sub')
	assert !glob.may_match_below('@other')
	// The reference splits the unexpanded pattern for traversal and
	// permits descent as soon as any segment contains consecutive stars.
	across := compile_glob('a/{b,c/d}/x*')!
	assert across.matches('a/b/x')
	assert !across.may_match_below('a/b')
	assert compile_glob('p/xx**yy')!.may_match_below('p/other')
}

fn test_glob_refuses_excessive_expansion_or_invalid_ranges_up_front() ! {
	assert compile_glob('a'.repeat(256))!.matches('a'.repeat(256))
	assert compile_glob('{'.repeat(256))!.matches('{'.repeat(256))
	full := compile_glob('a'.repeat(58) + '{x,y}'.repeat(6))!
	assert full.alternatives.len == 64
	assert full.matches('a'.repeat(58) + 'xxxxxx')
	assert full.matches('a'.repeat(58) + 'yyyyyy')
	for pattern in ['a'.repeat(257), 'a'.repeat(59) + '{x,y}'.repeat(6), '{x,y}'.repeat(7),
		'{' + ','.repeat(64) + '}', '{,}'.repeat(80), '[z-a]', '[!9-0]', '{good,[z-a]}', '[a--]',
		'a\nb', 'a\x00b', 'a\x7fb', 'café'] {
		if _ := compile_glob(pattern) {
			assert false, pattern
		}
	}
	any := compile_glob('**')!
	for a in ['a\nb', 'a\x00b', 'café'] {
		assert !any.matches(a)
		assert !any.may_match_below(a)
	}
}

fn test_glob_many_wildcards_remain_bounded_and_reusable() ! {
	// A naive backtracking search would explore all partitions of this
	// 1,500-byte input before seeing that no middle byte is a b.
	g := compile_glob('*a'.repeat(126) + '*b?*')!
	path := 'a'.repeat(1500)
	assert !g.matches(path)
	assert g.matches(path + 'bc')
	assert !g.matches(path + '/bc')
	assert g.matches('a'.repeat(126) + 'bc')
	assert !g.matches('a'.repeat(125) + 'bc')
}
