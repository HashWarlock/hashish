module canvas

import hashish.internal.chord

pub const component_plugin = 'vroom.components'
pub const room_plugin = 'vroom.rooms'

// Updating an embedded facet requires an independent review of its pin.
// Never derive the approval from the source loaded at startup.
fn embedded_facets() !chord.RegisteredScripts {
	pin := chord.FacetPin{component_plugin, 'sha256:61840359986e7621296436088d8abd24bf2bfbd940e2391f47e51d158213ec2a'}
	script := chord.FacetScript{component_plugin, $embed_file('@VMODROOT/hashish/internal/canvas/components.js').to_string()}
	rooms_pin := chord.FacetPin{room_plugin, 'sha256:ffa3d08855b04f9cbbf54150ca4ba628f6664c1a2407d1655445d97db07dece3'}
	rooms_script := chord.FacetScript{room_plugin, $embed_file('@VMODROOT/hashish/internal/canvas/rooms.js').to_string()}
	return chord.registered_scripts([pin, rooms_pin], [script, rooms_script])!
}
