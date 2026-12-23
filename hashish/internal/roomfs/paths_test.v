module roomfs

fn test_portable_path_segments_and_boundaries() {
	assert stages.len == 8
	for stage in stages {
		for ext in ['md','txt','json'] { assert valid_path(stage + '/a1_b-2.' + ext) }
	}
	assert valid_path('plan/' + 'a'.repeat(56) + '.md')
	for path in ['plan/' + 'x'.repeat(57) + '.md','plan/', 'plan/.md', 'plan/-a.md', 'plan/../a.md',
		'/plan/brief.txt','build\\x.md','plan/entry.md.exe','plan/a..txt','plan/null.md ',
		'release/LATEST.md','release/con.md','release/com1.txt','build/lpt2.json','verify/f.md?x',
		'respond/a%2fb.md','operate/a:b.md','verify/file.html','other/note.txt'] {
		assert !valid_path(path), path
	}
	assert valid_product('aux') && !portable_product('aux')
	assert portable_product('product-2') && !valid_product('product--2')
}
