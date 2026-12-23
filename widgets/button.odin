package widgets

import clay "deps:clay"

// Buttons: the click helper (call inside an open Clay element), a text button and a square
// icon button. Styles come from the host; the widgets return `clicked`/`hovered` and never
// set the mouse cursor.

// Call inside an open Clay element. hovered: the pointer is over it (previous frame's hit
// test, clay.Hovered()); clicked: hovered and the left button was pressed this frame.
pressed :: proc(i: ^Input) -> (clicked, hovered: bool) {
	hovered = clay.Hovered()
	clicked = hovered && i.clicked
	return
}

Button_Style :: struct {
	font:        Text_Font,
	bg:          clay.Color,
	bg_hover:    clay.Color,
	bg_press:    clay.Color, // under the pointer with the button held ({} = bg_hover)
	fg:          clay.Color,
	border:      clay.Color, // {} = no visible border
	border_w:    u16, // border width in px (0 or 1 today)
	disabled_bg: clay.Color,
	disabled_fg: clay.Color,
	radius:      f32,
	height:      f32,
	pad_x:       u16,
	icon_font:   Text_Font, // the font of an icon before the label (button `icon`)
	icon_fg:     clay.Color, // {} = fg
	icon_gap:    u16, // between the icon and the label
}

// Text button with a centred label; width Fit by default. A disabled button ignores the pointer
// and is drawn muted. hovered is the previous frame's hit test, so the background is known
// before the element opens. `icon`: optional glyph (text in st.icon_font) before the label.
button :: proc(
	st: Button_Style,
	i: ^Input,
	id: clay.ElementId,
	label: string,
	width := clay.SizingAxis{},
	enabled := true,
	icon := "",
) -> (
	clicked, hovered: bool,
) {
	hovered = enabled && clay.PointerOver(id) // previous frame's hit test, as clay.Hovered()
	bg, fg, border := st.bg_hover if hovered else st.bg, st.fg, st.border
	icon_fg := st.icon_fg if st.icon_fg != {} else fg
	if hovered && i.mouse_down && st.bg_press != {} {bg = st.bg_press}
	if !enabled {bg, fg, icon_fg, border = st.disabled_bg, st.disabled_fg, st.disabled_fg, {}}
	if clay.UI(id)(
	{
		layout = {
			sizing = {width, clay.SizingFixed(st.height)},
			padding = {st.pad_x, st.pad_x, 0, 0},
			childGap = st.icon_gap,
			childAlignment = {.Center, .Center},
		},
		backgroundColor = bg,
		cornerRadius = clay.CornerRadiusAll(st.radius),
		border = {color = border, width = clay.BorderOutside(st.border_w)},
	},
	) {
		if hovered {clicked = i.clicked}
		if icon != "" {
			clay.Text(
				icon,
				{
					fontId = st.icon_font.id,
					fontSize = st.icon_font.size,
					textColor = icon_fg,
					lineHeight = u16(st.icon_font.line_h),
					wrapMode = .None,
				},
			)
		}
		clay.Text(
			label,
			{fontId = st.font.id, fontSize = st.font.size, textColor = fg, lineHeight = u16(st.font.line_h), wrapMode = .None},
		)
	}
	return
}

Icon_Button_Style :: struct {
	font:     Text_Font, // the glyph's font; line_h is used as the text lineHeight
	fg:       clay.Color,
	fg_hover: clay.Color,
	bg:       clay.Color,
	bg_hover: clay.Color,
	bg_press: clay.Color, // under the pointer with the button held ({} = bg_hover)
	radius:   f32,
}

// Square button of `size` with one glyph (an icon-font character or any short text) centred.
icon_button :: proc(
	st: Icon_Button_Style,
	i: ^Input,
	id: clay.ElementId,
	glyph: string,
	size: f32,
) -> (
	clicked, hovered: bool,
) {
	// PointerOver(id), not clay.Hovered(): before clay.UI(id) opens, Hovered() asks about the parent.
	over := clay.PointerOver(id)
	bg := st.bg_hover if over else st.bg
	if over && i.mouse_down && st.bg_press != {} {bg = st.bg_press}
	if clay.UI(id)(
	{
		layout = {sizing = {clay.SizingFixed(size), clay.SizingFixed(size)}, childAlignment = {.Center, .Center}},
		backgroundColor = bg,
		cornerRadius = clay.CornerRadiusAll(st.radius),
	},
	) {
		clicked, hovered = pressed(i)
		clay.Text(
			glyph,
			{
				fontId = st.font.id,
				fontSize = st.font.size,
				textColor = st.fg_hover if hovered else st.fg,
				lineHeight = u16(st.font.line_h),
				wrapMode = .None,
			},
		)
	}
	return
}
