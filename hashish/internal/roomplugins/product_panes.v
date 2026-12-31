module roomplugins

// Render and act through the same release, grant and SQLite transaction
// as ProductPage. A page owner must re-render after navigation or save.
import json2

@[noinit]
pub struct ProductPanes {
	frame  ProductFrame
	layout PaneLayout
}

pub fn (p ProductPage) panes(plan PanePlan, writable bool) !ProductPanes {
	frame := p.render_for(writable)!
	if frame.serial == 0 || frame.serial > 9007199254740991 || frame.seq < 0 {
		return error(report_denied)
	}
	projection := compose_panes(plan, p.mount.panes, i64(frame.serial), frame.release()!,
		map[string]json2.Any{})!
	return ProductPanes{frame, projection}
}

pub fn (panes ProductPanes) view() !PaneView {
	result := panes.layout.projection()!
	panes.frame.release()!
	return result
}

// For a form command, authorization is tested before preparing the
// change and at commit. Host layout edits remain proposed changes.
pub fn (panes ProductPanes) act(e PaneEvent, fields map[string]string, allowed fn () bool) !PaneDecision {
	decision := panes.layout.route(e)!
	if !allowed() || fields.len > 8 { return error(report_denied) }
	panes.frame.release()!
	if decision.kind != 'command' {
		if fields.len != 0 { return error(report_denied) }
		return decision
	}
	handle := panes.layout.command_handle(e)!
	mut values := map[string]json2.Any{}
	for key, value in fields {
		if key.len > 64 || value.len > 1024 { return error(report_denied) }
		values[key] = value
	}
	frame := panes.frame
	page := ProductPage{frame.mount}
	page.submit({
		'handle': json2.Any(handle)
		'action': json2.Any(e.action)
		'fields': json2.Any(values)
	}, fn [allowed, frame] () bool {
		return frame.mount.serial == frame.serial && allowed()
	})!
	return decision
}
