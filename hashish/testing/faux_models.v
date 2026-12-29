module testing

// Pi Roam testing/faux-model-provider (MIT, docs/vroom/PI-LICENSE).
// No remote provider, key, user file or image processing is involved.
import encoding.utf8
import hashish.internal.contracts
import json2
import time

const fixture_pixel = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII='

pub struct ClassifierQuestion {
pub:
	id      string
	kind    string
	choices []string
}

// The turn may already own the serial lock while a tool calls the
// provider. Take only the state lock and fence the result by generation.
fn (h Harness) fixture_generation(op int, id string, count int) !int {
	w := h.worker
	w.gate.lock()
	defer { w.gate.unlock() }
	live := !w.closing && w.flight == none && w.turn != none && w.server.live()
	if !contracts.fixture_model_allowed(live, w.server.plan.plugins.any(it.provider), op, id, count) {
		return error(unavailable)
	}
	return w.generation
}

fn (h Harness) check_response(generation int, op int, id string, count int) ! {
	current := h.fixture_generation(op, id, count) or { 0 }
	if !contracts.fixture_model_current(generation, current, current > 0) {
		return error(unavailable)
	}
}

fn faux_description(id string, name string, api string) json2.Any {
	cost := {
		'input':      json2.Any(0)
		'output':     json2.Any(0)
		'cacheRead':  json2.Any(0)
		'cacheWrite': json2.Any(0)
	}
	mut row := {
		'id':       json2.Any(id)
		'name':     name
		'api':      api
		'provider': 'faux'
		'baseUrl':  'http://localhost:0'
		'cost':     cost
		'input':    [json2.Any('text'), json2.Any('image')]
	}
	if id == 'faux-classifier' {
		row['input'] = [json2.Any('text')]
		row['type'] = 'classifier'
		row['contextWindow'] = 8192
	} else if id == 'faux-image' {
		row['type'] = 'image'
		row['output'] = [json2.Any('image')]
	} else {
		row['reasoning'] = id == 'faux-thinking'
		row['contextWindow'] = 128000
		row['maxTokens'] = 16384
	}
	return row
}

pub fn (h Harness) faux_models() ![]json2.Any {
	generation := h.fixture_generation(0, '', 0)!
	rows := [
		faux_description('faux-1', 'faux-1', 'faux'),
		faux_description('faux-thinking', 'faux-thinking', 'faux'),
		faux_description('faux-image', 'Faux Image', 'faux-images'),
		faux_description('faux-classifier', 'Faux Classifier', 'faux-classify'),
	]
	h.check_response(generation, 0, '', 0)!
	return rows
}

pub fn (h Harness) generate_images(id string, prompt string) !json2.Any {
	generation := h.fixture_generation(1, id, prompt.len)!
	if !utf8.validate_str(prompt) { return error(unavailable) }
	output := json2.Any({
		'type':     json2.Any('image')
		'data':     fixture_pixel
		'mimeType': 'image/png'
	})
	h.check_response(generation, 1, id, prompt.len)!
	return {
		'api':        json2.Any('faux-images')
		'provider':   'faux'
		'model':      id
		'output':     [output]
		'stopReason': 'stop'
		'timestamp':  time.now().unix_milli()
	}
}

pub fn (h Harness) classify_batch(id string, questions []ClassifierQuestion) !json2.Any {
	generation := h.fixture_generation(2, id, questions.len)!
	mut answers := map[string]json2.Any{}
	for q in questions {
		if !label(q.id) || q.id in answers || q.choices.len > 64
			|| (q.kind != 'choice' && q.choices.len != 0)
			|| q.choices.any(it.len > 256 || !utf8.validate_str(it)) {
			return error(unavailable)
		}
		answers[q.id] = classify(q.kind, q.choices)!
	}
	h.check_response(generation, 2, id, questions.len)!
	return {
		'api':        json2.Any('faux-classify')
		'provider':   'faux'
		'model':      id
		'answers':    answers
		'stopReason': 'stop'
		'timestamp':  time.now().unix_milli()
	}
}
