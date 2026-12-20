package widgets

import clay "deps:clay"

// Dropdown menus: a floating panel just below an anchor element and its items. The layout, the
// anchor and the fade-in overlay come from the host; the look from Menu_Style.

Menu_Style :: struct {
	popup:       Popup_Style,
	width:       f32, // panel width
	padding:     u16, // panel padding
	offset_y:    f32, // gap below the anchor
	z:           i16, // zIndex of the panel
	item_h:      f32, // height of one item row
	item_pad_x:  u16, // horizontal padding of an item
	font:        Text_Font,
	icon_font:   Text_Font, // icon glyphs before an item's label (menu_item `icon`)
	icon_color:  clay.Color,
	icon_gap:    u16, // between an icon and its label
	text:        clay.Color,
	danger:      clay.Color, // items drawn in this colour (destructive actions)
	disabled:    clay.Color, // items that cannot be chosen
	hover_bg:    clay.Color,
	item_radius: f32,
}

// A menu at a point (a context menu): the same panel as menu_panel, free-floating instead of
// anchored below an element. The host clamps `pos` to the window.
menu_at :: proc(st: Menu_Style, pos: [2]f32) -> clay.ElementDeclaration {
	return popup_panel(
		st.popup,
		{
			sizing = {clay.SizingFixed(st.width), clay.SizingFit()},
			layoutDirection = .TopToBottom,
			padding = clay.PaddingAll(st.padding),
		},
		{
			attachTo = .Root,
			attachment = {element = .LeftTop, parent = .LeftTop},
			offset = pos,
			zIndex = st.z,
		},
	)
}

// Dropdown menu just below `anchor`, aligned with its right edge (`right`) or its left edge.
menu_panel :: proc(
	st: Menu_Style,
	anchor: clay.ElementId,
	right: bool,
	overlay := clay.Color{},
) -> clay.ElementDeclaration {
	attach := clay.FloatingAttachPoints{element = .LeftTop, parent = .LeftBottom}
	if right {attach = {element = .RightTop, parent = .RightBottom}}
	return popup_panel(
		st.popup,
		{
			sizing = {clay.SizingFixed(st.width), clay.SizingFit()},
			layoutDirection = .TopToBottom,
			padding = clay.PaddingAll(st.padding),
		},
		{
			attachTo = .ElementWithId,
			parentId = anchor.id,
			attachment = attach,
			offset = {0, st.offset_y},
			zIndex = st.z,
		},
		false,
		overlay,
	)
}

// One row of a menu_panel. `icon`: optional glyph (text in st.icon_font) before the label; a
// danger item draws it in the danger colour. A disabled row is muted and ignores the pointer.
menu_item :: proc(
	st: Menu_Style,
	i: ^Input,
	id: clay.ElementId,
	label: string,
	danger := false,
	icon := "",
	enabled := true,
) -> (
	clicked, hovered: bool,
) {
	// PointerOver(id) is the previous frame's hit test: Clay_Hovered() here would ask about the
	// *parent* (the item's own element is not open yet), making every item look hovered.
	hovered = enabled && clay.PointerOver(id)
	if clay.UI(id)(
	{
		layout = {
			sizing = {clay.SizingGrow(), clay.SizingFixed(st.item_h)},
			padding = {st.item_pad_x, st.item_pad_x, 0, 0},
			childGap = st.icon_gap,
			childAlignment = {y = .Center},
		},
		backgroundColor = st.hover_bg if hovered else clay.Color{},
		cornerRadius = clay.CornerRadiusAll(st.item_radius),
	},
	) {
		if enabled {clicked = hovered && i.clicked}
		if icon != "" {
			clay.Text(
				icon,
				{
					fontId = st.icon_font.id,
					fontSize = st.icon_font.size,
					textColor = st.disabled if !enabled else (st.danger if danger else st.icon_color),
					lineHeight = u16(st.icon_font.line_h),
					wrapMode = .None,
				},
			)
		}
		clay.Text(
			label,
			{
				fontId = st.font.id,
				fontSize = st.font.size,
				textColor = st.disabled if !enabled else (st.danger if danger else st.text),
				lineHeight = u16(st.font.line_h),
				wrapMode = .None,
			},
		)
	}
	return
}
