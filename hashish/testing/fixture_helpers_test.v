module testing

import context
import hashish.internal.model { field, str_field }
import json2

struct MeterFixture {}

fn helpers_reference() !map[string]json2.Any {
	text := $embed_file('@VMODROOT/hashish/testing/testdata/pi-helpers.json').to_string()
	data := model.parse_json(text)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return data
}

fn test_typed_ids_include_durable_root_and_machine_folders() ! {
	pi := helpers_reference()!
	ids := test_ids()
	literal := field(pi, 'literals').as_map()
	assert literal.len == 16 && field(pi, 'run').as_array().len == 4
	assert json2.encode(ids.workspace('case:workspace')) == json2.encode(field(literal, 'workspace'))
	assert json2.encode(ids.session('case:session')) == json2.encode(field(literal, 'session'))
	assert json2.encode(ids.thing('case:thing')) == json2.encode(field(literal, 'thing'))
	assert json2.encode(ids.person('case:person')) == json2.encode(field(literal, 'person'))
	assert json2.encode(ids.group('case:group')) == json2.encode(field(literal, 'group'))
	assert json2.encode(ids.kind('case:kind')) == json2.encode(field(literal, 'kind'))
	assert json2.encode(ids.epoch_ms(1721469965010)) == json2.encode(field(literal, 'epochMs'))
	assert json2.encode(ids.view('case:view')) == json2.encode(field(literal, 'view'))
	assert json2.encode(ids.modal_route('case:modalRoute')) == json2.encode(field(literal, 'modalRoute'))
	assert json2.encode(ids.conversation('case:conversation')) == json2.encode(field(literal, 'conversation'))
	assert json2.encode(ids.entry(4)) == json2.encode(field(literal, 'entry'))
	assert json2.encode(ids.model('case:model')) == json2.encode(field(literal, 'model'))
	assert json2.encode(ids.plugin('case:plugin')) == json2.encode(field(literal, 'plugin'))
	assert json2.encode(ids.plugin_path('case:pluginPath')) == json2.encode(field(literal, 'pluginPath'))
	assert json2.encode(ids.sign_in('case:signIn')) == json2.encode(field(literal, 'signIn'))
	assert json2.encode(ids.folder('/home/dev/')!) == json2.encode(field(literal, 'folder'))
	assert root_conversation.value == str_field(pi, 'root')
	assert ids.session('s').workspace() == ids.workspace('s')
	meter := ids.thing_as[MeterFixture]('m')
	assert meter.thing() == ids.thing('m')
	assert json2.encode(meter) == '"m"'
	row := ThingIdentity{meter.thing(), ids.kind('test.meter'), ids.kind('test.gauge')}
	assert id_of(ids.kind('test.meter'), row) or { return error('missing id') } ==  ids.thing('m')
	assert id_of(ids.kind('test.gauge'), row) or { return error('missing id') } ==  ids.thing('m')
	assert id_of(ids.kind('test.note'), row) == none
	assert id_of(ids.kind('test.gauge'), ThingIdentity{}) == none
	folders := field(pi, 'folders').as_array()
	assert folders.len == 25
	for entry in folders {
		path := str_field(entry.as_map(), 'path')
		expected := str_field(entry.as_map(), 'expected')
		if got := ids.folder(path) {
			assert got.value == expected && expected != '', path
		} else { assert expected == '', path }
	}
	assert ids.folder('/' + '🛠'.repeat(4095))!.value.runes().len == 4096
	assert ids.folder('/' + 'x'.repeat(4097) + '/..')!.value == '/'
	if _ := ids.folder('/' + '🛠'.repeat(4096)) { assert false }
	if _ := ids.folder('relative/w') { assert false } else { assert err.msg().contains('no full path') }
}

fn test_public_testing_target_path_uses_the_live_page_codec() ! {
	ids := test_ids()
	entries := field(helpers_reference()!, 'entries').as_array()
	assert entries.len == 108
	for entry in entries {
		s := entry.as_map()
		to := field(s, 'target').as_map()
		face := field(s, 'face').as_map()
		ident := str_field(to, 'id')
		app := str_field(face, 'from')
		view := str_field(face, 'id')
		point := match str_field(to, 'kind') {
			'workspace' { PageTarget(ids.workspace(str_field(to, 'workspace'))) }
			'thing' { PageTarget(ids.thing(ident)) }
			'person' { PageTarget(ids.person(ident)) }
			'group' { PageTarget(ids.group(ident)) }
			else { return error('Unknown target') }
		}
		path := model.string_list(s, 'path').map(ids.workspace(it))
		expected := str_field(s, 'address')
		got := target_path(path, point,
			face: str_field(face, 'kind')
			view: if view == '' { none } else { ids.view(view) }
			from: if app == '' { none } else { ids.view(app) }
			piece: model.string_list(s, 'piece')
		) or { return error('Refused ' + expected) }
		assert got == expected
	}
	path := [ids.workspace('pi')]
	assert target_path(path, ids.thing('plan'))! == '/w/pi/t/plan'
	if _ := target_path(path, ids.workspace('other')) { assert false }
	if _ := target_path(path, ids.thing('..')) { assert false }
	if _ := target_path(path, ids.thing('id'), piece: ['.']) { assert false }
	if _ := target_path(path, ids.person('ann'), face: 'view', view: ids.view('x&admin=1')) { assert false }
}

