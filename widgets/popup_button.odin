package widgets

import clay "deps:clay"

// Pop-up button: the chosen option's label and a chevron; a click asks the host to open its
// option menu (menu_panel anchored to `id`, menu_item rows). The host owns which menu is open.
Popup_Button_Style :: struct {
	font:         Text_Font,
	chevron_font: Text_Font, // the chevron glyph's font (an icon font)
	fg:           clay.Color,
	fg_hover:     clay.Color,
	chevron:      clay.Color,
	bg:           clay.Color, // {} = borderless
	bg_hover:     clay.Color,
	bg_press:     clay.Color, // under the pointer with the button held, or its menu open
	border:       clay.Color, // {} = none
	radius:       f32,
	height:       f32,
	pad_x:        u16,
	gap:          u16, // between the label and the chevron
}

// `open`: its menu is showing (drawn pressed). `chevron`: the glyph in st.chevron_font.
popup_button :: proc(
	st: Popup_Button_Style,
	i: ^Input,
	id: clay.ElementId,
	label: string,
	chevron: string,
	open := false,
	width := clay.SizingAxis{},
) -> (
	clicked, hovered: bool,
) {
	hovered = clay.PointerOver(id)
	bg := st.bg_hover if hovered else st.bg
	if open || (hovered && i.mouse_down) {bg = st.bg_press}
	fg := st.fg_hover if hovered || open else st.fg
	if clay.UI(id)(
	{
		layout = {
			sizing = {width, clay.SizingFixed(st.height)},
			padding = {st.pad_x, st.pad_x, 0, 0},
			childGap = st.gap,
			childAlignment = {y = .Center},
		},
		backgroundColor = bg,
		cornerRadius = clay.CornerRadiusAll(st.radius),
		border = {color = st.border, width = clay.BorderOutside(1 if st.border != {} else 0)},
	},
	) {
		if hovered {clicked = i.clicked}
		clay.Text(
			label,
			{fontId = st.font.id, fontSize = st.font.size, textColor = fg, lineHeight = u16(st.font.line_h), wrapMode = .None},
		)
		if width.type != .Fit {
			if clay.UI()({layout = {sizing = {width = clay.SizingGrow()}}}) {}
		}
		clay.Text(
			chevron,
			{
				fontId = st.chevron_font.id,
				fontSize = st.chevron_font.size,
				textColor = st.chevron,
				lineHeight = u16(st.height),
				wrapMode = .None,
			},
		)
	}
	return
}
