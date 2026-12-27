module main

import hashish
import json2
import os
import rand

// This offline model requests a release review. The host alone can grant
// the tool permission to hand the conversation to a new context.
fn generate(request json2.Any) !json2.Any {
	messages := request.as_map()['messages']!.as_array()
	if messages.len == 1 && messages[0].as_map()['content']!.str() == 'Review Billing' {
		return {'calls': json2.Any([json2.Any({
			'id': json2.Any('billing-review')
			'name': 'review'
			'arguments': {'product': json2.Any('Billing')}
		})])}
	}
	if messages.len != 2 || messages[0].as_map()['content']!.str() != 'Billing passed review'
		|| messages[1].as_map()['content']!.str() != 'Include the rollout plan' {
		return error('Unexpected release context')
	}
	return {'answer': json2.Any('Billing passed review. Start a staged rollout.')}
}

fn main() {
	run() or {
		eprintln('Release review failed')
		exit(1)
	}
}

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-turns-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	host := hashish.VroomTurnHost{
		model: 'release'
		version: 1
		authorize: fn (kind string, name string) bool {
			return (kind == 'model' && name == 'release') || (kind == 'tool' && name == 'review')
		}
		generate: generate
	}
	tools := [hashish.VroomTurnTool{
		name: 'review'
		version: 1
		replay_safe: true
		handoff: true
		accept: fn (args json2.Any) bool {
			return args.as_map().len == 1 && (args.as_map()['product'] or { return false }).str() == 'Billing'
		}
		execute: fn (_ string, _ json2.Any) !json2.Any {
			return {'text': json2.Any('Approved'), 'handoff': 'Billing passed review'}
		}
	}]
	session := hashish.open_vroom_turns(root,'review','create','demo',host,tools)!
	defer { session.close() }
	session.submit('release','Review Billing','reject')!
	session.step()!
	session.submit('plan','Include the rollout plan','steer')!
	session.close()

	resumed := hashish.open_vroom_turns(root,'review','write','demo',host,tools)!
	defer { resumed.close() }
	resumed.step()!
	resumed.step()!
	entry := resumed.answer('release')!
	message := entry.as_map()['model']!.as_array()[0]
	println(message.as_map()['content']!.as_array()[0].as_map()['text']!.str())
}
