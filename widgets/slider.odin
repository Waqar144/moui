package widgets

import clay "deps:clay"

// Horizontal slider: a thin track, its filled part up to the value and a round knob. Pressing on
// it, or dragging with the button held over it, moves the value to the pointer. The value is a
// fraction 0..1; the host owns it and rounds it to its own steps.
Slider_Style :: struct {
	track:     clay.Color,
	fill:      clay.Color,
	knob:      clay.Color,
	knob_edge: clay.Color, // hairline around the knob ({} = none)
	height:    f32, // the hit area
	track_h:   f32,
	knob_d:    f32,
}

slider :: proc(
	st: Slider_Style,
	i: ^Input,
	id: clay.ElementId,
	value: f32,
	width := clay.SizingAxis{},
) -> (
	next: f32,
	changed, hovered: bool,
) {
	v := clamp(value, 0, 1)
	next = v
	hovered = clay.PointerOver(id)
	// The knob travels between half its size from each end (the previous frame's box).
	box := clay.GetElementData(id).boundingBox
	if hovered && (i.clicked || i.mouse_down) && box.width > st.knob_d {
		next = clamp((i.mouse.x - box.x - st.knob_d / 2) / (box.width - st.knob_d), 0, 1)
		changed = next != v
	}
	travel := max(box.width - st.knob_d, 0)
	// A row, no floating knob (a floating child would need the host's zIndex): the filled
	// track up to the knob, the knob, the rest of the track.
	if clay.UI(id)(
	{layout = {sizing = {width, clay.SizingFixed(st.height)}, childAlignment = {y = .Center}}},
	) {
		r := st.track_h / 2
		if clay.UI()(
		{
			layout = {sizing = {clay.SizingFixed(next * travel), clay.SizingFixed(st.track_h)}},
			backgroundColor = st.fill,
			cornerRadius = {topLeft = r, bottomLeft = r},
		},
		) {}
		if clay.UI()(
		{
			layout = {sizing = {clay.SizingFixed(st.knob_d), clay.SizingFixed(st.knob_d)}},
			backgroundColor = st.knob,
			cornerRadius = clay.CornerRadiusAll(st.knob_d / 2),
			border = {color = st.knob_edge, width = clay.BorderOutside(1 if st.knob_edge != {} else 0)},
		},
		) {}
		if clay.UI()(
		{
			layout = {sizing = {clay.SizingGrow(), clay.SizingFixed(st.track_h)}},
			backgroundColor = st.track,
			cornerRadius = {topRight = r, bottomRight = r},
		},
		) {}
	}
	return
}
