module main

// Synthetic native model using the three public deferred SDK adapters.
// The test parent restarts this program between every operation.
import hashish
import json2
import os
import sdk.extension
import sdk.extension.job
import time

const provider = 'ext.model-review'
const model_id = 'billing'
const api = 'review'
const request = '298eb23a-e15a-4be1-acff-8b00b04d53e9'

struct Prompt {
	request_id string @[json:'requestId'; required]
	model_id string @[json:'modelId'; required]
	prompt string @[required]
	context map[string]json2.Any @[required]
}

struct Answer {
	text string
	model string
	input i64 @[json:'inputTokens']
	output i64 @[json:'outputTokens']
}

fn start(p Prompt) !Answer {
	if p.model_id != model_id || p.request_id != request
		|| p.context['transcript']!.str() != '[User]: Check Billing'
		|| !p.prompt.contains('Additional focus: Release') { return error('Wrong range') }
	println('started')
	if os.args[2] == 'job' {
		return extension.model_deferred_job(job.Handle{
			api:api
			model_id:model_id
			id:'private-review-' + p.request_id
			data:'{"tag":"private-metadata","n":1.00}'
			expires_at:time.now().unix_milli()+300000
		},0)
	}
	return extension.model_deferred(0)
}

fn poll(id string) !Answer {
	if id != request { return error('Wrong job') }
	println('polled')
	return Answer{'Billing checked',model_id,12,2}
}

fn poll_job(id string, h job.Handle) !Answer {
	if h.id != 'private-review-' + id || h.api != api || h.model_id != model_id
		|| h.data != '{"tag":"private-metadata","n":1.00}' { return error('Wrong private handle') }
	return poll(id)!
}

fn cancel(_ string) ! { return error('Unexpected cancel') }
fn cancel_job(_ string,_ job.Handle) ! { return error('Unexpected job cancel') }

fn invoke(frame string) !string {
	return match os.args[2] {
		'plain' { extension.respond_deferred[Prompt,Answer](frame,provider,start,poll)! }
		'cancel' { extension.respond_deferred_with_cancel[Prompt,Answer](frame,provider,start,poll,cancel)! }
		'job' { extension.respond_deferred_job[Prompt,Answer](frame,provider,start,poll_job,cancel_job)! }
		else { return error('Unknown adapter') }
	}
}

fn main() {
	if os.args.len != 4 { exit(1) }
	run() or {
		eprintln('Summary unavailable')
		exit(1)
	}
}

fn run() ! {
	action := os.args[3]
	adapter := os.args[2]
	host := hashish.VroomTurnHost{
		model:'local'
		version:1
		authorize:fn (kind string,target string) bool {
			return (kind == 'summary' && target == provider + '/' + model_id)
				|| (kind == 'model' && target == 'local')
		}
		generate:fn (_ json2.Any) !json2.Any { return {'answer':json2.Any('Checked')} }
		compaction:hashish.VroomCompaction{
			version:1
			provider:provider
			model_id:model_id
			deferred_api:if adapter == 'job' { api } else { '' }
			keep:1
			max_polls:3
			invoke:invoke
		}
	}
	s := hashish.open_vroom_turns(os.args[1],adapter,if action=='start' { 'create' } else { 'write' },'test',host,[])!
	defer { s.close() }
	if action == 'start' {
		s.submit('billing','Check Billing','reject')!
		s.step()!
		s.request_summary(request,'Release')!
		s.step_summary()!
		s.step_summary()!
	} else if action == 'finish' {
		s.step_summary()!
	} else if action == 'again' {
		s.request_summary(request,'Release')!
		if s.step_summary()! !is json2.Null { return error('Repeated work') }
	} else if action != 'check' { return error('Invalid operation') }
	println(hashish.compact(s.view()!))
}
