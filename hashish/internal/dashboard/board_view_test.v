module dashboard

import json2
import math

struct BoardReplay {
	revision string
	views []BoardViewCase
	regions []BoardRect
	drawings []BoardDrawingCase
}

struct BoardViewCase {
	region BoardRect
	width f64
	height f64
	initial BoardCamera
	moves []BoardMoveCase
}

struct BoardMoveCase {
	factor f64
	point []f64
	dx f64
	dy f64
	board []f64
	zoom BoardCamera
	after BoardCamera
}

struct BoardDrawingCase {
	box BoardRect
	filled bool
	kind string
	path []f64
	bounds BoardRect
	corners [][]f64
	visible []bool
	hits []bool
	points [][]f64
}

fn check_camera(a BoardCamera,b BoardCamera) {
	assert math.abs(a.x-b.x) < 1e-7 && math.abs(a.y-b.y) < 1e-7 && math.abs(a.zoom-b.zoom) < 1e-9
}

fn test_zoom_anchor_and_rotated_selection_match_pi() ! {
	data := json2.decode[BoardReplay]($embed_file('@VMODROOT/hashish/internal/dashboard/testdata/pi-board.json').to_string(), strict:true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.views.len == 9 && data.drawings.len == 56
	for v in data.views {
		mut c := board_fit(v.region,v.width,v.height)!
		check_camera(c,v.initial)
		assert v.moves.len == 9
		for m in v.moves {
			x,y := c.point(m.point[0],m.point[1])!
			assert math.abs(x-m.board[0]) < 1e-7 && math.abs(y-m.board[1]) < 1e-7
			zoom := c.zoom_at(m.factor,m.point[0],m.point[1])!
			check_camera(zoom,m.zoom)
			bx,by := zoom.point(m.point[0],m.point[1])!
			assert math.abs(x-bx) < 1e-7 && math.abs(y-by) < 1e-7
			c = zoom.pan(m.dx,m.dy)!
			check_camera(c,m.after)
		}
	}
	for d in data.drawings {
		s := BoardShape{d.box,d.kind,d.filled,d.path}
		a := board_bounds([s.box])!
		b := d.bounds
		assert [a.x-b.x,a.y-b.y,a.w-b.w,a.h-b.h].all(math.abs(it)<1e-7)
		for i, c in s.box.corners()! {
			assert math.abs(c[0]-d.corners[i][0]) < 1e-7 && math.abs(c[1]-d.corners[i][1]) < 1e-7
		}
		for i,r in data.regions { assert s.box.meets(r)! == d.visible[i] }
		assert d.points.len == 9
		for i,p in d.points { assert s.touches(p[0],p[1],1.5)! == d.hits[i] }
	}
}

fn test_bad_view_does_not_select_an_unrelated_item() ! {
	for f in [math.nan(),math.inf(1),math.inf(-1),-0.1] {
		if _ := board_fit(BoardRect{},f,100) { assert false }
		if _ := BoardCamera{zoom:1}.zoom_at(f,0,0) { assert false }
		if _ := BoardCamera{zoom:f}.pan(1,1) { assert false }
		if _ := BoardShape{kind:'text'}.touches(1,1,f) { assert false }
	}
	for s in [BoardShape{kind:'line',path:[1.0,0.0]},BoardShape{kind:'pencil',path:[0.0]},
		BoardShape{kind:'ellipse',box:BoardRect{w:-4}},BoardShape{kind:'unknown'}] {
		if _ := s.touches(0,0,0) { assert false }
	}
	assert board_bounds([])! == BoardRect{}
	assert board_bounds([BoardRect{x:-2,y:-3,w:1,h:1},BoardRect{w:1,h:2}])! == BoardRect{x:-2,y:-3,w:3,h:5}
}
