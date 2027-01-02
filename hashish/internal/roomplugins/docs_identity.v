module roomplugins

import hashish.internal.model

// A prior section can be carried over while the holding loads only
// inside the same trusted, live scope and source revision.
@[noinit]
pub struct GuideIdentity {
	scope string
	revision i64
	paths bool
pub:
	text string
}

pub struct GuidePrompt {
pub:
	code_mode bool
	ready bool
	location string
	previous ?GuideIdentity
}

// The host supplies its own display location, never instructions from a
// document. A missing Work grant suppresses even a previous location.
pub fn (o ToolOffer) docs_identity(source GuideSource, input GuidePrompt) !GuideIdentity {
	scope := o.family.scope
	if scope.kind != docs_family || !scope.agent { return error(tool_denied) }
	o.family.require(5,'offer','',true)!
	access := source.access(scope)
	if !access.live || access.revision < 0 { return error(tool_denied) }
	identity := model.sha(o.binding() + '/identity')
	mut text := 'You are the Vroom agent for this product workspace.'
	mut paths := false
	if input.code_mode {
		if _ := o.checked(docs_read,false) {
			text += ' Use pi__docs__tools to check the product and plugin documentation.'
		}
	}
	if input.ready {
		if access.work && input.location != '' {
			if !source_safe_text(input.location) || input.location.contains('`')
				|| input.location.contains('<') || input.location.contains('>') { return error(tool_invalid) }
			text += '\n\nThe approved source directory on this device is `' + input.location + '`.'
			paths = true
		}
	} else if previous := input.previous {
		if previous.scope == identity && previous.revision == access.revision && (!previous.paths || access.work) {
			text = previous.text
			paths = previous.paths
		}
	}
	if text.contains('pi__docs__tools') { o.checked(docs_read,false)! }
	now := source.access(scope)
	if !now.live || now.revision != access.revision || (paths && !now.work) { return error(tool_denied) }
	o.family.require(5,'offer','',true)!
	return GuideIdentity{identity,access.revision,paths,text}
}
