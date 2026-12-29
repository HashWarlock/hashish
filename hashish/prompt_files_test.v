module hashish

import json2
import os
import rand

fn test_rendered_prompt_separates_the_skill_header_and_preserves_reference_coordinates() ! {
	doc := '---\nname: review\ndescription: Review a handoff.\ndisable-model-invocation: true\n---\nReview $2 for $1'
	assert vroom_prompt_document(doc)!.name == 'review'
	assert vroom_prompt_conflict('compact') == 'command'
	chips := [VroomPromptSpan{8, 15}]
	args := 'Billing @🧩 API'
	if _ := render_vroom_prompt(doc, args, chips, true) {
		assert false
	}
	approved := render_vroom_prompt(doc, args, chips, false)!
	assert approved.text == 'Review @🧩 API for Billing'
	assert approved.spans == [7]
	entries := [VroomPromptEntry{'review', 'project/review.md', 'project'},
		VroomPromptEntry{'review', 'me/review.md', 'user'}]
	assert vroom_prompt_list(entries, false, true)!.offered[0].path == 'me/review.md'
	root := os.join_path(os.temp_dir(), 'prompt-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	host := VroomTurnHost{
		model:     'local'
		version:   1
		authorize: fn (kind string, name string) bool { return kind == 'model' && name == 'local' }
		generate:  fn (request json2.Any) !json2.Any {
			messages := request.as_map()['messages']!.as_array()
			if messages.len != 1 || messages[0].as_map()['content']!.str() != 'Review @🧩 API for Billing' {
				return error('Invalid handoff')
			}
			return {
				'answer': json2.Any('Reviewed')
			}
		}
	}
	turns := open_vroom_turns(root, 'review', 'create', 'tester', host, [])!
	defer { turns.close() }
	turns.submit('first', approved.text, 'reject')!
	turns.close()
	resumed := open_vroom_turns(root, 'review', 'write', 'tester', host, [])!
	defer { resumed.close() }
	resumed.step()!
	resumed.answer('first')!
}
