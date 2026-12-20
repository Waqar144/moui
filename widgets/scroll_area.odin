package widgets

// Scrolling of Clay scroll containers by wheel and touch, smooth (wheel input handed out over the
// following frames, anim.Scroll) and with touch flings (touch.Fling). One Scroll_Area serves
// every container of a window: Clay scrolls the innermost clip element under the pointer even when
// it cannot move along the scroll's axis (a horizontal clip swallowed vertical scrolling over it),
// so the target is picked here: the innermost container under the pointer that can scroll along
// the axis (clip on that axis, content larger than the view). A touch drag and its fling stay with
// the container the drag started in, so content sliding under the finger cannot take it over.
//
// Per frame: scroll_area_input (start, before anything reads the wheel), scroll_area_apply (after
// clay.SetPointerState, before clay.UpdateScrollContainers), scroll_area_stop_at_edge (after layout).

import "gui:anim"
import "gui:touch"
import clay "deps:clay"

Scroll_Area :: struct {
	scroll:       anim.Scroll, // wheel input still to be scrolled
	fling:        touch.Fling, // the content still moving after a touch drag
	touch_lock:   [2]clay.ElementId, // per axis: the container a touch drag (and its fling) scrolls
	touch_locked: bool, // touch_lock is set for the current drag / fling
}

// Start of a frame: replaces i.wheel with this frame's share of the smoothed wheel input (so every
// scroller glides, also ones that scroll themselves) and adds the fling's step to i.touch_scroll.
// A finger on the screen, a click or the wheel stops a fling; a released drag starts one.
scroll_area_input :: proc(s: ^Scroll_Area, i: ^Input) {
	i.wheel = anim.scroll_step(&s.scroll, i.wheel, i.dt)
	if i.touch_down || i.clicked || i.wheel != {} {touch.fling_stop(&s.fling)}
	if i.fling != {} {touch.fling_start(&s.fling, i.fling)}
	if touch.fling_active(s.fling) {i.touch_scroll += touch.fling_step(&s.fling, i.dt)}
}

// The innermost container under the pointer (last frame's layout) that can scroll along `axis`.
scroll_target :: proc(axis: int) -> (id: clay.ElementId, ok: bool) {
	ids := clay.GetPointerOverIds()
	for i := ids.length - 1; i >= 0; i -= 1 {
		d := clay.GetScrollContainerData(ids.internalArray[i])
		if d.found && can_scroll(d, axis) {return ids.internalArray[i], true}
	}
	return {}, false
}

@(private = "file")
can_scroll :: proc(d: clay.ScrollContainerData, axis: int) -> bool {
	if axis == 0 {return d.config.horizontal && d.contentDimensions.width > d.scrollContainerDimensions.width}
	return d.config.vertical && d.contentDimensions.height > d.scrollContainerDimensions.height
}

// How far container `d` can still move along `axis` towards `dir` (> 0: content moves down/right).
@(private = "file")
scroll_room :: proc(d: clay.ScrollContainerData, axis: int, dir: f32) -> f32 {
	pos := d.scrollPosition[axis] // in [-(content - view), 0]
	over := max(d.contentDimensions.height - d.scrollContainerDimensions.height, 0)
	if axis == 0 {over = max(d.contentDimensions.width - d.scrollContainerDimensions.width, 0)}
	return -pos if dir > 0 else pos + over
}

// Before Clay's scroll update (which clamps): moves the target containers by this frame's wheel
// and touch input (px, > 0: content moves down/right). `touch_down`: a finger is on the screen.
scroll_area_apply :: proc(s: ^Scroll_Area, wheel_px, touch_px: [2]f32, touch_down: bool) {
	if !touch_down && !touch.fling_active(s.fling) && touch_px == {} {s.touch_locked = false}
	if touch_px != {} && !s.touch_locked {
		s.touch_locked = true
		for axis in 0 ..< 2 {s.touch_lock[axis], _ = scroll_target(axis)}
	}
	for axis in 0 ..< 2 {
		if wheel_px[axis] != 0 {
			if id, ok := scroll_target(axis); ok {
				d := clay.GetScrollContainerData(id)
				d.scrollPosition[axis] += wheel_px[axis]
			}
		}
		if touch_px[axis] != 0 && s.touch_lock[axis] != {} {
			d := clay.GetScrollContainerData(s.touch_lock[axis])
			if d.found {d.scrollPosition[axis] += touch_px[axis]}
		}
	}
}

// After layout: drops wheel input still pending and stops a fling towards an edge its container
// has already reached, so a big flick against the top or bottom does not keep the app rendering
// while nothing moves. Without a container (a widget that scrolls itself and clamps), the input
// plays out.
scroll_area_stop_at_edge :: proc(s: ^Scroll_Area) {
	for axis in 0 ..< 2 {
		if p := s.scroll.pending[axis]; p != 0 {
			if id, ok := scroll_target(axis); ok && scroll_room(clay.GetScrollContainerData(id), axis, p) < 0.5 {
				s.scroll.pending[axis] = 0
			}
		}
		if v := s.fling.v[axis]; v != 0 {
			d := clay.GetScrollContainerData(s.touch_lock[axis])
			if !s.touch_locked || !d.found || scroll_room(d, axis, v) < 0.5 {s.fling.v[axis] = 0}
		}
	}
}

// Wheel input or a fling is still playing out: render another frame.
scroll_area_busy :: proc(s: ^Scroll_Area) -> bool {
	return anim.scroll_active(s.scroll) || touch.fling_active(s.fling)
}
