module testing

import encoding.base64
import hashish.internal.model
import json2

struct HostPreparation {
	host       string
	processing bool
}

struct ImageHosts {
	revision   string
	processors []HostPreparation
}

fn chart_sample() !([]u8, string) {
	root := model.parse_json($embed_file('@VMODROOT/hashish/internal/roomimages/testdata/pi-images.json').to_string())!.as_map()
	wide := root['inputs']!.as_map()['wide']!.as_map()
	data := wide['data']!.str()
	return base64.decode_strict(data)!, data
}

fn check_chart(images WorkerImages) ! {
	bytes, original := chart_sample()!
	got := images.prepare(bytes, 'image/png', ImageLimits{ max_width: 200 })!.as_map()
	assert got['data']!.str() != original
	assert got['mimeType']!.str() == 'image/png'
	resize := got['resized']!.as_map()
	assert resize['from']!.as_map()['width']!.int() == 400
	assert resize['to']!.as_map()['width']!.int() == 200
	assert resize['to']!.as_map()['height']!.int() == 50
	assert images.prepare(bytes, 'image/png', ImageLimits{})!.as_map()['data']!.str() == original
	assert images.prepare([u8(1), 2, 3], 'image/png', ImageLimits{})! is json2.Null
	assert images.prepare(bytes, 'image/png', ImageLimits{ max_bytes: 4 })! is json2.Null
	if _ := images.prepare(bytes, 'image/png', ImageLimits{ max_height: 0 }) {
		assert false
	}
	input := model.parse_json('{"output":[{"type":"text","text":"first"},{"type":"image","data":"AAAA","mimeType":"image/png"},{"type":"text","text":"last"}]}')!
	unchanged := images.after_tool(input, true, ImageLimits{})!
	assert model.encode(unchanged) == model.encode(input)
	sent := images.after_tool(input, false, ImageLimits{})!.as_map()
	output := sent['output']!.as_array()
	assert output.len == 2 && output[0].as_map()['text']!.str() == 'first' && output[1].as_map()['text']!.str() == 'last'
	assert sent['diagnostics']!.as_array().len == 1
}

fn check_retired(images WorkerImages) ! {
	bytes, _ := chart_sample()!
	if _ := images.prepare(bytes, 'image/png', ImageLimits{}) {
		assert false
	}
	if _ := images.after_tool(json2.Any({
		'output': json2.Any([]json2.Any{})
	}), true, ImageLimits{}) {
		assert false
	}
}

fn test_isolated_server_worker_and_restarted_host_match_pi() ! {
	pin := json2.decode[ImageHosts]($embed_file('testdata/pi-worker-images.json').to_string(),
		strict: true
	)!
	assert pin.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut results := []HostPreparation{}
	for kind in ['server', 'worker'] {
		plugin := Plugin{ name: 'pictures' }
		instance := test_plugin(plugin, Facet{ kind: kind, session: if kind == 'worker' {
			'billing'
		} else {
			''
		} })!
		results << HostPreparation{kind, instance.runtime.images != none}
		if processor := instance.runtime.images {
			check_chart(processor)!
			instance.close()!
			check_retired(processor)!
		} else {
			instance.close()!
		}
	}
	host := test_server(Options{ plugins: [test_model_provider()] })!
	defer { host.close() or {} }
	assert host.runtime.images == none
	worker := test_harness(host, HarnessOptions{})!
	first := worker.images()!
	check_chart(first)!
	results << HostPreparation{'harness', first.active()}
	worker.restart()!
	check_retired(first)!
	second := worker.images()!
	check_chart(second)!
	results << HostPreparation{'harness', second.active()}
	worker.close()!
	check_retired(second)!
	if _ := worker.images() {
		assert false
	}
	assert results == pin.processors
	println('Image hosts | server denied, isolated worker active, harness reopened, stale handles denied')
}

fn chart_plugin(captured chan WorkerImages, refuse bool) WorkerFactory {
	return fn [captured, refuse] (runtime Runtime) !WorkerFacet {
		processor := runtime.images or { return error('missing processor') }
		captured <- processor
		check_chart(processor)!
		if refuse { return error('fixture setup failed') }
		return WorkerFacet{ close: fn () ! {} }
	}
}

fn test_only_the_running_workers_processor_survives_an_edit() ! {
	captured := chan WorkerImages{cap: 8}
	plugin := Plugin{ name: 'charts', worker: chart_plugin(captured, false) }
	host := test_server(Options{ plugins: [test_model_provider(), plugin] })!
	defer { host.close() or {} }
	worker := test_harness(host, HarnessOptions{ plugins: ['charts'] })!
	assert captured.len == 1
	first := <-captured
	host.apply_workers(host.worker_revision()!, [WorkerEdit{'charts', chart_plugin(captured, true)}])!
	mut failed := false
	worker.reload_workers() or { failed = true }
	assert failed && captured.len == 1
	refused := <-captured
	check_retired(refused)!
	check_chart(first)!
	host.apply_workers(host.worker_revision()!, [WorkerEdit{'charts', chart_plugin(captured, false)}])!
	worker.reload_workers()!
	assert captured.len == 1
	second := <-captured
	check_retired(first)!
	check_chart(second)!
	worker.restart()!
	assert captured.len == 1
	third := <-captured
	check_retired(second)!
	check_chart(third)!
	host.close()!
	check_retired(third)!
	println('Image lifecycle | failed candidate retired, accepted update replaced old handle, restart and shutdown passed')
}

fn test_image_output_cannot_escape_after_generation_change() ! {
	requests := chan bool{cap: 2}
	processor := WorkerImages{&ProcessorLease{}, 1, fn [requests] () int {
		requests <- true
		return requests.len
	}}
	bytes, _ := chart_sample()!
	if _ := processor.prepare(bytes, 'image/png', ImageLimits{}) {
		assert false
	}
	assert requests.len == 2
}
