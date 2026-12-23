package widgets

import clay "deps:clay"

// Tooltip: a small panel with a line of text and an optional muted second line beside an element.
// Call it inside that element while it is hovered. It never takes the pointer.

Tooltip_Style :: struct {
	popup: Popup_Style,
	font:  Text_Font,
	text:  clay.Color,
	muted: clay.Color, // the hint
	pad_x: u16,
	pad_y: u16,
	gap:   f32, // between the element and the tooltip
	z:     i16,
}

Tooltip_Side :: enum u8 {
	Above, // centred
	Above_End, // right edges aligned (elements at the right edge of the window)
	Right, // centred
}

tooltip :: proc(st: Tooltip_Style, text: string, hint := "", side := Tooltip_Side.Above) {
	attach: clay.FloatingAttachPoints
	offset: [2]f32
	switch side {
	case .Above:
		attach, offset = {element = .CenterBottom, parent = .CenterTop}, {0, -st.gap}
	case .Above_End:
		attach, offset = {element = .RightBottom, parent = .RightTop}, {0, -st.gap}
	case .Right:
		attach, offset = {element = .LeftCenter, parent = .RightCenter}, {st.gap, 0}
	}
	if clay.UI()(
	popup_panel(
		st.popup,
		{padding = {st.pad_x, st.pad_x, st.pad_y, st.pad_y}, layoutDirection = .TopToBottom},
		{attachTo = .Parent, attachment = attach, offset = offset, zIndex = st.z, pointerCaptureMode = .Passthrough},
		small = true,
	),
	) {
		cfg := clay.TextElementConfig {
			fontId     = st.font.id,
			fontSize   = st.font.size,
			textColor  = st.text,
			lineHeight = u16(st.font.line_h),
			wrapMode   = .None,
		}
		clay.Text(text, cfg)
		if hint != "" {
			cfg.textColor = st.muted
			clay.Text(hint, cfg)
		}
	}
}
