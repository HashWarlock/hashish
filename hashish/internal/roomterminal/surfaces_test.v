module roomterminal

import hashish.internal.chord
import json2
import math
import os
import time
import hashish.internal.model { encode }

struct ValueTrace {
	locale  string
	numbers []string
	dates   []string
	times   []string
}

struct MessageTrace {
	locale    string
	preferred string
	override  bool
	data      map[string]json2.Any
	text      string
	reports   []chord.MessageReport
}

struct ThemeTrace {
	id        string
	variables map[string]string
	sgr       string
}

struct ReloadTrace {
	revision i64
	applying bool
}

struct SurfaceTrace {
	revision string
	numbers  []string
	stamps   []i64
	format   []ValueTrace
	messages []MessageTrace
	themes   []ThemeTrace
	reloads  []ReloadTrace
	watched  []int
}

fn surface_trace() !SurfaceTrace {
	raw := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/pi-surfaces.json').to_string()
	trace := json2.decode[SurfaceTrace](raw, strict: true)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return trace
}

fn test_native_surface_formatters_match_chord() ! {
	trace := surface_trace()!
	assert trace.format.len == 13 && trace.numbers.len == 13 && trace.stamps.len == 28
	for row in trace.format {
		for i, value in trace.numbers {
			assert chord.format_number(row.locale, value.f64())! == row.numbers[i], '${row.locale} ${value}'
		}
		for i, ms in trace.stamps {
			assert chord.format_date(row.locale, ms)! == row.dates[i], '${row.locale} ${ms}'
			assert chord.format_time(row.locale, ms)! == row.times[i], '${row.locale} ${ms}'
		}
	}
	for value in [math.nan(), math.inf(1), 9007199254740992.0] {
		if _ := chord.format_number('en', value) {
			assert false
		}
	}
	for value in [i64(-30610224000001), 253402300800000] {
		if _ := chord.format_date('en', value) {
			assert false
		}
		if _ := chord.format_time('en', value) {
			assert false
		}
	}
	if _ := chord.format_number('xx', 42) {
		assert false
	}
}

fn test_surface_decimal_boundaries_and_tag_validation() ! {
	assert chord.format_number('EN-us', -0.0004999999999999999)! == '-0'
	assert chord.format_number('en-US', -0.0005)! == '-0.001'
	assert chord.format_number('de-de', 1234.9995)! == '1.235'
	assert chord.format_number('en-IN', 1234567.5)! == '12,34,567.5'
	assert chord.format_number('en', 9007199254740991.0)! == '9,007,199,254,740,991'
	assert chord.format_number('es', 9999.9995)! == '10.000'
	for tag in ['en US', 'de-DE-', 'en-GB-x', 'fr-CA', 'en-US'.repeat(64)] {
		if _ := chord.format_number(tag, 7) {
			assert false
		}
	}
}

fn us_checks(lang string, params []json2.Any) !string {
	return chord.format_number(lang, params[0].f64())! + ' checks'
}

fn de_checks(lang string, params []json2.Any) !string {
	return chord.format_number(lang, params[0].f64())! + ' Tests'
}

fn brand_checks(lang string, params []json2.Any) !string {
	return 'Tests ' + chord.format_number(lang, params[0].f64())!
}

fn failed_title(_ string, _ []json2.Any) !string {
	return error('Private diagnostic')
}

fn test_native_surface_functions_match_chord() ! {
	trace := surface_trace()!
	assert trace.messages.len == 60
	mut items := [
		chord.LocalCatalog{
			plugin:    'app'
			namespace: 'billing'
			locale:    'en'
			messages:  {
				'extra': 'Original'
			}
			functions: {
				'checks': chord.MessageFunction(us_checks)
				'notice': fn (_ string, args []json2.Any) !string {
					return 'Ready, ' + args[0].str()
				}
				'broken': failed_title
			}
		},
		chord.LocalCatalog{
			plugin:    'app'
			namespace: 'billing'
			locale:    'de'
			functions: {
				'checks': chord.MessageFunction(de_checks)
				'notice': fn (_ string, args []json2.Any) !string {
					return args[0].str() + ' ist bereit'
				}
				'broken': failed_title
			}
		},
	]
	original := chord.local_messages(items)!
	items << chord.LocalCatalog{
		plugin:    'brand'
		namespace: 'billing'
		locale:    'de'
		patch:     true
		override:  true
		functions: {
			'checks': chord.MessageFunction(brand_checks)
			'notice': failed_title
		}
	}
	updated := chord.local_messages(items)!
	for row in trace.messages {
		index := if row.override { updated } else { original }
		lang := chord.create_language(row.locale, index, [row.preferred])!
		actual := lang.render_data('', row.data)
		assert actual.text == row.text, '${row.locale} ${row.data}'
		assert actual.reports == row.reports
	}
}

