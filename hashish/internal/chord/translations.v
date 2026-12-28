module chord

// String catalogs from Pi packages/chord/src/surfaces/translations.ts and
// messages.ts. See docs/vroom/PI-LICENSE. The input is already local data.
// Nothing here loads plugins or evaluates a message as code.
import encoding.utf8

pub struct TranslationCatalog {
pub:
	locale   string
	messages map[string]string
}

pub struct TranslationSource {
pub:
	plugin    string
	namespace string
	catalogs  []TranslationCatalog
}

pub struct TranslationPatch {
pub:
	plugin    string
	namespace string
	locale    string
	messages  map[string]string
	override  bool
}

pub struct TranslationConflict {
pub:
	message string
	plugins []string
}

// A declaration keeps all of its own catalogs independently of the winners.
// The first catalog determines which keys a message from a link may use.
struct TranslationDeclaration {
	plugin   string
	first    string
	catalogs map[string]map[string]string
}

pub struct TranslationIndex {
	functions map[string]map[string]MessageFunction
	own      map[string]TranslationDeclaration
	catalogs map[string]map[string]TranslationPatch
pub:
	locales   []string
	conflicts []TranslationConflict
}

pub fn (index &TranslationIndex) owner(namespace string) ?string {
	declaration := index.own[namespace] or { return none }
	return declaration.plugin
}

pub fn (index &TranslationIndex) provider(namespace string, locale string) ?string {
	tag := canonical_locale(locale)?
	winner := index.catalogs[namespace][tag] or { return none }
	return winner.plugin
}

fn translation_namespace(name string) bool {
	if name == '' { return false }
	for ch in name {
		if !ch.is_digit() && !(ch >= `a` && ch <= `z`) && ch !in [`@`, `/`, `.`, `_`, `-`] {
			return false
		}
	}
	return true
}

fn translation_messages(messages map[string]string) !map[string]string {
	for name, text in messages {
		if !utf8.validate_str(name) || !utf8.validate_str(text) {
			return error('Invalid catalog UTF-8')
		}
	}
	return messages.clone()
}

fn declare_translation(source TranslationSource) !TranslationDeclaration {
	if !translation_namespace(source.namespace) { return error('Invalid messages namespace') }
	if source.catalogs.len == 0 { return error('A messages declaration needs a catalog') }
	mut catalogs := map[string]map[string]string{}
	mut first := ''
	for catalog in source.catalogs {
		tag := canonical_locale(catalog.locale) or { return error('Invalid catalog locale') }
		// A second spelling of one tag replaces its value in place.
		if first == '' { first = tag }
		catalogs[tag] = translation_messages(catalog.messages)!
	}
	return TranslationDeclaration{ plugin: source.plugin, first: first, catalogs: catalogs }
}

struct TranslationBuilder {
mut:
	own       map[string]TranslationDeclaration
	catalogs  map[string]map[string]TranslationPatch
	locales   map[string]bool
	conflicts []TranslationConflict
}

fn (mut builder TranslationBuilder) offer(item TranslationPatch) {
	builder.locales[item.locale] = true
	if winner := builder.catalogs[item.namespace][item.locale] {
		if winner.override == item.override {
			builder.conflicts << TranslationConflict{
				message: '${item.namespace} in ${item.locale} is contributed twice'
				plugins: [winner.plugin, item.plugin]
			}
		}
		if winner.override || !item.override { return }
	}
	builder.catalogs[item.namespace][item.locale] = item
}

fn (mut builder TranslationBuilder) declare(source TranslationSource) ! {
	declaration := declare_translation(source)!
	if owner := builder.own[source.namespace] {
		builder.conflicts << TranslationConflict{
			message: "${source.namespace}'s declaration is contributed twice"
			plugins: [owner.plugin, source.plugin]
		}
	} else {
		builder.own[source.namespace] = declaration
	}
	for tag, messages in declaration.catalogs {
		builder.offer(TranslationPatch{ plugin: source.plugin, namespace: source.namespace, locale: tag, messages: messages })
	}
}

// Pi's registry table is already sorted by plugin name. Group once and
// preserve source order, followed by patch order, within the same plugin.
pub fn compose_translations(sources []TranslationSource, patches []TranslationPatch) !TranslationIndex {
	mut plugins := map[string]bool{}
	mut owners := map[string][]int{}
	mut packs := map[string][]int{}
	for i, source in sources {
		plugins[source.plugin] = true
		owners[source.plugin] << i
	}
	for i, patch in patches {
		plugins[patch.plugin] = true
		packs[patch.plugin] << i
	}
	mut builder := TranslationBuilder{}
	mut order := plugins.keys()
	order.sort()
	for plugin in order {
		for i in owners[plugin] { builder.declare(sources[i])! }
		for i in packs[plugin] {
			item := patches[i]
			tag := canonical_locale(item.locale) or {
				builder.conflicts << TranslationConflict{
					message: '"${item.locale}" is no locale (${item.namespace})'
					plugins: [plugin]
				}
				continue
			}
			builder.offer(TranslationPatch{ ...item, locale: tag, messages: translation_messages(item.messages)! })
		}
	}
	mut locales := builder.locales.keys()
	locales.sort()
	return TranslationIndex{
		locales:   locales
		conflicts: builder.conflicts
		catalogs:  builder.catalogs
		own:       builder.own
	}
}
