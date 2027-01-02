module roomlocale

// Trusted English catalogs from Pi (MIT, docs/vroom/PI-LICENSE).
// Build once when loading plugins. Requests reuse immutable language views.
import hashish.internal.chord
import hashish.internal.contracts
import json2
import math

struct EnglishWords {
	literals map[string]string
	arities  map[string]int
}

pub struct PluginBundle {
	revision string
	words    map[string]EnglishWords
}

pub struct PluginCatalog {
pub:
	native  chord.LocalCatalog
	arities map[string]int
}

pub struct PluginLanguage {
	namespace string
	language  chord.Language
}

pub fn plugin_bundle() !PluginBundle {
	file := $embed_file('@VMODROOT/hashish/internal/roomlocale/english.json').to_string()
	return json2.decode[PluginBundle](file, strict: true)!
}

pub fn (b &PluginBundle) namespaces() []string {
	return b.words.keys().sorted()
}

fn bind_phrase(namespace string, key string, count int) chord.MessageFunction {
	return fn [namespace, key, count] (locale string, args []json2.Any) !string {
		if args.len != count { return error('Invalid catalog arguments') }
		return phrase(namespace, key, PhraseValues{locale, args})!
	}
}

pub fn (b &PluginBundle) catalog(namespace string) !PluginCatalog {
	source := b.words[namespace] or { return error('Unknown plugin catalog') }
	mut callbacks := map[string]chord.MessageFunction{}
	for key, count in source.arities {
		callbacks[key] = bind_phrase(namespace, key, count)
	}
	return PluginCatalog{
		native: chord.LocalCatalog{
			plugin:    namespace
			namespace: namespace
			locale:    'en'
			messages:  source.literals
			functions: callbacks
		}
		arities: source.arities
	}
}

pub fn (p &PluginCatalog) language(locale string) !PluginLanguage {
	index := chord.local_messages([p.native])!
	return PluginLanguage{p.native.namespace, chord.create_language(locale, index, [])!}
}

// Report unknown keys and invalid formatter inputs rather than displaying a
// raw identifier or forwarding a private callback error to a client.
pub fn (l &PluginLanguage) text(key string, args []json2.Any) !string {
	result := l.language.render_local(l.namespace, key, args)!
	for report in result.reports {
		if report.kind != 'fallback' { return error('Unavailable plugin message') }
	}
	return result.text
}

pub fn (l &PluginLanguage) cost_figure(amount f64) !string {
	if l.namespace != 'pi.transcript' || math.is_nan(amount) || amount < 0 || amount > max_figure {
		return error('Invalid cost')
	}
	mode := contracts.catalog_price(amount > 0, amount >= 0.01, amount >= 99.995, amount >= 1000)
	return match mode {
		0 { l.text('costLessThan', [json2.Any(0.01)])! }
		1 { l.text('costCents', [json2.Any(amount)])! }
		2 { l.text('costDollars', [json2.Any(amount)])! }
		3 { l.text('costCompact', [json2.Any(amount)])! }
		else { return error('Invalid cost class') }
	}
}

pub fn (l &PluginLanguage) tree_line_count(count i64) !string {
	scale := contracts.catalog_tree_unit(count)
	if l.namespace != 'pi.vcs' || scale == 0 { return error('Invalid file count') }
	if scale == 1 { return count.str() }
	number := l.text('treeNumber', [json2.Any(f64(count) / f64(scale))])!
	return number + if scale == 1000 { 'K' } else { 'M' }
}
