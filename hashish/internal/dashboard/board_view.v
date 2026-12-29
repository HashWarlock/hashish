module dashboard

import math

const bad_shape = 'Invalid board geometry'

pub struct BoardRect {
pub:
	x f64
	y f64
	w f64
	h f64
	rotation f64
}

pub struct BoardCamera {
pub:
	x f64
	y f64
	zoom f64
}

pub struct BoardShape {
pub:
	box BoardRect
	kind string
	filled bool
	path []f64
}

fn board_number(v f64) bool {
	return math.is_finite(v) && math.abs(v) <= 1e12
}

fn (r BoardRect) valid() bool {
	return r.w >= 0 && r.h >= 0 && [r.x,r.y,r.w,r.h,r.rotation].all(board_number(it))
}

pub fn board_fit(r BoardRect, width f64, height f64) !BoardCamera {
	if !r.valid() || r.rotation != 0 || !board_number(width) || !board_number(height) ||
		width <= 0 || height <= 0 { return error(bad_shape) }
	scale := math.min(width/math.max(r.w,1.0), height/math.max(r.h,1.0))
	zoom := math.clamp(scale*0.9,0.1,1.0)
	return BoardCamera{r.x + (r.w - width/zoom)/2,r.y + (r.h - height/zoom)/2,zoom}.checked()!
}

fn (c BoardCamera) checked() !BoardCamera {
	if !board_number(c.x) || !board_number(c.y) || !math.is_finite(c.zoom)
		|| c.zoom < 0.1 || c.zoom > 8 { return error(bad_shape) }
	return c
}

pub fn (c BoardCamera) point(sx f64,sy f64) !(f64,f64) {
	c.checked()!
	if !board_number(sx) || !board_number(sy) { return error(bad_shape) }
	return c.x+sx/c.zoom,c.y+sy/c.zoom
}

pub fn (c BoardCamera) zoom_at(factor f64, sx f64, sy f64) !BoardCamera {
	if !board_number(factor) || factor <= 0 { return error(bad_shape) }
	bx,by := c.point(sx,sy)!
	z := math.clamp(c.zoom*factor,0.1,8.0)
	return BoardCamera{bx-sx/z,by-sy/z,z}.checked()!
}

pub fn (c BoardCamera) pan(dx f64,dy f64) !BoardCamera {
	x,y := c.point(-dx,-dy)!
	return BoardCamera{x,y,c.zoom}.checked()!
}

struct Placement {
	x f64
	y f64
	cos f64
	sin f64
	w f64
	h f64
}

fn (r BoardRect) placement() !Placement {
	if !r.valid() { return error(bad_shape) }
	return Placement{r.x+r.w/2,r.y+r.h/2,math.cos(r.rotation),math.sin(r.rotation),r.w,r.h}
}

fn (b Placement) project(u f64,v f64) (f64,f64) {
	dx := (u-0.5)*b.w
	dy := (v-0.5)*b.h
	return b.x+dx*b.cos-dy*b.sin,b.y+dx*b.sin+dy*b.cos
}

pub fn (r BoardRect) corners() ![][]f64 {
	b := r.placement()!
	mut result := [][]f64{}
	for i in 0 .. 4 {
		x,y := b.project(f64(int(i == 1 || i == 2)),f64(int(i >= 2)))
		result << [x,y]
	}
	return result
}

pub fn board_bounds(boxes []BoardRect) !BoardRect {
	if boxes.len == 0 { return BoardRect{} }
	if boxes.len > 65536 { return error(bad_shape) }
	mut left, mut top := math.inf(1),math.inf(1)
	mut right, mut bottom := math.inf(-1),math.inf(-1)
	for box in boxes {
		for point in box.corners()! {
			left = math.min(left,point[0])
			right = math.max(right,point[0])
			top = math.min(top,point[1])
			bottom = math.max(bottom,point[1])
		}
	}
	return BoardRect{left,top,right-left,bottom-top,0}
}

pub fn (r BoardRect) meets(region BoardRect) !bool {
	if !region.valid() || region.rotation != 0 { return error(bad_shape) }
	b := board_bounds([r])!
	return b.x+b.w >= region.x && b.x <= region.x+region.w && b.y+b.h >= region.y && b.y <= region.y+region.h
}

fn (b Placement) stroke(path []f64, px f64, py f64, tolerance f64) !bool {
	if path.len > 65536 || path.len % 2 != 0 || !path.all(board_number(it) && math.abs(it) <= 1e6) {
		return error(bad_shape)
	}
	mut ax, mut ay := 0.0,0.0
	for i := 0; i < path.len; i += 2 {
		bx,by := b.project(path[i],path[i+1])
		if i == 0 { ax = bx; ay = by }
		dx,dy := bx-ax,by-ay
		length := dx*dx+dy*dy
		t := if length == 0 { 0.0 } else { math.clamp(((px-ax)*dx+(py-ay)*dy)/length,0,1) }
		if math.hypot(px-(ax+t*dx),py-(ay+t*dy)) <= tolerance { return true }
		ax,ay = bx,by
	}
	return false
}

pub fn (s BoardShape) touches(px f64, py f64,tolerance f64) !bool {
	if tolerance < 0 || ![px,py,tolerance].all(board_number(it)) { return error(bad_shape) }
	b := s.box.placement()!
	if s.kind == 'line' && s.path.len != 4 { return error(bad_shape) }
	if s.kind in ['line','pencil'] { return b.stroke(s.path,px,py,tolerance)! }
	if s.kind !in ['ellipse','text','rect'] || s.path.len != 0 { return error(bad_shape) }
	dx,dy := px-b.x,py-b.y
	x := b.w/2 + dx*b.cos+dy*b.sin
	y := b.h/2 - dx*b.sin+dy*b.cos
	if x < -tolerance || x > b.w+tolerance || y < -tolerance || y > b.h+tolerance { return false }
	if s.kind == 'text' { return true }
	if s.kind == 'rect' {
		return s.filled || [x,b.w-x,y,b.h-y].any(math.abs(it) <= tolerance)
	}
	rx,ry := math.max(b.w/2,1e-9),math.max(b.h/2,1e-9)
	radial := math.hypot((x-rx)/rx,(y-ry)/ry)
	slack := tolerance/math.min(rx,ry)
	return if s.filled { radial <= 1+slack } else { math.abs(radial-1) <= slack }
}