const surface_room = '3b385249-9a25-411b-bd4d-2bfa341756bc'
const surface_viewer = 'sha256:' + 'a'.repeat(64)
const surface_build = 'sha256:' + 'b'.repeat(64)

struct SurfaceProbe {
mut:
	revoke string
	frames []SurfaceFrame
	edges  []ReloadTrace
	calls  int
}

fn surface_host(mut log SurfaceProbe) !Surfaces {
	return new_surfaces(surface_viewer, 'billing', surface_room, fn [mut log] (who string, product string, room string, plugin string, build string) bool {
		assert who == surface_viewer && product == 'billing' && room == surface_room
		if plugin == '' { return build == '' && log.revoke != 'viewer' }
		return plugin in ['app', 'brand'] && build == surface_build && log.revoke != plugin
	})!
}

fn surface_app() !SurfacePack {
	mut pack := SurfacePack{ plugin: 'app', build: surface_build }
	pack.catalog('billing', 'en', false, false, {}, {
		'checks': us_checks
	})!
	pack.catalog('billing', 'de', false, false, {}, {
		'checks': de_checks
	})!
	return pack
}

fn surface_brand() !SurfacePack {
	mut pack := SurfacePack{ plugin: 'brand', build: surface_build }
	pack.catalog('billing', 'de', true, true, {}, {
		'checks': brand_checks
	})!
	mut palette := {
		'accent': '#d6a726'
	}
	pack.theme('ocean', 'ocean', 'dark', {
		'accent': '#00aaaa'
	}, {}, {})!
	pack.theme('gold', 'gold', 'dark', palette, {
		'accent': '#ffaa11'
	}, {
		'accent': '220'
	})!
	palette['accent'] = '#ffffff'
	return pack
}

fn surface_count(n int) map[string]json2.Any {
	return {
		'namespace': json2.Any('billing')
		'key':       'checks'
		'params':    [json2.Any(n)]
	}
}

fn check_theme(frame SurfaceFrame, expected ThemeTrace) {
	assert frame.theme == expected.id
	assert frame.variables == expected.variables
	assert frame.terminal == '\x1b[' + expected.sgr + 'm' + frame.text + '\x1b[39m'
}

fn test_open_views_follow_live_catalog_overrides_and_theme_withdrawal() ! {
	trace := surface_trace()!
	assert trace.themes.len == 6
	mut log := &SurfaceProbe{}
	host := surface_host(mut log)!
	defer { host.close() }
	app := surface_app()!
	brand := surface_brand()!
	host.reload([app])!
	client := host.mount(SurfaceSettings{ locale: 'de' }, surface_count(1234), fn [mut log] (f SurfaceFrame) ! {
		log.frames << f
	})!
	other := host.mount(SurfaceSettings{ locale: 'en', palette256: true }, surface_count(1234), fn (_ SurfaceFrame) ! {})!
	assert log.frames[0].text == '1.234 Tests'
	assert log.frames[0].themes.len == 0 && log.frames[0].locales == ['de', 'en']
	check_theme(log.frames[0], trace.themes[0])
	host.reload([brand, app])!
	assert log.frames[1].themes == ['ocean', 'gold'] && log.frames[1].text == 'Tests 1.234'
	check_theme(log.frames[1], trace.themes[1])
	client.choose(SurfaceSettings{ locale: 'de', dark: 'gold' })!
	check_theme(log.frames[2], trace.themes[2])
	client.choose(SurfaceSettings{ locale: 'de', mode: 'light', dark: 'gold' })!
	check_theme(log.frames[3], trace.themes[3])
	assert log.frames[3].themes.len == 0
	client.choose(SurfaceSettings{ locale: 'de', dark: 'gold' })!
	assert other.hold()!.read()!.theme == 'ocean' && other.hold()!.read()!.text == '1,234 checks'
	assert other.hold()!.read()!.terminal.starts_with('\x1b[38;5;')
	mut reduced := SurfacePack{ plugin: 'brand', build: surface_build }
	reduced.theme('ocean', 'ocean', 'dark', {
		'accent': '#00aaaa'
	}, {}, {})!
	host.reload([app, reduced])!
	check_theme(log.frames[5], trace.themes[4])
	assert log.frames[5].text == '1.234 Tests'
	host.reload([app])!
	check_theme(log.frames[6], trace.themes[5])
	host.reload([brand, app])!
	assert log.frames[7].theme == 'gold' && log.frames[7].text == 'Tests 1.234'
	assert other.hold()!.read()!.theme == 'ocean'
	host.reload([app, brand])!
	assert log.frames.len == 8
	client.unmount()
	other.unmount()
	assert host.state.views.len == 0
}

