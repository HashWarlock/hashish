module chord

// Port of apps/roam/plugins/translations/{sources,stale,english,languages}.ts
// (MIT, docs/vroom/PI-LICENSE). Data only. Neither Git nor message code runs.
import strings

pub struct CatalogLanguage {
pub:
	locale string
	name   string
}

pub fn roam_catalog_languages() []CatalogLanguage {
	return [
		CatalogLanguage{'de', 'German'},
		CatalogLanguage{'ja', 'Japanese'},
		CatalogLanguage{'zh-Hans', 'Simplified Chinese'},
		CatalogLanguage{'zh-Hant', 'Traditional Chinese'},
		CatalogLanguage{'ko', 'Korean'},
		CatalogLanguage{'es', 'Spanish'},
		CatalogLanguage{'fr', 'French'},
	]
}

// The trusted caller supplies facts from the catalog's last commit and
// the English file's subsequent history. File timestamps play no role.
pub struct CatalogHistory {
pub:
	committed     bool
	later         bool
	english_dirty bool
	catalog_dirty bool
}

pub struct CatalogFreshness {
pub:
	stale   bool
	pending bool
}

pub fn catalog_freshness(history CatalogHistory) CatalogFreshness {
	pending := history.committed && history.english_dirty && !history.catalog_dirty
	return CatalogFreshness{
		stale:   history.committed && (history.later || pending)
		pending: pending
	}
}

// A function's source is opaque. A translator can inspect it without
// loading a plugin or executing the formatter.
pub struct CatalogWord {
pub:
	text        string
	is_function bool
}

// Pi's English export drops padding left by stripped parameter types
// and removes indentation tabs from bodies. Literal text stays unchanged.
pub fn (word CatalogWord) shown() string {
	text := word.text
	if !word.is_function { return text }
	marker := if text.starts_with('function') { '{' } else { '=>' }
	end := text.index(marker) or { return text }
	mut out := strings.new_builder(text.len)
	mut i := 0
	for i < end {
		if text[i] != ` ` {
			out.write_u8(text[i])
			i++
			continue
		}
		start := i
		for i < end && text[i] == ` ` { i++ }
		if i - start == 1 || i == end || text[i] !in [`,`, `)`] { out.write_u8(` `) }
	}
	for i < text.len {
		ch := text[i]
		out.write_u8(ch)
		i++
		if ch == `\n` {
			for i < text.len && text[i] == `\t` { i++ }
		}
	}
	return out.str()
}

pub struct CatalogSource {
pub:
	file      string
	catalog   string
	namespace string
	messages  map[string]CatalogWord
}

pub struct LocalizedCatalog {
pub:
	namespace string
	locale    string
	messages  map[string]CatalogWord
}

pub enum CatalogProblem {
	absent
	empty
	wrong_form
}

pub struct UntranslatedWord {
pub:
	file      string
	catalog   string
	namespace string
	key       string
	english   CatalogWord
	problem   CatalogProblem
}

pub struct ObsoleteWord {
pub:
	namespace string
	key       string
}

pub struct CatalogReview {
pub:
	missing      []UntranslatedWord
	obsolete     []ObsoleteWord
	duplicates   []string
	unknown      []string
	wrong_locale []string
}

// Keep the untranslated list in the supplied English declaration order.
// As in Pi, the last catalog for a namespace determines availability.
// Structural defects and extra keys are independent diagnostics.
pub fn review_catalogs(locale string, sources []CatalogSource, catalogs []LocalizedCatalog) CatalogReview {
	mut known := map[string]bool{}
	for source in sources { known[source.namespace] = true }
	mut selected := map[string]int{}
	mut duplicates := []string{}
	mut unknown := []string{}
	mut wrong_locale := []string{}
	for i, catalog in catalogs {
		ns := catalog.namespace
		if ns in selected {
			duplicates << ns
		} else if ns !in known {
			unknown << ns
		}
		if catalog.locale != locale { wrong_locale << ns }
		selected[ns] = i
	}
	mut missing := []UntranslatedWord{}
	mut obsolete := []ObsoleteWord{}
	for source in sources {
		at_index := selected[source.namespace] or { -1 }
		for name, word in source.messages {
			mut problem := CatalogProblem.absent
			if at_index >= 0 {
				if translated := catalogs[at_index].messages[name] {
					if translated.is_function != word.is_function {
						problem = .wrong_form
					} else if !translated.is_function && translated.text == '' {
						problem = .empty
					} else {
						continue
					}
				}
			}
			missing << UntranslatedWord{
				file:      source.file
				catalog:   source.catalog
				namespace: source.namespace
				key:       name
				english:   word
				problem:   problem
			}
		}
		if at_index < 0 { continue }
		for name, _ in catalogs[at_index].messages {
			if name !in source.messages {
				obsolete << ObsoleteWord{source.namespace, name}
			}
		}
	}
	return CatalogReview{
		missing:      missing
		obsolete:     obsolete
		duplicates:   duplicates
		unknown:      unknown
		wrong_locale: wrong_locale
	}
}

// An adapter for Vroom's existing literal-only declarations. The first
// catalog supplies the original keys. Overrides are selected by the
// caller before auditing, not resolved by the display fallback chain.
pub fn review_translation_patches(locale string, sources []TranslationSource, translations []TranslationPatch) CatalogReview {
	mut english := []CatalogSource{}
	for source in sources {
		if source.catalogs.len == 0 { continue }
		english << CatalogSource{
			catalog:   source.plugin
			namespace: source.namespace
			messages:  literal_catalog_words(source.catalogs[0].messages)
		}
	}
	mut localized := []LocalizedCatalog{}
	for patch in translations {
		localized << LocalizedCatalog{
			namespace: patch.namespace
			locale:    patch.locale
			messages:  literal_catalog_words(patch.messages)
		}
	}
	return review_catalogs(locale, english, localized)
}

fn literal_catalog_words(messages map[string]string) map[string]CatalogWord {
	mut words := map[string]CatalogWord{}
	for name, text in messages { words[name] = CatalogWord{ text: text } }
	return words
}

pub struct CatalogPluginText {
pub:
	title       string
	description string
}

pub struct PluginTextReview {
pub:
	missing      []string
	obsolete     []string
	wrong_locale bool
}

pub fn review_plugin_texts(locale string, expected []string, supplied string, plugins map[string]CatalogPluginText) PluginTextReview {
	mut missing := []string{}
	mut obsolete := []string{}
	for name in expected {
		words := plugins[name] or { CatalogPluginText{} }
		if words.title == '' || words.description == '' { missing << name }
	}
	for name, _ in plugins {
		if name !in expected { obsolete << name }
	}
	return PluginTextReview{ missing: missing, obsolete: obsolete, wrong_locale: locale != supplied }
}