fn test_pi_options_absent_layers_and_config_file_conflicts() ! {
	pi := helpers_reference()!
	rows := field(pi, 'options').as_array()
	assert rows.len == 5
	for entry in rows {
		q := entry.as_map()
		mut env := map[string]string{}
		for key, value in field(q, 'env').as_map() { env[key] = value.str() }
		opt := browser_options(env)
		assert opt.skip == str_field(q, 'skip')
		assert opt.shots == str_field(q, 'shots')
		assert desktop == json2.decode[Viewport](model.encode(field(q, 'desktop')))!
		assert phone == json2.decode[Viewport](model.encode(field(q, 'phone')))!
	}
	cfg := stand_in_config()
	settings := field(pi, 'settings').as_map()
	assert json2.encode(cfg.pi_config()) == json2.encode(field(settings, 'pi'))
	assert json2.encode(cfg.check()) == json2.encode(field(settings, 'checked'))
	assert json2.encode(cfg.reports()) == json2.encode(field(settings, 'reports'))
	for i, keep in field(settings, 'kept').as_array() { assert cfg.report(i) == keep.bool() }
	mut attachment := cfg.attach('rules.json')
	assert json2.encode(attachment.value()!) == json2.encode(field(settings, 'attached'))
	attachment.detach()
	attachment.detach()
	if _ := attachment.value() { assert false }
	rules := Item{key:'rules.json', reference:'rules'}
	base := Item{key:'base.json', reference:'base'}
	server := test_server(Options{plugins:[
		Plugin{name:'one', declarations:[Declaration{kind:.config_files, items:[rules, base]}]},
		Plugin{name:'two', declarations:[Declaration{kind:.config_files, items:[rules]}]},
	]})!
	defer { server.close() or {} }
	registry := server.serve_config_files()!
	assert json2.encode(registry.entries.map([it.item.key, it.owner.plugin])) == model.encode(field(settings, 'rows'))
	assert json2.encode(registry.conflicts.map(it.plugins)) == model.encode(field(settings, 'conflicts'))
	server.stop()!
	if _ := server.serve_config_files() { assert false }
}

fn test_refusals_match_only_structured_errors_and_expected_keys() ! {
	cases := field(helpers_reference()!, 'denials').as_array()
	assert cases.len == 9
	for entry in cases {
		row := entry.as_map()
		got := field(row, 'actual')
		wanted := field(row, 'wanted')
		mut ok := true
		expect_refused(fn [row, got] () ! {
			if field(row, 'success').bool() { return }
			if !field(row, 'typed').bool() { return error(str_field(row, 'code')) }
			return PluginRefusal{
				reason: str_field(row, 'code')
				message_key: if got is string { got.str() } else { none }
			}
		}, key: if wanted is string { wanted.str() } else { none }) or { ok = false }
		assert ok == field(row, 'ok').bool(), model.encode(entry)
	}
	host := test_server(Options{})!
	defer { host.close() or {} }
	bindings := host.command_keys('', fn (_ Actor) KeyPermission { return KeyPermission{} })!
	local := host.loopback(ListenerOptions{objects:bindings})!
	person := local.client('person', 'anna')!
	defer { person.close() }
	expect_refused(fn [person] () ! { person.command_keys()! })!
}

fn test_kind_part_sorts_names_calls_once_filters_text_and_drops_cancelled_output() ! {
	cases := field(helpers_reference()!, 'parts').as_array()
	assert cases.len == 4
	mut ctx := context.background()
	for entry in cases {
		row := entry.as_map()
		mut tools := []Tool{}
		for i, output in field(row, 'outputs').as_array() {
			tools << Tool{
				name: if i == 2 { 'alpha' } else { 'review' }
				accept: fn (_ json2.Any) bool { return true }
				execute: fn [output] (_ string, _ json2.Any) !json2.Any {
					return {'output': output}
				}
			}
		}
		assert tool_names(tools) == model.string_list(row,'names')
		actual := run_tool(tools, 'review', map[string]json2.Any{}, ctx) or { err.msg() }
		assert actual == str_field(row,'result')
	}
	current, cancel := context.with_cancel(mut ctx)
	calls := chan bool{cap: 2}
	tool := Tool{
		name:'read'
		accept: fn (input json2.Any) bool { return input.as_map().len == 0 }
		execute: fn [calls,cancel] (_ string, _ json2.Any) !json2.Any {
			calls <- true
			cancel()
			return {'text':json2.Any('withheld')}
		}
	}
	if _ := run_tool([tool],'read',{'anything':json2.Any(true)},current) { assert false }
	assert calls.len == 0
	if _ := run_tool([tool],'read',map[string]json2.Any{},current) { assert false }
	if _ := run_tool([tool],'read',map[string]json2.Any{},current) { assert false }
	assert calls.len == 1
}
