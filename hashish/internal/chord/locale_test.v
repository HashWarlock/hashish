module chord

import json2

struct LocaleFixture {
	revision  string
	scripts   []LocaleScripts
	canonical []LocaleTag
	choices   []LocaleChoice
}

struct LocaleScripts {
	script    string
	languages []string
}

struct LocaleTag {
	input     string
	tag       string
	script    string
	direction string
	chain     []string
}

struct LocaleChoice {
	pick      string
	preferred []string
	offered   []string
	locale    string
	matched   string
	resolved  string
	formats   string
}

fn test_pinned_chord_language_decisions() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-locale.json').to_string()
	fixture := json2.decode[LocaleFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut seen := map[string]bool{}
	for group in fixture.scripts {
		for lang in group.languages {
			assert lang.len == 2 && lang !in seen
			seen[lang] = true
			tag := canonical_locale(lang) or { return error('Missing language ' + lang) }
			assert locale_script(tag) == group.script, 'Script for ' + lang
		}
	}
	assert seen.len == 676
	mut invalid := 0
	assert fixture.canonical.len == 230
	for example in fixture.canonical {
		tag := canonical_locale(example.input) or { '' }
		assert tag == example.tag, 'Canonical tag for ' + example.input
		if tag == '' {
			invalid++
			continue
		}
		again := canonical_locale(tag) or { return error('Invalid canonical tag ' + tag) }
		assert again == tag
		assert locale_chain(tag) == example.chain, 'Fallback for ' + tag
		assert locale_script(tag) == example.script, 'Script for ' + tag
		assert locale_direction(tag) == example.direction, 'Direction for ' + tag
	}
	assert invalid == 30
	assert fixture.choices.len == 124
	for i, example in fixture.choices {
		matched := match_locale(example.preferred, example.offered) or { '' }
		assert matched == example.matched, 'Matching scenario ' + i.str()
		assert resolve_locale(example.pick, example.preferred, example.offered) == example.resolved, 'Resolution scenario ' + i.str()
		assert format_locale(example.locale, example.preferred) == example.formats, 'Formatting scenario ' + i.str()
	}
}

fn test_catalog_locale_profile_rejects_unsupported_extensions_and_limits() {
	limit := 'en-x-' + 'abcdefgh-'.repeat(27) + 'abcdefg'
	assert limit.len == 255
	valid := canonical_locale(limit) or { '' }
	assert valid == limit
	for input in [limit + 'h', 'en-u-ca-gregory-ca-buddhist', 'en-t-fr', 'en-a-bcd', 'en-u-forever',
		'en-x-', 'de-CH-1996-1996', '\x00en', 'zh-Hant-TW\n', 'a-b', 'not a tag'] {
		if _ := canonical_locale(input) {
			assert false
		}
	}
	assert resolve_locale('en-t-fr', ['es'], ['en', 'es']) == 'es'
	assert format_locale('zh-Hans', ['zh-TW', 'zh-CN']) == 'zh-CN'
}
