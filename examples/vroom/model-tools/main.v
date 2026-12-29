module main

// A local release classifier. No provider account, network or credential.
import hashish
import json2
import os
import rand

const program = 'const review = await tools.pi__model_tools__tools__classify({
	provider:"local", model:"release",
	state:{openCases:2}, questions:{hold:{type:"bool", instructions:"Any unresolved case?",
	criteria:{true:"Request review", false:"Continue"}}}
}); return review.answers.hold.probability;'

fn local_review(r hashish.VroomModelRequest) !json2.Any {
	if r.provider != 'local' || r.model != 'release' || r.grant != 'approved-1' {
		return error('Review unavailable')
	}
	open := r.context.as_map()['state']!.as_map()['openCases']!.int()
	return {
		'stopReason': json2.Any('stop')
		'answers':    {
			'hold': json2.Any({
				'type':        json2.Any('bool')
				'probability': int(open > 0)
			})
		}
	}
}

fn demo(root string) ! {
	actor := 'sha256:' + '4'.repeat(64)
	room := rand.uuid_v4()
	scope := hashish.VroomToolScope{
		principal: actor
		product:   'billing'
		room:      room
		kind:      hashish.vroom_model_tools
		thing:     'review'
		agent:     true
	}
	family := hashish.vroom_tool_family(root, scope, fn (q hashish.VroomToolCheck) hashish.VroomToolAccess {
		return hashish.VroomToolAccess{ role: 'admin', live: true, approved: true, nearest: q.scope.thing }
	}, none)!
	family.make(['images'], hashish.VroomToolChange{})!
	worker := hashish.vroom_model_worker(family.offer()!, hashish.VroomModelHost{
		catalog: fn () ![]hashish.VroomModelProvider {
			return [hashish.VroomModelProvider{
				provider:      'local'
				name:          'Billing'
				provider_name: 'Local'
				models:        [hashish.VroomModelDescriptor{
					model: 'release'
					name:  'Release review'
					kind:  'classifier'
					input: ['text']
				}]
			}]
		}
		grant:   fn (id string) string { return if id == 'local' { 'approved-1' } else { '' } }
		call:    local_review
	})!
	host := hashish.VroomCodeHost{
		principal: actor
		product:   'billing'
		room:      room
		authorize: fn (who string, name string) bool {
			return (who in ['session', 'model'] && name == 'codemode')
				|| (who == 'script' && name == 'pi__model_tools__tools__classify')
		}
	}
	tools := hashish.bind_vroom_model_tools(worker)!
	run := hashish.open_vroom_code(root, 'review', 'create', 'demo', host, tools)!
	run.submit('check', 'codemode', {
		'code': json2.Any(program)
	})!
	run.step()!
	run.close()
	println('Billing  |  Review saved before dispatch.')
	restored := hashish.open_vroom_code(root, 'review', 'write', 'demo', host, tools)!
	defer { restored.close() }
	status := restored.run()!.as_map()
	if status['result']!.int() != 1 { return error('Expected a review') }
	println('Recovery |  Open cases require review.')
	family.switch_tool('classifiers', false)!
	if _ := restored.status() { return error('A withdrawn result remained visible') }
	println('Access   |  Cached result withheld.')
}

fn main() {
	root := os.join_path(os.temp_dir(), 'vroom-typed-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	demo(root) or { panic(err) }
}
