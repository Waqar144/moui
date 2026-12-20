package widgets

import clay "deps:clay"

// Segmented control: a horizontal pill/track of mutually exclusive labelled options.
// Uses clay.ID(id) for the container and clay.ID(id, u32(idx + 1)) for each segment.
Segmented_Style :: struct {
	font:        Text_Font,
	bg:          clay.Color,
	border:      clay.Color, // {} = no visible border
	active_bg:   clay.Color,
	hover_bg:    clay.Color,
	fg:          clay.Color,
	active_fg:   clay.Color,
	radius:      f32,
	item_radius: f32,
	height:      f32,
	pad:         u16,
	item_pad_x:  u16,
	gap:         u16,
}

segmented_control :: proc(
	st: Segmented_Style,
	i: ^Input,
	id: string,
	labels: []string,
	selected: int,
	width := clay.SizingAxis{},
) -> (
	next: int,
	changed, hovered: bool,
) {
	next = selected
	item_h := max(st.height - f32(2 * st.pad), 1)
	border_w := u16(1) if st.border != {} else u16(0)
	if clay.UI(clay.ID(id))(
	{
		layout = {
			sizing = {width, clay.SizingFixed(st.height)},
			padding = clay.PaddingAll(st.pad),
			childGap = st.gap,
			childAlignment = {.Center, .Center},
		},
		backgroundColor = st.bg,
		cornerRadius = clay.CornerRadiusAll(st.radius),
		border = {color = st.border, width = clay.BorderOutside(border_w)},
	},
	) {
		for label, idx in labels {
			seg_id := clay.ID(id, u32(idx + 1))
			active := idx == selected
			over := clay.PointerOver(seg_id)
			if over {hovered = true}
			bg := st.active_bg if active else (st.hover_bg if over else clay.Color{})
			fg := st.active_fg if active else st.fg
			item_sizing := clay.SizingAxis{type = .Grow} if width.type != .Fit else clay.SizingAxis{}
			if clay.UI(seg_id)(
			{
				layout = {
					sizing = {item_sizing, clay.SizingFixed(item_h)},
					padding = {st.item_pad_x, st.item_pad_x, 0, 0},
					childAlignment = {.Center, .Center},
				},
				backgroundColor = bg,
				cornerRadius = clay.CornerRadiusAll(st.item_radius),
			},
			) {
				if over && i.clicked && idx != selected {
					next = idx
					changed = true
				}
				clay.Text(
					label,
					{
						fontId = st.font.id,
						fontSize = st.font.size,
						textColor = fg,
						lineHeight = u16(st.font.line_h),
						wrapMode = .None,
					},
				)
			}
		}
	}
	return
}
