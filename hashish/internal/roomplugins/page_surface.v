module roomplugins

// A trusted host owns one catalog per server and one root per signed-in
// view. The catalog stores references only. A loader resolves an approved
// digest to a reviewed implementation in the host's own registry.
import hashish.internal.contracts
import hashish.internal.model
import encoding.html

pub struct PageScript {
pub:
	plugin string
	digest string
}

pub struct PageBuild {
pub:
	plugin string
	digest string
	failed []string
}

pub type PageApproval = fn (PageScript) bool

pub struct PageSet {
mut:
	started bool
	current []PageScript
}

pub fn (s PageSet) scripts() []PageScript {
	return s.current.clone()
}

// Each call supplies the whole desired set. A broken rebuild keeps the
// previous artifact only with an explicit grant for that exact digest.
pub fn (mut s PageSet) publish(mut book PluginFailures, builds []PageBuild, approve PageApproval) !PublishedScripts {
	if builds.len > 256 { return error(report_denied) }
	mut by_name := map[string]PageScript{}
	for item in s.current { by_name[item.plugin] = item }
	mut seen := map[string]bool{}
	mut failed := []FailedPlugin{}
	mut next := []PageScript{}
	mut added := []string{}
	mut changed := []string{}
	mut removed := []string{}
	for build in builds {
		key := build.plugin
		broken := build.failed.len > 0
		if !failure_label(key) || key in seen || (broken && build.digest != '')
			|| (!broken && !model.valid_digest(build.digest)) {
			return error(report_denied)
		}
		seen[key] = true
		prior := key in by_name
		old := by_name[key]
		target := if broken { old } else { PageScript{key, build.digest} }
		if broken { failed << FailedPlugin{key, build.failed} }
		allowed := (!broken || prior) && approve(target)
		match contracts.failure_script(prior, true, broken, allowed, old == target) {
			1 { next << old }
			2 {
				next << target
				added << key
			}
			3 {
				next << target
				changed << key
			}
			4 { removed << key }
			else {}
		}
	}
	for old in s.current {
		if old.plugin !in seen { removed << old.plugin }
	}
	delta := PublishedScripts{added, changed, removed}
	if s.started {
		book.web_reported(failed, delta)!
	} else {
		book.web_started(added, failed)!
	}
	s.started = true
	s.current = next.clone()
	return delta
}

// Bind to the current person, product, page and registry revision in
// the host. A revoked or reissued grant requires opening a fresh root.
pub type PageGrant = fn (PageScript) i64

pub struct ComponentView {
pub:
	title string
	lines []string
}

pub struct PageComponent {
pub:
	mark     ?&contracts.GenerationMark
	controls ?PageControls
	view     fn () !ComponentView @[required]
	close    fn ()                @[required]
}

// Failed loads return a public explanation. Raw exception messages never
// pass through the native host implicitly.
pub struct ComponentLoad {
pub:
	component ?PageComponent
	failed    []string
}

pub type ComponentLoader = fn (PageScript) ComponentLoad

struct MountedComponent {
	script     PageScript
	requested  PageScript
	generation i64
	component  PageComponent
}

pub struct PageResult {
pub:
	markup   string
	failed   []FailedPlugin
	attempts []string
	parts    []PagePart
}

@[noinit]
pub struct PageRoot {
	grant PageGrant       @[required]
	load  ComponentLoader @[required]
mut:
	open      bool = true
	first     bool = true
	installed []MountedComponent
	offers    map[string]FormOffer
}

pub fn page_root(grant PageGrant, load ComponentLoader) PageRoot {
	return PageRoot{ grant: grant, load: load }
}

// For hosts which have a transport step after a render.
pub fn (root PageRoot) authorized() bool {
	if !root.open { return false }
	for item in root.installed {
		if root.grant(item.script) != item.generation || (item.script != item.requested && root.grant(item.requested) != item.generation) {
			return false
		}
	}
	return true
}

pub fn (mut root PageRoot) close() {
	if !root.open { return }
	root.open = false
	for kept in root.installed { kept.component.close() }
	root.installed.delete_many(0, root.installed.len)
	root.installed = []MountedComponent{}
	root.offers.clear()
}

