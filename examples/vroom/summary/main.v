module main

// A private Billing review. The first rule passes and the next supplies
// the approved summary. The provider never receives the transcript.
import hashish
import json2
import os
import rand

fn host() hashish.VroomTurnHost {
	return hashish.VroomTurnHost{
		model: 'release'
		version: 1
		authorize: fn (action string, target string) bool {
			return (action == 'model' && target == 'release')
				|| (action == 'summary' && target == 'ext.model-review/demo')
				|| (action == 'beforeCompact' && target in ['policy','release'])
		}
		generate: fn (_ json2.Any) !json2.Any {
			return {'answer': json2.Any('Billing passed review.')}
		}
		compaction: hashish.VroomCompaction{
			version: 1
			provider: 'ext.model-review'
			model_id: 'demo'
			keep: 1
			before: [
				hashish.VroomSummaryHook{
					name: 'policy'
					version: 1
					decide: fn (_ json2.Any) !json2.Any { return json2.null }
				},
				hashish.VroomSummaryHook{
					name: 'release'
					version: 1
					decide: fn (selection json2.Any) !json2.Any {
						messages := selection.as_map()['messages']!.as_array()
						if messages.len == 1 && messages[0].as_map()['content']!.str() == 'Review Billing' {
							return {'kind':json2.Any('summary'),'summary':'Billing release review requested.'}
						}
						return {'kind':json2.Any('decline')}
					}
				},
			]
			invoke: fn (_ string) !string { return error('Unexpected provider call') }
		}
	}
}

fn main() {
	run() or {
		eprintln('Summary failed')
		exit(1)
	}
}

fn run() ! {
	root := os.join_path(os.temp_dir(),'vroom-summary-' + rand.uuid_v4())
	os.mkdir(root,mode:0o700)!
	defer { os.rmdir_all(root) or {} }
	s := hashish.open_vroom_turns(root,'billing','create','demo',host(),[])!
	defer { s.close() }
	s.submit('review','Review Billing','reject')!
	s.step()!
	key := rand.uuid_v4()
	s.request_summary(key,'Keep the product name')!
	result := s.step_summary()!
	s.close()
	reopened := hashish.open_vroom_turns(root,'billing','write','demo',host(),[])!
	defer { reopened.close() }
	saved := reopened.request_summary(key,'Keep the product name')!
	if saved.as_map()['phase']!.str() != 'placed' || saved.as_map()['entryId']! != result.as_map()['entryId']!
		|| reopened.step_summary()! !is json2.Null { return error('Unexpected summary') }
	usage := reopened.view()!.as_map()['summaryUsage']!.as_map()
	if usage['records']!.int() != 0 { return error('Unexpected charge') }
	println('Billing summary saved once. No provider usage.')
}
