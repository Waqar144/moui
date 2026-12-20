package widgets

import clay "deps:clay"

// Pill toggle switch (on/off). Returns (toggled, hovered); the caller owns the boolean state
// and sets the mouse cursor when hovered.
Toggle_Style :: struct {
	track_off:       clay.Color,
	track_on:        clay.Color,
	track_off_hover: clay.Color, // {} = track_off
	track_on_hover:  clay.Color, // {} = track_on
	thumb:           clay.Color,
	disabled_track:  clay.Color,
	disabled_thumb:  clay.Color,
	width:           f32,
	height:          f32,
	pad:             u16,
}

toggle_switch :: proc(
	st: Toggle_Style,
	i: ^Input,
	id: clay.ElementId,
	on: bool,
	enabled := true,
) -> (
	toggled, hovered: bool,
) {
	hovered = enabled && clay.PointerOver(id)
	track := st.track_on if on else st.track_off
	if hovered {
		if on && st.track_on_hover != {} {track = st.track_on_hover}
		if !on && st.track_off_hover != {} {track = st.track_off_hover}
	}
	thumb := st.thumb
	if !enabled {
		track = st.disabled_track
		thumb = st.disabled_thumb
	}
	thumb_d := max(st.height - f32(2 * st.pad), 1)
	if clay.UI(id)(
	{
		layout = {
			sizing = {clay.SizingFixed(st.width), clay.SizingFixed(st.height)},
			padding = clay.PaddingAll(st.pad),
			childAlignment = {.Right if on else .Left, .Center},
		},
		backgroundColor = track,
		cornerRadius = clay.CornerRadiusAll(st.height / 2),
	},
	) {
		if hovered {toggled = i.clicked}
		if clay.UI()(
		{
			layout = {sizing = {clay.SizingFixed(thumb_d), clay.SizingFixed(thumb_d)}},
			backgroundColor = thumb,
			cornerRadius = clay.CornerRadiusAll(thumb_d / 2),
		},
		) {}
	}
	return
}
