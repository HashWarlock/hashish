module roomplugins

import json2

struct GuideSample {
	text string
	fallback string
	title string
	summary string
}

struct SplitSample {
	chunk string
	n int
	suffix string
	lengths []int
}

struct GuideSelection {
	name string
	key string
	value string
}

struct GuideCase {
	text string
	whole bool
	headings []GuideHeading
	outline []GuideRow
	selections []GuideSelection
}

struct GuideReplay {
	heads []GuideSample
	tests []string
	parts []SplitSample
	cases []GuideCase
	revision string
}

fn test_guide_headings_and_lossless_parts_match_pi() ! {
	f := json2.decode[GuideReplay]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-doc-reader.json').to_string(),strict:true)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.heads.len == 12 && f.parts.len == 8 && f.cases.len == 4 && f.tests.len == 3
	for sample in f.heads {
		assert guide_head(sample.text,sample.fallback)! == GuideHead{sample.title,sample.summary}
	}
	for sample in f.parts {
		text := sample.chunk.repeat(sample.n)+sample.suffix
		parts := guide_parts(text)!
		assert parts.map(prompt_units(it)) == sample.lengths
		assert parts.join('') == text
	}
	for row in f.cases {
		doc := guide_index(row.text,row.headings,row.whole)!
		assert doc.rows == row.outline
		assert row.selections.len == 13
		for r in row.selections {
			got := doc.section(r.name) or { assert r.key == '';continue }
			assert got == r.value && r.key != ''
		}
	}
}

fn test_guide_rejects_invalid_offsets_and_keeps_the_preamble_addressable() ! {
	for pos in [-1,1,2,3,5,8,99] {
		if _ := guide_index('💡\r\n# Hi',[GuideHeading{'h1',1,'Hi',pos}],true) { assert false }
	}
	assert guide_index('💡\r\n# Hi',[GuideHeading{'h1',1,'Hi',4}],true)!.section('h0')! == '💡\r\n'
	assert guide_index('no headings',[],false)!.section('h0')! == 'no headings'
	if _ := guide_index('',[],true)!.section('h0') { assert false }
	title := '🪴'.repeat(130)
	long := guide_index('# '+title,[GuideHeading{'h1',1,title,0}],true)!
	assert prompt_units(long.rows[0].title) == 199
	assert long.section(title)! == '# '+title
}
