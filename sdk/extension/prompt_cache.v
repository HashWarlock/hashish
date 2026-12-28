module extension

import json2

// A host-only input on workers that explicitly opt in. Keep this out
// of model messages. A warming preference never grants a new request.
pub struct PromptCache {
pub:
	retention string @[required]
	warm      bool   @[required]
}

fn check_prompt_cache(args map[string]json2.Any) ! {
	value := args['promptCache'] or { return }
	invalid := 'Invalid prompt cache options'
	if value !is map[string]json2.Any || 'modelId' !in args || args['modelId']! !is string
		|| !model_label(args['modelId']!.str()) {
		return error(invalid)
	}
	row := value.as_map()
	if row.len != 2 || row['warm']! !is bool || row['retention']! !is string
		|| row['retention']!.str() !in ['none', 'short', 'long']
		|| (row['retention']!.str() == 'none' && row['warm']!.bool()) {
		return error(invalid)
	}
}
