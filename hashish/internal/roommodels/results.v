module roommodels

import crypto.rand as csrand
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, str_field }
import hashish.internal.nativefs
import json2
import os

fn bounded(v json2.Any, max int) bool {
	match v {
		i8, i16, int, i32, i64, u8, u16, u32, u64, f32, f64 {
			return v.f64() >= 0 && v.f64() <= max
		}
		else { return false }
	}
}

fn answer_ok(question map[string]json2.Any, answer json2.Any) bool {
	if answer !is map[string]json2.Any { return false }
	kind := str_field(question, 'type')
	if str_field(answer, 'type') != kind { return false }
	if kind == 'bool' { return answer.len == 2 && bounded(field(answer, 'probability'), 1) }
	if !bounded(field(answer, 'confidence'), 1) { return false }
	criteria := field(question, 'criteria')
	if kind == 'score' {
		return answer.len == 3 && bounded(field(answer, 'score'), criteria.as_array().len - 1)
	}
	choice := field(answer, 'choice')
	probs := field(answer, 'probabilities')
	if answer.len != 4 || choice !is string || choice.str() !in criteria.as_map()
		|| probs !is map[string]json2.Any {
		return false
	}
	for key, value in probs.as_map() {
		if key !in criteria.as_map() || !bounded(value, 1) { return false }
	}
	return true
}

fn (w Worker) machine() bool {
	root := w.host.uploads
	if !os.is_abs_path(root) || root.contains('\x00') { return false }
	nativefs.check_service_dir(root) or { return false }
	path := os.join_path(root, w.scope.room)
	if os.is_link(path) { return false }
	if os.exists(path) { nativefs.check_service_dir(path) or { return false } }
	return true
}

fn extension(mime string) string {
	return match mime {
		'image/png' { '.png' }
		'image/jpeg' { '.jpg' }
		'image/webp' { '.webp' }
		'image/gif' { '.gif' }
		else { '.bin' }
	}
}

struct Picture {
	mime string
	data string
}

fn (w Worker) save(stem string, pictures []Picture, guard fn () bool) ![]json2.Any {
	mut random := []u8{len: 16}
	csrand.read(mut random) or { return error('not-written') }
	tag := random[..4].hex() + '-' + stem
	mut names := []string{}
	mut files := map[string]string{}
	mut images := []json2.Any{}
	for i, p in pictures {
		number := if i == 0 { '' } else { '-' + (i + 1).str() }
		name := tag + number + extension(p.mime)
		files[name] = p.data
		names << name
		images << json2.Any({
			'path':     json2.Any(os.join_path(w.host.uploads, w.scope.room, name))
			'mimeType': p.mime
		})
	}
	nativefs.publish_uploads(w.host.uploads, '.images-' + random.hex(), w.scope.room, names, files,
		guard) or { return error('not-written') }
	return images
}

// Project only public fields, even when the provider adds headers, token
// metadata or private storage handles. Validate every block before writing.
fn (w Worker) finish(request Request, a map[string]json2.Any, raw map[string]json2.Any, dispatch bool,
	guard fn () bool) !Reply {
	stop := str_field(raw, 'stopReason')
	if stop !in ['stop', 'error', 'aborted'] { return error(unavailable) }
	mut value := {
		'provider':   json2.Any(request.provider)
		'model':      json2.Any(request.model)
		'stopReason': json2.Any(stop)
	}
	if 'errorMessage' in raw {
		if field(raw, 'errorMessage') !is string { return error(unavailable) }
		value['errorMessage'] = field(raw, 'errorMessage')
	}
	mut usage := ?durable.Usage(none)
	if 'usage' in raw {
		report := field(raw, 'usage')
		if report !is map[string]json2.Any { return error(unavailable) }
		usage = durable.pi_usage(report) or { return error(unavailable) }
	}
	if request.kind == 'classifier' {
		answers := field(raw, 'answers')
		questions := field(a, 'questions').as_map()
		if answers !is map[string]json2.Any || (stop == 'stop' && answers.as_map().len != questions.len) {
			return error(unavailable)
		}
		for key, answer in answers.as_map() {
			if key !in questions || !answer_ok(field(questions, key).as_map(), answer) {
				return error(unavailable)
			}
		}
		value['answers'] = answers
		return Reply{value, value, map[string]json2.Any{}, usage}
	}
	output := field(raw, 'output')
	if output !is []json2.Any || output.as_array().len > 32 { return error(unavailable) }
	mut blocks := []json2.Any{}
	mut display := []json2.Any{}
	mut pictures := []Picture{}
	for part in output.as_array() {
		if part !is map[string]json2.Any { return error(unavailable) }
		kind := str_field(part, 'type')
		if kind == 'text' && field(part, 'text') is string {
			block := json2.Any({
				'type': json2.Any(kind)
				'text': field(part, 'text')
			})
			blocks << block
			display << block
		} else if kind == 'image' {
			mime := str_field(part, 'mimeType')
			data := picture(part) or { return error(unavailable) }
			pictures << Picture{mime, data.bytestr()}
			blocks << json2.Any({
				'type':     json2.Any(kind)
				'mimeType': mime
				'data':     field(part, 'data')
			})
			display << json2.Any({
				'type':     json2.Any(kind)
				'mimeType': mime
				'data':     '…'
			})
		} else {
			return error(unavailable)
		}
	}
	mut images := []json2.Any{}
	if contracts.model_upload(dispatch, w.held(prefix + 'generate_images'),
		w.host.grant(request.provider) == request.grant, stop == 'stop', pictures.len) {
		stem := if 'name' in a { str_field(a, 'name') } else { 'image' }
		images = w.save(stem, pictures, guard)!
	} else if pictures.len > 0 && stop == 'stop' {
		return error(unavailable)
	}
	value['images'] = images
	mut shown := value.clone()
	value['output'] = blocks
	shown['output'] = display
	return Reply{value, shown, {
		'images': json2.Any(images)
	}, usage}
}
