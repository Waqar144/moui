package widgets

// Fade-in and slide-in of things shown without an open state of their own (popups, menus,
// modals, side panels), over a host-owned anim.Animator (anim.animator_frame once per frame;
// anim.busy says when to keep rendering). Call in every frame the thing is shown, with an id
// stable while it is: hidden for a frame, it animates in anew. A fade is the element's
// overlayColor, which the backend draws as opacity of the element and everything inside it.

import "gui:anim"
import clay "deps:clay"

POPUP_FADE_S :: 0.12
SLIDE_PANEL_S :: 0.2

// overlayColor of an element drawn at `opacity` (0..1) with everything inside it.
overlay_opacity :: proc(opacity: f32) -> clay.Color {
	return {0, 0, 0, 255 * (1 - clamp(opacity, 0, 1))}
}

// overlayColor of popup `id` while it fades in ({} once opaque).
popup_fade :: proc(a: ^anim.Animator, id: clay.ElementId) -> clay.Color {
	p := anim.fade(a, id.id, POPUP_FADE_S)
	if p >= 1 {return {}}
	return overlay_opacity(p)
}

// x offset of panel `id` in a slot `w` wide: w when it just appeared, easing to 0.
slide_panel_offset :: proc(a: ^anim.Animator, id: clay.ElementId, w: f32) -> f32 {
	return (1 - anim.fade(a, id.id, SLIDE_PANEL_S)) * w
}
