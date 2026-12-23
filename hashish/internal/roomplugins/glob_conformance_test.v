module roomplugins

import json2

struct ChordGlobCases {
	revision string
	paths    []string
	rows     []ChordGlobRow
}

struct ChordGlobRow {
	pattern string
	matches []string
	below   []string
}

// The pin records positive paths for each decision. Comparing the entire
// lists in path order also checks all negative cases without consulting Node.
fn test_pinned_chord_glob_decisions() ! {
	bytes := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-globs.json').to_string()
	cases := json2.decode[ChordGlobCases](bytes, strict: true)!
	catalog := bundled()!
	assert cases.revision == catalog.revision
	assert cases.paths.len == 20
	assert cases.rows.len == 30
	for row in cases.rows {
		glob := compile_glob(row.pattern)!
		assert cases.paths.filter(glob.matches(it)) == row.matches, 'matchesGlob ${row.pattern}'
		assert cases.paths.filter(glob.may_match_below(it)) == row.below, 'mayMatchBelow ${row.pattern}'
	}
}
