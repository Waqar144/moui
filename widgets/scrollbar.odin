package widgets

import clay "deps:clay"

// Overlay scrollbar of a vertical Clay scroll container: a draggable thumb that shows while the
// container scrolls or the pointer moves over it, then fades out. It takes no layout space.
//
// The host keeps one Scrollbar per container. Per frame: scrollbar_input before anything else
// reads the click (captured: the press is the thumb's), then scrollbar_view in the layout. While
// idle, redraw at scrollbar_next_wake and keep rendering while scrollbar_busy.

SCROLLBAR_HOLD_S :: 0.8 // shown this long after the last activity ...
SCROLLBAR_FADE_S :: 0.25 // ... then fades out
@(private = "file")
HIT_SLOP :: 1 // px around the thumb that still grab it

Scrollbar_Style :: struct {
	thumb:     clay.Color,
	thumb_hot: clay.Color, // hovered or dragged
	width:     f32, // 0 = no scrollbar
	min_len:   f32, // shortest thumb
	margin:    f32, // above and below the track
	offset_x:  f32, // thumb's right edge from the container's (> 0: outside of it)
}

Scrollbar :: struct {
	now:       f64, // Input.time of the last scrollbar_input
	active_at: f64, // last scroll or pointer move over the container (0 = never)
	pos:       f32, // scroll position of the last view
	laid_out:  bool, // the last view had a thumb (visible or faded out)
	hot:       bool, // the pointer is on the thumb
	dragging:  bool,
	grab:      f32, // dragging: pointer y from the thumb's top
}

// The thumb element of container `id`.
scrollbar_thumb_id :: proc(id: clay.ElementId) -> clay.ElementId {
	return clay.ID("scrollbar_thumb", id.id)
}

// Thumb top (from the container's top) and length for `pos` px scrolled of `content` px shown
// through `view` px. ok = false: nothing to scroll, or no room for a thumb.
scrollbar_thumb :: proc(st: Scrollbar_Style, view, content, pos: f32) -> (y, len: f32, ok: bool) {
	track := view - 2 * st.margin
	if content <= view || track <= st.min_len {return}
	len = max(track * view / content, st.min_len)
	y = st.margin + (track - len) * clamp(pos / (content - view), 0, 1)
	return y, len, true
}

// Hover and dragging of the thumb, on the previous frame's layout; a drag moves the container.
// captured: the mouse belongs to the thumb this frame, nothing below may act on it.
scrollbar_input :: proc(st: Scrollbar_Style, b: ^Scrollbar, id: clay.ElementId, i: ^Input) -> (captured: bool) {
	b.now = i.time
	b.hot = false
	d := clay.GetScrollContainerData(id)
	if !b.laid_out || !d.found {
		b.dragging = false
		return
	}
	box := clay.GetElementData(id).boundingBox
	thumb := clay.GetElementData(scrollbar_thumb_id(id)).boundingBox
	b.hot = in_box(i.mouse, thumb, HIT_SLOP)
	if i.clicked && b.hot {b.dragging, b.grab = true, i.mouse.y - thumb.y}
	captured = b.dragging
	if b.dragging && i.mouse_down {
		view, content := d.scrollContainerDimensions.height, d.contentDimensions.height
		if _, len, ok := scrollbar_thumb(st, view, content, 0); ok {
			travel := view - 2 * st.margin - len
			y := i.mouse.y - b.grab - box.y - st.margin
			if travel > 0 {d.scrollPosition.y = -clamp(y / travel, 0, 1) * (content - view)}
		}
	}
	if !i.mouse_down {b.dragging = false}
	if captured || b.hot || (i.mouse_moved && in_box(i.mouse, box, 0)) {b.active_at = i.time}
	return
}

// Declares the thumb over container `id`, which must be laid out in the same frame; call it
// anywhere in the layout. `view`, `content`, `pos`: as for scrollbar_thumb, of this frame.
scrollbar_view :: proc(st: Scrollbar_Style, b: ^Scrollbar, id: clay.ElementId, view, content, pos: f32) {
	y, len, ok := scrollbar_thumb(st, view, content, pos)
	b.laid_out = ok && st.width > 0
	if !b.laid_out {
		b.pos, b.active_at = pos, 0
		return
	}
	if pos != b.pos {b.pos, b.active_at = pos, b.now}
	color := st.thumb_hot if b.hot || b.dragging else st.thumb
	color.a *= scrollbar_opacity(b, b.now)
	// Faded out it stays in the layout, so that the pointer finds it.
	if clay.UI(scrollbar_thumb_id(id))(
	{
		layout = {sizing = {clay.SizingFixed(st.width), clay.SizingFixed(len)}},
		backgroundColor = color,
		cornerRadius = clay.CornerRadiusAll(st.width / 2),
		floating = {
			attachTo = .ElementWithId,
			parentId = id.id,
			attachment = {element = .RightTop, parent = .RightTop},
			offset = {st.offset_x, y},
			pointerCaptureMode = .Passthrough, // the wheel over it scrolls the container
		},
	},
	) {}
}

// 1 while shown, falling to 0 over the fade.
scrollbar_opacity :: proc(b: ^Scrollbar, now: f64) -> f32 {
	if b.hot || b.dragging {return 1}
	if b.active_at == 0 {return 0}
	return f32(1 - clamp((now - b.active_at - SCROLLBAR_HOLD_S) / SCROLLBAR_FADE_S, 0, 1))
}

// Fading out: render another frame.
scrollbar_busy :: proc(b: ^Scrollbar, now: f64) -> bool {
	if b.hot || b.dragging || b.active_at == 0 {return false}
	t := now - b.active_at
	return t >= SCROLLBAR_HOLD_S && t < SCROLLBAR_HOLD_S + SCROLLBAR_FADE_S
}

// When the fade starts (a redraw is due then); ok = false: nothing to wait for.
scrollbar_next_wake :: proc(b: ^Scrollbar, now: f64) -> (at: f64, ok: bool) {
	if b.hot || b.dragging || b.active_at == 0 {return}
	at = b.active_at + SCROLLBAR_HOLD_S
	return at, now < at
}

@(private = "file")
in_box :: proc(p: [2]f32, box: clay.BoundingBox, slop: f32) -> bool {
	return(
		p.x >= box.x - slop &&
		p.x < box.x + box.width + slop &&
		p.y >= box.y - slop &&
		p.y < box.y + box.height + slop \
	)
}
