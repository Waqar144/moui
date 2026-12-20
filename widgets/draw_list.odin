package widgets

import clay "deps:clay"

// Draw_List: what one Clay element draws, as a flat list of rects, text runs and images placed
// relative to the element's top-left corner. The element is a `clay.Custom` box (its size comes
// from the layout); renderers replay the list at the element's position. Lets a widget draw many
// pieces (rich text lines, carets, selections) with one Clay element instead of one per piece.
//
// Every Clay custom element in a host using these widgets carries a ^Draw_List. Lists and their
// strings must live until the frame is rendered: build them in `context.temp_allocator`.

Draw_Rect :: struct {
	x, y, w, h: f32,
	color:      clay.Color,
	radius:     f32, // corner radius, 0 = square
}

// One run of text; (x, y) is the top-left corner of its line box, as in a Clay text command.
Draw_Text :: struct {
	x, y:  f32,
	text:  string,
	font:  u16,
	size:  u16,
	color: clay.Color,
}

// An image scaled into the rect; `image` is the host's image data (like Clay's imageData).
Draw_Image :: struct {
	x, y, w, h: f32,
	image:      rawptr,
}

// An anti-aliased vector checkmark centred in the rect.
Draw_Checkmark :: struct {
	x, y, w, h: f32,
	color:      clay.Color,
}

// A soft drop shadow behind a rounded rect.
Draw_Shadow :: struct {
	x, y, w, h: f32,
	radius:     f32,
	blur:       f32,
	offset_y:   f32,
	color:      clay.Color,
}

Draw_Op :: union {
	Draw_Rect,
	Draw_Text,
	Draw_Image,
	Draw_Checkmark,
	Draw_Shadow,
}

Draw_List :: struct {
	ops: [dynamic]Draw_Op,
}

draw_list_make :: proc(allocator := context.temp_allocator) -> ^Draw_List {
	l := new(Draw_List, allocator)
	l.ops = make([dynamic]Draw_Op, allocator)
	return l
}

draw_rect :: proc(l: ^Draw_List, x, y, w, h: f32, color: clay.Color, radius: f32 = 0) {
	if w <= 0 || h <= 0 || color.a <= 0 {return}
	append(&l.ops, Draw_Rect{x, y, w, h, color, radius})
}

draw_text :: proc(l: ^Draw_List, x, y: f32, text: string, font: u16, size: u16, color: clay.Color) {
	if text == "" {return}
	append(&l.ops, Draw_Text{x, y, text, font, size, color})
}

draw_image :: proc(l: ^Draw_List, x, y, w, h: f32, image: rawptr) {
	if image == nil || w <= 0 || h <= 0 {return}
	append(&l.ops, Draw_Image{x, y, w, h, image})
}

draw_checkmark :: proc(l: ^Draw_List, x, y, w, h: f32, color: clay.Color) {
	if w <= 0 || h <= 0 || color.a <= 0 {return}
	append(&l.ops, Draw_Checkmark{x, y, w, h, color})
}

draw_shadow :: proc(l: ^Draw_List, x, y, w, h, radius, blur, offset_y: f32, color: clay.Color) {
	if w <= 0 || h <= 0 || blur <= 0 || color.a <= 0 {return}
	append(&l.ops, Draw_Shadow{x, y, w, h, radius, blur, offset_y, color})
}

// The element config that makes a Clay element draw `l`.
draw_list_custom :: proc(l: ^Draw_List) -> clay.CustomElementConfig {
	return {customData = l}
}

// The list of a Clay custom render command (nil if it has none).
draw_list_of :: proc(cmd: ^clay.RenderCommand) -> ^Draw_List {
	if cmd.commandType != .Custom {return nil}
	return (^Draw_List)(cmd.renderData.custom.customData)
}
