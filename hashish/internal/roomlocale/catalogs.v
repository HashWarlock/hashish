module roomlocale

// The checked-in labels come from the pinned Pi catalogs (MIT, see
// docs/vroom/PI-LICENSE) and the Vroom UI. No browser or plugin may
// contribute a namespace, a translation function or markup at runtime.
import hashish.internal.chord
import json2

const offered = ['de', 'en', 'es', 'fr', 'ja', 'ko', 'zh-Hans', 'zh-Hant']

struct Catalogs {
	revision string
	words    map[string]LanguagePack
}

struct LanguagePack {
	name     string
	catalogs map[string]map[string]string
}

struct Page {
	locale  string
	formats string
	dir     string
	options []json2.Any
	labels  map[string]json2.Any
}

fn catalogs() !Catalogs {
	file := $embed_file('@VMODROOT/hashish/internal/roomlocale/catalogs.json').to_string()
	return json2.decode[Catalogs](file, strict: true)!
}

fn native_words() !map[string]map[string]string {
	file := $embed_file('@VMODROOT/hashish/internal/roomlocale/vroom.json').to_string()
	return json2.decode[map[string]map[string]string](file, strict: true)!
}

// Only the base and the selected catalog are needed on a page. Derive
// keys from the base, so a translation cannot create a new UI action.
fn assemble(locale string, primary map[string]map[string]string,
	translated map[string]map[string]string) !chord.TranslationIndex {
	mut sources := []chord.TranslationSource{}
	mut patches := []chord.TranslationPatch{}
	for namespace, words in primary {
		sources << chord.TranslationSource{
			plugin:    'vroom'
			namespace: namespace
			catalogs:  [chord.TranslationCatalog{locale: 'en', messages: words}]
		}
		if locale != 'en' && namespace in translated {
			patches << chord.TranslationPatch{
				plugin:    'pi.translations'
				namespace: namespace
				locale:    locale
				messages:  translated[namespace]
			}
		}
	}
	return chord.compose_translations(sources, patches)!
}

fn (c Catalogs) dictionaries(tag string, custom map[string]map[string]string) !map[string]map[string]string {
	pack := c.words[tag] or { return error('Missing application language') }
	mut out := pack.catalogs.clone()
	out['vroom'] = custom[tag] or { return error('Missing Vroom language') }
	return out
}

fn localized(locale string, preferred []string) !Page {
	all := catalogs()!
	extra := native_words()!
	primary := all.dictionaries('en', extra)!
	translated := all.dictionaries(locale, extra)!
	index := assemble(locale, primary, translated)!
	lang := chord.create_language(locale, index, preferred)!
	mut labels := map[string]json2.Any{}
	for namespace, words in primary {
		for key, _ in words {
			labels[namespace + '.' + key] = lang.render(namespace, key).text
		}
	}
	mut options := []json2.Any{}
	for tag in offered {
		options << json2.Any({ 'value': json2.Any(tag), 'label': all.words[tag].name })
	}
	return Page{lang.locale, lang.formats, lang.dir, options, labels}
}
