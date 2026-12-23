package widgets

import "core:unicode/utf8"
import clay "deps:clay"

// Toast: a short text shown over the window for a few seconds, then faded out. The host keeps one
// Toast (plain data, no heap), says where it goes, and renders frames while toast_visible.

TOAST_SECONDS :: 6.0
TOAST_FADE_S :: 1.0 // the end of it, fading out
TOAST_MAX :: 256 // bytes; longer texts are cut

Toast :: struct {
	buf: [TOAST_MAX]u8,
	len: int,
	end: f64, // Input.time when it is gone
}

Toast_Style :: struct {
	popup: Popup_Style,
	font:  Text_Font,
	text:  clay.Color,
	pad_x: u16,
	pad_y: u16,
	max_w: f32, // longer texts wrap; narrower in a window that is not wide enough
	z:     i16,
}

// Shows `text` (copied) from `now` (Input.time) on, in place of the one shown before.
toast_show :: proc(t: ^Toast, now: f64, text: string, seconds := TOAST_SECONDS) {
	n := min(len(text), len(t.buf))
	for n > 0 && n < len(text) && !utf8.rune_start(text[n]) {n -= 1} // do not cut a rune in half
	copy(t.buf[:n], text[:n])
	t.len = n
	t.end = now + seconds
}

// The text and its opacity 0..1 ("" and 0: hidden). Valid until the next toast_show.
toast_text :: proc(t: ^Toast, now: f64) -> (text: string, opacity: f32) {
	left := t.end - now
	if t.len == 0 || left <= 0 {return "", 0}
	return string(t.buf[:t.len]), f32(min(1, left / TOAST_FADE_S))
}

toast_visible :: proc(t: ^Toast, now: f64) -> bool {
	_, opacity := toast_text(t, now)
	return opacity > 0
}

// Lays the toast out, if visible, at `corner` of the window moved by `offset` (its x is also the
// margin kept on both sides of a narrow window). It never takes the pointer.
toast_view :: proc(
	st: Toast_Style,
	t: ^Toast,
	i: ^Input,
	id: clay.ElementId,
	corner: clay.FloatingAttachPointType,
	offset: [2]f32,
) {
	text, opacity := toast_text(t, i.time)
	if opacity <= 0 {return}
	max_w := max(min(st.max_w, i.screen.x - 2 * abs(offset.x)), 0)
	if clay.UI(id)(
	popup_panel(
		st.popup,
		{sizing = {clay.SizingFit({max = max_w}), clay.SizingFit()}, padding = {st.pad_x, st.pad_x, st.pad_y, st.pad_y}},
		{
			attachTo = .Root,
			attachment = {element = corner, parent = corner},
			offset = offset,
			zIndex = st.z,
			pointerCaptureMode = .Passthrough,
		},
		overlay = overlay_opacity(opacity) if opacity < 1 else {},
	),
	) {
		clay.Text(
			text,
			{fontId = st.font.id, fontSize = st.font.size, textColor = st.text, lineHeight = u16(st.font.line_h), wrapMode = .Words},
		)
	}
}
