package testkit

import "core:unicode/utf8"

// The fake text measurer: no fonts, fully deterministic.
//   width  = runes * size * CHAR_W
//   height = size * LINE_H        (Clay's line height for a text element; not rounded)
// A 14 px string of 10 runes is 70 px wide and 17.5 px high. Both Clay and `widgets.text_measurer`
// use it once a harness is open (`h_open`).
CHAR_W :: f32(0.5)
LINE_H :: f32(1.25)

measure :: proc(font_id: u16, size: u16, text: string) -> f32 {
	return f32(utf8.rune_count_in_string(text)) * f32(size) * CHAR_W
}

line_height :: proc(size: u16) -> f32 {
	return f32(size) * LINE_H
}
