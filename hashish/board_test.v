module hashish

fn test_locate_an_item_and_inspect_an_authorized_widget_reply() ! {
	box := VroomBoardRect{x:10,y:15,w:80,h:30}
	shape := VroomBoardShape{box:box,kind:'rect',filled:true}
	view := vroom_board_fit(vroom_board_bounds([box])!,360,640)!
	zoom := view.zoom_at(2,180,320)!
	x,y := zoom.point(180,320)!
	assert shape.touches(x,y,0)!
	binding := VroomWidgetBinding{frame:'room-1',approved:true,pending:'item'}
	raw := '{"channel":"pi.html-widgets","kind":"answer","ok":true,"id":"item","json":"42"}'
	reply := vroom_widget_message(binding,'room-1',raw)!
	assert vroom_debug_route(['trace','1'])!.segments()! == ['trace','1']
	assert compact(vroom_debug_record(compact(reply))!) == compact(reply)
	if _ := vroom_widget_message(binding,'room-2',raw) { assert false }
}
