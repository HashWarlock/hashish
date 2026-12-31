module roomplugins

// A signed component for Pi's two independent file switches. An inherited
// setting is copied on "Save here". No peer name, location, secret, role
// or revision is accepted from browser fields.
import json2

pub struct McpSwitchView {
pub:
	revision string
	files string
	machine bool
	project bool
	override_here bool
	editable bool
}

fn mcp_switch_form(state string) !PageForm {
	row := json2.decode[McpSwitchView](state, strict: true)!
	mut buttons := []PageButton{}
	if row.override_here {
		buttons << PageButton{key: 'create', label: 'Save here'}
	} else {
		buttons << PageButton{key: 'machine', label: 'Save machine file', disabled: !row.editable}
		buttons << PageButton{key: 'project', label: 'Save project file', disabled: !row.editable}
	}
	return PageForm{
		legend: 'Server configuration'
		summary: if row.override_here { 'Saving creates settings for this workspace.' } else { 'Save each source separately.' }
		fields: [
			PageField{key: 'machineFile', kind: 'checkbox', label: 'Machine file', value: row.machine.str()},
			PageField{key: 'projectFile', kind: 'checkbox', label: 'Project file', value: row.project.str()},
		]
		buttons: buttons
	}
}

fn mcp_switch_transition(state string, action string, fields map[string]string) !string {
	old := json2.decode[McpSwitchView](state, strict: true)!
	if action !in ['create','machine','project'] || (action == 'create') != old.override_here
		|| (!old.override_here && !old.editable) { return error(report_denied) }
	return json2.encode(McpSwitchView{
		...old
		machine: if action == 'project' { old.machine } else { fields['machineFile'] == 'true' }
		project: if action == 'machine' { old.project } else { fields['projectFile'] == 'true' }
	})
}

pub fn mcp_switch_controls(root string, product string, principal string, read fn () !McpSwitchView,
	epoch fn (bool) i64, save fn (string, string, string, fn () bool) !) PageControls {
	return PageControls{
		source: FormSource{
			root: root
			principal: principal
			product: product
			read: fn [read] () !string { return json2.encode(read()!) }
			save: fn [save] (before string, after string, current fn () bool) ! {
				old := json2.decode[McpSwitchView](before, strict: true)!
				next := json2.decode[McpSwitchView](after, strict: true)!
				mut patch := map[string]bool{}
				if old.machine != next.machine { patch['machineFile'] = next.machine }
				if old.project != next.project { patch['projectFile'] = next.project }
				if !old.override_here && (!old.editable || patch.len > 1) { return error(report_denied) }
				id := if old.override_here { '' } else { old.files }
				save(old.revision, id, json2.encode(patch), current)!
			}
		}
		authorize: fn [epoch] (action string) i64 {
			if action !in ['create', 'machine', 'project'] { return 0 }
			return epoch(action == 'create')
		}
		render: mcp_switch_form
		transition: mcp_switch_transition
	}
}