fn test_reloads_release_references_and_observers_including_failure() ! {
	trace := surface_trace()!
	mut log := &SurfaceProbe{}
	host := surface_host(mut log)!
	log.edges << ReloadTrace{host.state.revision, host.state.applying}
	app := surface_app()!
	sub := host.on_reload(fn [mut log, host] (rev i64, applying bool) {
		log.edges << ReloadTrace{rev, applying}
		if _ := host.on_reload(fn (_ i64, _ bool) {}) {
			assert false
		}
	})!
	view := host.mount(SurfaceSettings{}, surface_count(1), fn [mut log] (frame SurfaceFrame) ! {
		log.frames << frame
	})!
	empty := view.hold()!
	host.reload([app])!
	if _ := empty.read() {
		assert false
	}
	saved := view.hold()!
	assert saved.read()!.text == '1 checks'
	if _ := host.reload([app, app]) {
		assert false
	}
	assert !host.state.applying
	if _ := saved.read() {
		assert false
	}
	actual := view.hold()!
	assert actual.read()!.text == '1 checks'
	sub.stop()
	sub.stop()
	host.reload([app])!
	assert log.edges == trace.reloads && host.state.listeners.len == 0
	assert log.frames.len == 2
	if _ := actual.read() {
		assert false
	}
	held := view.hold()!
	host.on_reload(fn (_ i64, _ bool) {})!
	host.close()
	host.close()
	if _ := held.read() {
		assert false
	}
	if _ := host.reload([app]) {
		assert false
	}
	assert host.state.views.len == 0 && host.state.listeners.len == 0
	assert host.state.assets.bindings.len == 0 && host.state.assets.messages.locales.len == 0
}

fn test_watched_value_changes_and_detach_match_chord() ! {
	trace := surface_trace()!
	mut log := &SurfaceProbe{}
	host := surface_host(mut log)!
	defer { host.close() }
	app := surface_app()!
	host.reload([app])!
	view := host.mount(SurfaceSettings{ locale: 'en' }, surface_count(1), fn [mut log] (frame SurfaceFrame) ! {
		log.frames << frame
	})!
	held := view.hold()!
	for n in [1, 2, 2, 3] { view.set(surface_count(n))! }
	assert held.read()!.text == '3 checks'
	view.unmount()
	view.unmount()
	if _ := view.set(surface_count(4)) {
		assert false
	}
	if _ := held.read() {
		assert false
	}
	host.reload([app, surface_brand()!])!
	assert log.frames.map(it.text.all_before(' ').int()) == trace.watched
}

fn test_rejection_keeps_installed_assets_and_never_calls_unapproved_code() ! {
	mut log := &SurfaceProbe{}
	host := surface_host(mut log)!
	defer { host.close() }
	app := surface_app()!
	host.reload([app])!
	mut alt := SurfacePack{ plugin: 'brand', build: 'sha256:' + 'c'.repeat(64) }
	alt.catalog('billing', 'de', true, true, {}, {
		'checks': fn [mut log] (_ string, _ []json2.Any) !string {
			log.calls++
			return 'unapproved'
		}
	})!
	client := host.mount(SurfaceSettings{ locale: 'de' }, surface_count(1), fn [mut log] (frame SurfaceFrame) ! {
		log.frames << frame
	})!
	old := client.hold()!
	if _ := host.reload([app, alt]) {
		assert false
	}
	if _ := old.read() {
		assert false
	}
	assert client.hold()!.read()!.text == '1 Tests' && log.frames.len == 1 && log.calls == 0
	log.revoke = 'brand'
	if _ := host.reload([app, surface_brand()!]) {
		assert false
	}
	client.set(surface_count(2))!
	assert log.frames.last().text == '2 Tests'
	log.revoke = ''
	host.reload([app, surface_brand()!])!
	held := client.hold()!
	assert held.read()!.text == 'Tests 2'
	log.revoke = 'brand'
	if _ := held.read() {
		assert false
	}
	log.revoke = ''
	if _ := client.set(surface_count(3)) {
		assert false
	}
	assert host.state.closed && host.state.views.len == 0
}

