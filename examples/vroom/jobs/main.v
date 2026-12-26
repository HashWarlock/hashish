module main

import hashish
import json2
import os
import rand

const declaration = '{"name":"release.check","version":1,"concurrency":1,
	"args":{"type":"object","properties":{"service":{"type":"string"}},"required":["service"],"additionalProperties":false},
	"result":{"type":"string"},"persist":{"resume":"rerun"},
	"state":{"name":"progress","version":1,"persist":true,"initial":{"n":0},
	"schema":{"type":"object","properties":{"n":{"type":"integer"}},"required":["n"],"additionalProperties":false}}}'

fn check(work hashish.VroomInvocation) !string {
	if work.aborted() { return error('Cancelled') }
	service := work.args.as_map()['service']!.str()
	work.progress('{"n":1}')!
	println('Checked  |  ${service}')
	return '"passed"'
}

fn publish(outcome json2.Any) ! {
	result := outcome.as_map()['result']!.str()
	n := outcome.as_map()['state']!.as_map()['n']!.int()
	println('Reopened  |  ${n} check  |  ${result}')
}

fn main() {
	demo() or { panic(err) }
}

fn demo() ! {
	root := os.join_path(os.temp_dir(), 'vroom-jobs-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	job := hashish.open_vroom_job(root, 'release', declaration)!
	defer { job.close() or {} }
	args := '{"service":"Billing"}'
	first := job.start(args, 'review')!
	again := job.start(args, 'review')!
	if first.id != again.id { return error('Duplicate check') }
	println('Queued  |  ${job.metrics()!.active} run')
	worker := job.bind(check, publish)
	if !worker.step()! { return error('No work') }
	job.close()!

	// The next host sees the result. Only the final handler runs.
	next := hashish.open_vroom_job(root, 'release', declaration)!
	defer { next.close() or {} }
	saved := next.find(first.id)!
	if !next.bind(check, publish).step()! { return error('Missing outcome') }
	if saved.outcome(0)!.as_map()['kind']!.str() != 'done' { return error('Check failed') }
	println('Complete  |  ${next.metrics()!.active} active')
}
