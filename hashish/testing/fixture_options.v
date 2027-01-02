module testing

// Pi src/api/v1/testing/{browser,test-config,plugin-facet}.ts
// (MIT, docs/vroom/PI-LICENSE). Options describe a test. They never
// execute an environment-supplied program or open the screenshot folder.
import json2
import os

pub const desktop = Viewport{}
pub const phone = Viewport{width: 390, height: 844, phone: true}

pub struct BrowserOptions {
pub:
	skip  string
	shots string
}

pub fn browser_options(env map[string]string) BrowserOptions {
	return BrowserOptions{
		skip: if env['PI_ROAM_BROWSER_TESTS'] != '1' {
			'browser tests run only when asked (PI_ROAM_BROWSER_TESTS=1)'
		} else if 'CHROMIUM_BIN' !in env {
			'no CHROMIUM_BIN'
		} else { '' }
		shots: env['PI_ROAM_SHOTS'] or { '/tmp/pi-roam-shots/' }
	}
}

pub fn browser_defaults() BrowserOptions {
	mut env := map[string]string{}
	for name in ['PI_ROAM_BROWSER_TESTS', 'CHROMIUM_BIN', 'PI_ROAM_SHOTS'] {
		if value := os.getenv_opt(name) { env[name] = value }
	}
	return browser_options(env)
}

// Resolve only declared members of the current built-in inventory. The
// name returned is the loader's logical folder, never a path to execute.
pub fn (l FacetLoader) built_in_plugin(name string) !string {
	if !repository_name(name) { return error(unavailable) }
	selection := l.builtins([]string{})!
	if name !in selection.folders { return error(unavailable) }
	return name
}

pub fn (h Host) serve_config_files() !View {
	if h.runtime.kind != 'server' { return error(unavailable) }
	return h.registry(.config_files)!
}

pub struct ConfigAttachment {
	state json2.Any
mut:
	closed bool
}

pub fn (cfg Config) attach(name string) ConfigAttachment {
	return ConfigAttachment{state: cfg.state(name)}
}

pub fn (entry ConfigAttachment) value() !json2.Any {
	if entry.closed { return error(unavailable) }
	return json2.decode[json2.Any](json2.encode(entry.state), strict: true)!
}

pub fn (mut entry ConfigAttachment) detach() {
	entry.closed = true
}

pub fn (cfg Config) report(generation int) bool {
	return cfg.current(generation)
}

pub fn (_ Config) check() json2.Any {
	return {'checked': json2.Any(true), 'files': []json2.Any{}}
}

pub fn (_ Config) reports() []json2.Any {
	return []
}

pub fn (cfg Config) pi_config() json2.Any {
	return cfg.state('pi.json')
}