fn test_access_is_rechecked_between_native_callbacks_and_display() ! {
	for loss in ['app', 'viewer'] {
		mut log := &SurfaceProbe{}
		host := surface_host(mut log)!
		mut app := SurfacePack{ plugin: 'app', build: surface_build }
		app.catalog('billing', 'en', false, false, {}, {
			'checks': fn [mut log, loss] (_ string, _ []json2.Any) !string {
				log.calls++
				log.revoke = loss
				return 'Private result'
			}
		})!
		host.reload([app])!
		if _ := host.mount(SurfaceSettings{}, surface_count(5), fn [mut log] (frame SurfaceFrame) ! {
			log.frames << frame
		}) {
			assert false
		}
		assert log.calls == 1 && log.frames.len == 0 && host.state.closed
	}
}

fn test_unsubscribing_and_closing_inside_callbacks_cancel_pending_delivery() ! {
	mut log := &SurfaceProbe{}
	host := surface_host(mut log)!
	app := surface_app()!
	host.reload([app])!
	first := host.mount(SurfaceSettings{}, surface_count(1), fn [host] (frame SurfaceFrame) ! {
		if frame.theme == 'ocean' { host.close() }
	})!
	second := host.mount(SurfaceSettings{}, surface_count(2), fn [mut log] (frame SurfaceFrame) ! {
		log.frames << frame
	})!
	if _ := host.reload([app, surface_brand()!]) {
		assert false
	}
	if _ := first.hold() {
		assert false
	}
	if _ := second.hold() {
		assert false
	}
	assert log.frames.len == 1 && host.state.closed
}

fn test_a_failed_draw_releases_only_that_view() ! {
	mut log := &SurfaceProbe{}
	host := surface_host(mut log)!
	defer { host.close() }
	first := host.mount(SurfaceSettings{}, surface_count(1), fn (frame SurfaceFrame) ! {
		if frame.text != 'checks' { return error('Private detail') }
	})!
	last := host.mount(SurfaceSettings{}, surface_count(2), fn [mut log] (frame SurfaceFrame) ! {
		log.frames << frame
	})!
	host.reload([surface_app()!])!
	if _ := first.hold() {
		assert false
	}
	assert last.hold()!.read()!.text == '2 checks'
	assert log.frames.len == 2 && host.state.views.len == 1
}

fn test_closed_message_shape_and_filtered_terminal_text() ! {
	mut log := &SurfaceProbe{}
	host := surface_host(mut log)!
	defer { host.close() }
	mut pack := SurfacePack{ plugin: 'app', build: surface_build }
	pack.catalog('billing', 'en', false, false, {}, {
		'checks': fn [mut log] (_ string, args []json2.Any) !string {
			log.calls++
			return '\x1b]52;c;Zm9v\x07A\x1b[31m\nB\u202e' + args.len.str()
		}
	})!
	host.reload([pack])!
	mut params := [json2.Any('ok'), json2.Any(true), json2.Any(1), json2.Any(json2.Null{})]
	mut data := surface_count(1)
	data['params'] = params
	view := host.mount(SurfaceSettings{}, data, fn [mut log] (frame SurfaceFrame) ! {
		log.frames << frame
	})!
	params << json2.Any('later')
	data['key'] = 'mutated'
	host.reload([pack])!
	assert log.frames.len == 1 && log.frames[0].text == 'A B4'
	assert log.frames[0].terminal == '\x1b[38;2;76;154;255mA B4\x1b[39m'
	for invalid in ['[]', '{}', '[1]'] {
		mut message := surface_count(1)
		message['params'] = [json2.decode[json2.Any](invalid)!]
		if _ := view.set(message) {
			assert false
		}
	}
	mut bad := surface_count(2)
	bad['params'] = []json2.Any{len: 33, init: json2.Any(1)}
	assert bad['params']!.as_array().len == 33
	assert !chord.valid_message_data(bad)
	if _ := view.set(bad) {
		assert false
	}
	bad['params'] = [json2.Any('x'.repeat(4097))]
	if _ := view.set(bad) {
		assert false
	}
	bad['params'] = [json2.Any(math.inf(1))]
	if _ := view.set(bad) {
		assert false
	}
	bad['params'] = []json2.Any{}
	bad['key'] = 'a'.repeat(257)
	if _ := view.set(bad) {
		assert false
	}
	bad['key'] = 'checks'
	bad['code'] = 'injected'
	if _ := view.set(bad) {
		assert false
	}
	assert log.calls == 2 && log.frames.len == 1
}

