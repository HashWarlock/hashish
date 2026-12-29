module roommodels

// Pi model-tools/{worker,model-calls,agent-tools}.ts (MIT, docs/vroom/PI-LICENSE).
// The embedding host supplies an already authorized provider registry and
// execution backend. Caller JSON never supplies a URL, header or credential.
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, str_field }
import hashish.internal.roomplugins
import json2

const prefix = 'pi__model_tools__tools__'
const verbs = ['models', 'classify', 'generate_images', 'config', 'switch', 'make']
const switches = ['classifiers', 'images', 'manage']
const unavailable = 'unavailable'
const invalid = 'invalid model call'

pub struct Descriptor {
pub:
	model  string
	name   string
	kind   string @[json: 'type']
	input  []string
	output []string
}

pub struct Provider {
pub:
	provider      string
	name          string
	provider_name string @[json: 'providerName']
	models        []Descriptor
}

pub struct Request {
pub:
	id       string
	provider string
	model    string
	kind     string
	context  json2.Any
	options  map[string]string
	// The host must still hold this revision at dispatch.
	grant string
}

// A destination host resolves the place, verifies create authority there
// and inherits that place's switches when disabled is absent.
pub struct Make {
pub:
	id        string
	workspace string
	disabled  ?[]string
}

pub struct Made {
pub:
	thing   string
	applies string
}

pub struct Host {
pub:
	catalog fn () ![]Provider       @[required]
	grant   fn (string) string      @[required]
	call    fn (Request) !json2.Any @[required]
	make    ?fn (Make) !Made
	meter   ?fn (string, durable.Usage) !
	uploads string
}

pub struct Reply {
pub:
	value   json2.Any
	shown   json2.Any
	subject json2.Any
	usage   ?durable.Usage
}

@[noinit]
pub struct Worker {
	offer roomplugins.ToolOffer
	scope roomplugins.ToolScope
	host  Host
}

pub fn worker(offer roomplugins.ToolOffer, host Host) !Worker {
	return Worker{offer, offer.model_scope()!, host}
}

fn operation(name string) int {
	if !name.starts_with(prefix) { return 0 }
	return verbs.index(name[prefix.len..]) + 1
}

fn (w Worker) settings(name string) !roomplugins.ToolSettings {
	op := operation(name)
	if op == 0 || (op == 6 && w.host.make == none) { return error(unavailable) }
	if op >= 4 { return w.offer.model_management(name)! }
	return w.offer.check(name)!
}

fn (w Worker) held(name string) bool {
	w.settings(name) or { return false }
	return true
}

pub fn (w Worker) tools() []string {
	mut names := []string{}
	for verb in verbs {
		if w.held(prefix + verb) { names << prefix + verb }
	}
	names.sort()
	return names
}

fn answered(value json2.Any) Reply {
	return Reply{ value: value, shown: value, subject: map[string]json2.Any{} }
}

fn (w Worker) manage(name string, op int, id string, args map[string]json2.Any) !Reply {
	row := w.settings(name)!
	if op == 6 {
		create := w.host.make or { return error(unavailable) }
		mut disabled := ?[]string(none)
		if 'disabled' in args {
			off := model.string_list(args, 'disabled')
			disabled = switches.filter(it in off)
		} else if 'workspace' !in args {
			disabled = w.offer.model_management(prefix + 'config')!.disabled
		}
		made := create(Make{id, str_field(args, 'workspace'), disabled}) or { return error(unavailable) }
		if !label(made.thing) || made.applies !in ['in-effect', 'overridden', 'not-yet', 'elsewhere'] {
			return error(unavailable)
		}
		return answered({
			'thing':   json2.Any(made.thing)
			'applies': made.applies
		})
	}
	off := if op == 5 {
		w.offer.model_switch(str_field(args, 'tool'), field(args, 'on').bool())!.disabled
	} else {
		row.disabled
	}
	return answered({
		'disabled': json2.Any(model.strings_any(off))
	})
}

// A trusted caller supplies the operation id. Code mode supplies its stable
// durable intent id automatically. Never put raw image data in the log line.
pub fn (w Worker) execute(id string, name string, args json2.Any) !Reply {
	return w.invoke(id, name, args, '')!
}

fn (w Worker) invoke(id string, name string, args json2.Any, binding string) !Reply {
	op := operation(name)
	if !w.held(name) { return error(unavailable) }
	if !label(id) || !accepts(op, args, w.scope.thing) { return error(invalid) }
	a := args.as_map()
	if op >= 4 { return w.manage(name, op, id, a)! }
	if op == 3 && !w.machine() { return error('no-machine') }
	index := w.catalog()!
	if binding != '' && binding != index.binding { return error(unavailable) }
	if op == 1 {
		rows := w.list(index, str_field(a, 'type'), str_field(a, 'query'))!
		if !w.held(name) || !w.current(index) { return error(unavailable) }
		return answered(rows)
	}
	provider := str_field(a, 'provider')
	model_id := str_field(a, 'model')
	grant := index.grants[provider] or { return error(unavailable) }
	descriptor := index.rows[provider][model_id] or { return error(unavailable) }
	kind := if op == 2 { 'classifier' } else { 'image' }
	mut context := map[string]json2.Any{}
	mut options := map[string]string{}
	if op == 2 {
		context['state'] = field(a, 'state')
		context['questions'] = field(a, 'questions')
		if 'images' in a { context['images'] = field(a, 'images') }
	} else {
		context['input'] = field(a, 'input')
		for key in ['aspectRatio', 'size'] {
			if key in a { options[key] = str_field(a, key) }
		}
	}
	compatible := compatible_input(op, a, descriptor.input)
	dispatch := contracts.model_dispatch(op, w.held(name), w.host.grant(provider) == grant,
		descriptor.kind == kind, compatible, op != 3 || w.machine())
	if !dispatch {
		if descriptor.kind != kind && w.held(name) && w.host.grant(provider) == grant {
			return error('providers: ${model_id} of ${provider} is ${descriptor.kind}, not ${kind}')
		}
		return error(unavailable)
	}
	request := Request{id, provider, model_id, kind, context, options, grant}
	reply := w.host.call(request) or { return error(unavailable) }
	guard := fn [w, name, provider, grant] () bool {
		return w.held(name) && w.host.grant(provider) == grant
	}
	if !guard() || !durable.bounded_code_payload(reply) || reply !is map[string]json2.Any {
		return error(unavailable)
	}
	result := w.finish(request, a, reply.as_map(), dispatch, guard)!
	if !guard() { return error(unavailable) }
	if usage := result.usage {
		if meter := w.host.meter {
			meter(id, usage) or { return error(unavailable) }
			if !guard() { return error(unavailable) }
		}
	}
	return result
}