// Plain-text output is encoded in V. A checked component cannot smuggle
// scripts, event handlers or a target URL into the browser template.
fn (view ComponentView) render(script PageScript) !string {
	if view.lines.len > 128 || view.title.len > 1024 { return error(report_denied) }
	mut parts := ['<section data-plugin="${html.escape(script.plugin)}"><h2>${html.escape(view.title)}</h2>']
	mut total := 0
	for line in view.lines {
		if !contracts.failure_budget(total, line.len, 16384) { return error(report_denied) }
		total += line.len
		parts << '<p>${html.escape(line)}</p>'
	}
	return parts.join('') + '</section>'
}

fn load_failure(key string, lines []string) FailedPlugin {
	mut text := lines.clone()
	if text.len == 0 { text << 'component unavailable' }
	text[0] = 'failed to load in a page: ' + text[0]
	item := FailedPlugin{key, text}
	check_failures([item]) or { return FailedPlugin{key, ['failed to load in a page: component unavailable']} }
	return item
}

// Synchronize a complete root before returning any markup. On initial
// mount only, retry an omitted plugin once as Chord's first snapshot
// arrives. Successful siblings remain mounted. Serialize calls per root.
pub fn (mut root PageRoot) refresh(set PageSet) !PageResult {
	if !root.open { return error(report_denied) }
	// Allocate once. An abandoned backing array can otherwise keep an
	// entire generation of callbacks reachable during a collection.
	mut next := []MountedComponent{cap: set.current.len}
	mut visible := []string{}
	mut parts := []PagePart{}
	mut errors := []FailedPlugin{}
	mut attempts := []string{}
	mut reused := map[string]bool{}
	for script in set.current {
		epoch := root.grant(script)
		if epoch <= 0 { continue }
		mut live := ?PageComponent(none)
		for entry in root.installed {
			if entry.script == script && entry.generation == epoch {
				reused[script.plugin] = true
				live = entry.component
				break
			}
		}
		mut n := 0
		for contracts.failure_attempt(root.open, root.grant(script) == epoch, live != none, root.first, n) {
			n++
			attempts << script.plugin
			result := root.load(script)
			if component := result.component {
				if result.failed.len > 0 || root.grant(script) != epoch {
					component.close()
					if result.failed.len > 0 {
						errors << load_failure(script.plugin, result.failed)
					}
					break
				}
				live = component
			} else {
				errors << load_failure(script.plugin, result.failed)
			}
		}
		mut actual := script
		// A published update can build but fail to initialize in this page.
		// Chord keeps the running component. Keep only an already mounted
		// instance and only while both exact grants still hold.
		if live == none && n > 0 && root.grant(script) == epoch {
			for entry in root.installed {
				if entry.script.plugin == script.plugin && entry.generation == epoch && root.grant(entry.script) == entry.generation {
					actual = entry.script
					live = entry.component
					reused[script.plugin] = true
					break
				}
			}
		}
		if component := live {
			if root.grant(actual) != epoch {
				component.close()
				continue
			}
			data := component.view() or {
				component.close()
				errors << load_failure(script.plugin, [])
				continue
			}
			html_text := data.render(actual) or {
				component.close()
				errors << load_failure(script.plugin, [])
				continue
			}
			if root.grant(actual) != epoch {
				component.close()
				continue
			}
			next << MountedComponent{actual, script, epoch, component}
			visible << html_text
			parts << PagePart{actual.plugin, ComponentView{data.title, data.lines.clone()}}
		}
	}
	for item in root.installed {
		if item.script.plugin !in reused { item.component.close() }
	}
	// Drop every retired slot, including its handler and lifetime marker.
	// clear() alone shortens the array without clearing its backing storage.
	root.installed.delete_many(0, root.installed.len)
	root.installed << next
	next.delete_many(0, next.len)
	root.first = false
	for item in root.installed {
		if root.grant(item.script) != item.generation || (item.script != item.requested && root.grant(item.requested) != item.generation) {
			root.close()
			return error(report_denied)
		}
	}
	return PageResult{visible.join(''), errors, attempts, parts}
}