fn test_invalid_registry_and_host_inputs() ! {
	mut log := &SurfaceProbe{}
	host := surface_host(mut log)!
	defer { host.close() }
	mut pack := SurfacePack{ plugin: 'app', build: surface_build }
	for invalid in ['url(https://invalid.test)', 'red', '#0x0000', '#rrggbb', '\x1b[1m'] {
		if _ := pack.theme('x', 'X', 'dark', {}, {
			'accent': invalid
		}, {}) {
			assert false
		}
	}
	if _ := pack.theme('x', 'X', 'dark', {}, {}, {
		'accent': '256'
	}) {
		assert false
	}
	if _ := pack.theme('x', 'X', 'auto', {}, {}, {}) {
		assert false
	}
	if _ := pack.theme('x', 'X\x1b[1m', 'light', {}, {}, {}) {
		assert false
	}
	pack.catalog('billing', 'en', false, false, {
		'checks': 'text'
	}, {
		'checks': us_checks
	})!
	if _ := host.reload([pack]) {
		assert false
	}
	mut duplicate := surface_app()!
	duplicate.catalog('billing', 'EN', false, false, {
		'checks': 'second'
	}, {})!
	if _ := host.reload([duplicate]) {
		assert false
	}
	if _ := host.reload([]SurfacePack{len: 65}) {
		assert false
	}
	if _ := host.mount(SurfaceSettings{ mode: 'auto' }, surface_count(1), fn (_ SurfaceFrame) ! {}) {
		assert false
	}
	if _ := host.mount(SurfaceSettings{ locale: 'not a tag' }, surface_count(1), fn (_ SurfaceFrame) ! {}) {
		assert false
	}
	if _ := new_surfaces('plain', 'billing', surface_room, fn (_ string, _ string, _ string, _ string, _ string) bool {
		return true
	}) {
		assert false
	}
	if _ := new_surfaces(surface_viewer, 'billing', surface_room, fn (_ string, _ string, _ string, _ string, _ string) bool {
		return false
	}) {
		assert false
	}
	assert host.state.views.len == 0 && host.state.assets.bindings.len == 0
}

fn test_surface_listener_and_revision_limits() ! {
	mut log := &SurfaceProbe{}
	host := surface_host(mut log)!
	defer { host.close() }
	for _ in 0 .. 256 {
		host.on_reload(fn (_ i64, _ bool) {})!
	}
	if _ := host.on_reload(fn (_ i64, _ bool) {}) {
		assert false
	}
	if _ := host.mount(SurfaceSettings{}, surface_count(1), fn (_ SurfaceFrame) ! {}) {
		assert false
	}
	mut state := host.state
	state.revision = 9007199254740989
	host.reload([])!
	if _ := host.reload([]) {
		assert false
	}
	assert host.state.revision == 9007199254740991 && !host.state.applying
}

// One complete two-view session with real catalog composition, authorization,
// terminal filtering, a new value, withdrawal and release. No external I/O.
fn test_surface_benchmark() ! {
	if os.getenv('HASHISH_SURFACE_BENCH') != '1' { return }
	app := surface_app()!
	brand := surface_brand()!
	mut ns := []i64{cap: 100}
	for iteration in 0 .. 110 {
		mut log := &SurfaceProbe{}
		draw := fn [mut log] (frame SurfaceFrame) ! { log.frames << frame }
		timer := time.new_stopwatch()
		host := surface_host(mut log)!
		host.reload([app])!
		first := host.mount(SurfaceSettings{ locale: 'de', dark: 'gold' }, surface_count(1234), draw)!
		last := host.mount(SurfaceSettings{ locale: 'en' }, surface_count(1234), draw)!
		held := first.hold()!
		host.reload([brand, app])!
		first.set(surface_count(7890))!
		host.reload([app])!
		first.unmount()
		last.unmount()
		host.close()
		elapsed := timer.elapsed().nanoseconds()
		if _ := held.read() {
			assert false
		}
		assert log.frames.len == 7 && log.frames[4].text == 'Tests 7.890'
		assert log.frames[5].text == '7.890 Tests' && log.frames[6].theme == 'chord.dark'
		assert host.state.views.len == 0 && host.state.assets.bindings.len == 0
		if iteration >= 10 { ns << elapsed }
	}
	mut ordered := ns.clone()
	ordered.sort()
	println(encode(json2.Any({
		'reloads': json2.Any(3)
		'views':   2
		'draws':   7
		'warmup':  10
		'samples': ns.len
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   ordered[49]
		'p95Ns':   ordered[94]
		'p99Ns':   ordered[98]
	})))
}
