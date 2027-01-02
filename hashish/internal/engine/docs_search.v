module engine

import hashish.internal.model { field, string_list }
import hashish.internal.roomplugins
import hashish.internal.toolsearch

// Descriptions are fixed host text. Results contain only currently
// callable documentation tools and never authorize a later invocation.
pub fn docs_search(offer roomplugins.ToolOffer, source roomplugins.GuideSource, query string,
	limit int, active roomplugins.GuideLive) ![]string {
	mut catalog := []toolsearch.Tool{}
	mut bindings := map[string]string{}
	for name in offer.tools() {
		description := match name {
			roomplugins.docs_list { 'List Vroom and Pi Roam documentation, plugin guides, summaries and instructions on how to build a plugin.' }
			roomplugins.docs_read { 'Read a document, section, part or outline by its ID.' }
			else { continue }
		}
		_, binding := offer.docs_bound(source,name,active)!
		bindings[name] = binding
		catalog << toolsearch.Tool{name:name,description:description,deferred:true}
	}
	if catalog.len == 0 { return []string{} }
	hits := toolsearch.search(catalog,query,limit)!.as_map()
	for name, expected in bindings {
		_, current := offer.docs_bound(source,name,active)!
		if expected != current { return error('Documentation access changed') }
	}
	return string_list(field(hits,'details').as_map(),'loaded')
}
