module testing

import hashish.internal.contracts
import hashish.internal.roomregistry
import json2

pub struct PageComponent {
pub:
	revision i64
	parse    ?fn (roomregistry.PageFrame, []string) !roomregistry.PagePiece
	render   fn (roomregistry.PageProps, roomregistry.Entry) !json2.Any @[required]
}

fn (w &RecordedWindow) paint_position(current bool) !roomregistry.PageLocation {
	if w.closed || w.pending { return error('Page navigation unavailable') }
	slot := w.current()!
	return roomregistry.PageLocation{slot.id.all_after('id').i64() + 1, slot.location.path, current}
}

// History belongs to the window. A component cannot choose the address at
// which its correction will be applied or change the state of a Back step.
pub fn (mut w RecordedWindow) paint_page(host PageBinding, frame PageResult, current bool,
	component PageComponent) !roomregistry.PageCommit {
	answer := roomregistry.PageHost(host).paint(roomregistry.PageFrame(frame), roomregistry.PagePainter{
		revision: component.revision
		location: fn [mut w, current] () !roomregistry.PageLocation {
			return w.paint_position(current)!
		}
		parse:    component.parse
		render:   component.render
	})!
	if answer.location != w.paint_position(current)! { return error('Page moved') }
	if answer.replacement != '' {
		w.replace_state(answer.replacement, w.current()!.location.state)!
	}
	return answer
}

@[heap]
struct SheetLease {
	sheet roomregistry.PageSheet
	slot  string
}

@[noinit]
pub struct RecordedSheet {
	ticket &SheetLease
}

pub fn (layer RecordedSheet) active() bool {
	return layer.ticket.sheet.active()
}

fn (mut w RecordedWindow) release_layers() {
	for w.layers.len > 0 {
		item := w.layers.pop()
		item.sheet.dismiss('back') or {}
	}
}

// A layer has no durable ID or URL. The first sheet takes one entry,
// children share it and leaving the entry retires every sheet.
pub fn (mut w RecordedWindow) show_sheet(source HistorySlot, host roomregistry.PageSheets,
	options roomregistry.PageSheetOptions) !RecordedSheet {
	if w.closed || w.pending || w.current()! != source { return error('Page moved') }
	if w.layers.len > 0 && !w.layers.last().sheet.active() { return error('Sheet closed') }
	sheet := host.show(options)!
	mut entered := false
	defer {
		if !entered { sheet.dismiss('back') or {} }
	}
	if w.closed || w.pending || w.current()! != source { return error('Page moved') }
	if w.layers.len == 0 {
		w.push_state(source.location.path, source.location.state)!
	}
	ticket := &SheetLease{sheet, w.current()!.id}
	w.layers << ticket
	entered = true
	return RecordedSheet{ticket}
}

fn (w &RecordedWindow) check_layer(layer RecordedSheet) ! {
	same := w.layers.len > 0 && w.layers.last() == layer.ticket && layer.ticket.slot == w.current()!.id
	if !contracts.page_layer_active(!w.closed, w.pending, same, layer.active()) {
		return error('Sheet closed')
	}
}

pub fn (mut w RecordedWindow) close_sheet(layer RecordedSheet) ! {
	w.check_layer(layer)!
	reply := layer.ticket.sheet.dismiss('back')!
	if reply.step !in ['closed', 'aborted'] { return error('Sheet closed') }
	w.layers.delete_last()
	if w.layers.len == 0 { w.traverse(-1, false) }
}

// A choice consumes the sheet's entry. Never add a second Back step.
pub fn (mut w RecordedWindow) pick_sheet(layer RecordedSheet, path string) ! {
	w.check_layer(layer)!
	if path == '' || !recorded_page(path) { return error('Invalid test page address') }
	layer.ticket.sheet.view()!
	w.check_layer(layer)!
	w.replace_state(path, w.current()!.location.state)!
}
