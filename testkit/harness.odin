package testkit

// Headless harness for UI tests: Clay with the fake measurer, a synthetic widgets.Input and a
// recording renderer. No window, no fonts. Safe to run in parallel when Clay is compiled with TLS
// (and widgets.text_measurer / widgets.text_box_measurer are @(thread_local)). See docs/TESTING.md.
//
//   h := testkit.h_open(t)                    // closed at the end of the scope
//   h.user = &state                           // optional: what `build` reads
//   testkit.h_frame(h, proc(h: ^testkit.H) {  // declares the Clay elements; h.inp is the input
//   	if clay.UI(clay.ID("root"))({}) {
//   		clay.Text("hello", {fontSize = 14})
//   	}
//   })
//   testing.expect(t, testkit.h_has_text(h, "hello"))
//   testkit.h_click_text(h, "hello")          // frames: move, press, release (re-runs `build`)
//
// Every helper that runs frames re-runs the last `build`. A Clay error (duplicate id, capacity)
// is logged with log.error, which fails the test. Strings returned by queries stay valid until the
// next frame.

import "base:runtime"
import "core:log"
import "core:mem/virtual"
import "core:strings"
import "core:testing"
import "core:unicode/utf8"
import "gui:widgets"
import clay "deps:clay"

DT :: f32(1.0 / 60) // seconds per frame (Input.dt); the clock is `h.time`

// Builds one frame: declares Clay elements. `h.inp` is this frame's input, `h.user` the test's data.
Build :: proc(h: ^H)

// A text command of the last frame.
Text :: struct {
	text: string, // copy, valid until the next frame
	font: u16,
	size: u16,
	box:  clay.BoundingBox,
}

// A rectangle command of the last frame.
Rect :: struct {
	color: clay.Color,
	box:   clay.BoundingBox,
}

// An image command of the last frame; `data` is the element's imageData.
Image :: struct {
	data: rawptr,
	box:  clay.BoundingBox,
}

// A border command of the last frame.
Border :: struct {
	color:         clay.Color,
	corner_radius: clay.CornerRadius,
	width:         clay.BorderWidth,
	box:           clay.BoundingBox,
}

// A checkmark vector command of the last frame.
Checkmark :: struct {
	color: clay.Color,
	box:   clay.BoundingBox,
}

// A soft drop shadow command of the last frame.
Shadow :: struct {
	color:    clay.Color,
	radius:   f32,
	blur:     f32,
	offset_y: f32,
	box:      clay.BoundingBox,
}

H :: struct {
	t:                 ^testing.T,
	user:              rawptr, // for `build`
	inp:               widgets.Input, // input of the frame being (or last) built
	screen:            [2]f32,
	mouse:             [2]f32,
	time:              f64, // seconds, advances DT per frame
	clay_scroll:       bool, // feed the wheel to Clay's scroll containers (default true); false when the code under test scrolls itself
	texts:             [dynamic]Text, // last frame, draw order
	rects:             [dynamic]Rect,
	images:            [dynamic]Image,
	borders:           [dynamic]Border,
	checkmarks:        [dynamic]Checkmark,
	shadows:           [dynamic]Shadow,
	build:             Build,
	ctx:               ^clay.Context,
	mem:               []byte,
	arena:             virtual.Arena, // backs `texts` strings, reset every frame
	logger:            log.Logger, // the test's logger, for Clay's error callback
	prev_measurer:     widgets.Text_Measurer,
	prev_box_measurer: widgets.Text_Box_Measurer,
}

@(deferred_out = h_close)
h_open :: proc(t: ^testing.T, screen := [2]f32{800, 600}) -> ^H {
	h := new(H)
	h^ = {
		t                 = t,
		screen            = screen,
		clay_scroll       = true,
		logger            = context.logger,
		prev_measurer     = widgets.text_measurer,
		prev_box_measurer = widgets.text_box_measurer,
	}
	_ = virtual.arena_init_growing(&h.arena)
	widgets.text_measurer = measure
	widgets.text_box_measurer = proc(font_id: u16, size: u16) -> f32 {return line_height(size)}
	h.mem = make([]byte, int(clay.MinMemorySize()))
	arena := clay.CreateArenaWithCapacityAndMemory(uint(len(h.mem)), raw_data(h.mem))
	h.ctx = clay.Initialize(arena, {screen.x, screen.y}, {handler = clay_error, userData = h})
	clay.SetMeasureTextFunction(clay_measure, nil)
	return h
}

h_close :: proc(h: ^H) {
	// Clay's current context lives in h.mem: clear it before freeing.
	clay.SetCurrentContext(nil)
	delete(h.mem)
	delete(h.texts)
	delete(h.rects)
	delete(h.images)
	delete(h.borders)
	delete(h.checkmarks)
	delete(h.shadows)
	virtual.arena_destroy(&h.arena)
	widgets.text_measurer = h.prev_measurer
	widgets.text_box_measurer = h.prev_box_measurer
	free(h)
}

@(private = "file")
clay_error :: proc "c" (err: clay.ErrorData) {
	context = runtime.default_context()
	h := (^H)(err.userData)
	context.logger = h.logger
	log.errorf("clay: %v: %s", err.errorType, string(err.errorText.chars[:err.errorText.length]))
}

@(private = "file")
clay_measure :: proc "c" (
	text: clay.StringSlice,
	config: ^clay.TextElementConfig,
	userData: rawptr,
) -> clay.Dimensions {
	context = runtime.default_context()
	return {measure(config.fontId, config.fontSize, string(text.chars[:text.length])), line_height(config.fontSize)}
}

// ---------------------------------------------------------------------------
// Frames
// ---------------------------------------------------------------------------

// Runs one frame without events. A non-nil `build` replaces the stored one.
h_frame :: proc(h: ^H, build: Build = nil) {
	if build != nil {h.build = build}
	frame(h, {})
}

// `ev`: the events of the frame (clicked, wheel, keys, ...); time, dt, screen, mouse and focus are filled in.
@(private = "file")
frame :: proc(h: ^H, ev: widgets.Input) {
	h.inp = ev
	h.inp.time = h.time
	h.inp.dt = DT
	h.inp.screen = h.screen
	h.inp.mouse = h.mouse
	h.inp.focused = true
	clay.SetCurrentContext(h.ctx)
	clay.SetLayoutDimensions({h.screen.x, h.screen.y})
	clay.SetPointerState(h.mouse, ev.mouse_down)
	clay.UpdateScrollContainers(false, ev.wheel if h.clay_scroll else {}, DT)
	clay.BeginLayout()
	if h.build != nil {h.build(h)}
	commands := clay.EndLayout(DT)
	record(h, &commands)
	h.time += f64(DT)
}

@(private = "file")
record :: proc(h: ^H, commands: ^clay.ClayArray(clay.RenderCommand)) {
	clear(&h.texts)
	clear(&h.rects)
	clear(&h.images)
	clear(&h.borders)
	clear(&h.checkmarks)
	clear(&h.shadows)
	virtual.arena_free_all(&h.arena)
	a := virtual.arena_allocator(&h.arena)
	for i in 0 ..< commands.length {
		cmd := clay.RenderCommandArray_Get(commands, i)
		#partial switch cmd.commandType {
		case .Rectangle:
			if cmd.userData != nil {
				sh := (^widgets.Panel_Shadow)(cmd.userData)
				if sh.color.a > 0 && sh.blur > 0 {
					append(&h.shadows, Shadow{sh.color, cmd.renderData.rectangle.cornerRadius.topLeft, sh.blur, sh.offset_y, cmd.boundingBox})
				}
			}
			append(&h.rects, Rect{cmd.renderData.rectangle.backgroundColor, cmd.boundingBox})
		case .Image:
			append(&h.images, Image{cmd.renderData.image.imageData, cmd.boundingBox})
		case .Border:
			bd := cmd.renderData.border
			append(&h.borders, Border{bd.color, bd.cornerRadius, bd.width, cmd.boundingBox})
		case .Custom:
			if l := widgets.draw_list_of(cmd); l != nil {
				ox, oy := cmd.boundingBox.x, cmd.boundingBox.y
				for o in l.ops {
					switch v in o {
					case widgets.Draw_Rect:
						append(&h.rects, Rect{v.color, {ox + v.x, oy + v.y, v.w, v.h}})
					case widgets.Draw_Text:
						text := strings.clone(v.text, a)
						append(&h.texts, Text{text, v.font, v.size, {ox + v.x, oy + v.y, measure(v.font, v.size, v.text), line_height(v.size)}})
					case widgets.Draw_Image:
						append(&h.images, Image{v.image, {ox + v.x, oy + v.y, v.w, v.h}})
					case widgets.Draw_Checkmark:
						append(&h.checkmarks, Checkmark{v.color, {ox + v.x, oy + v.y, v.w, v.h}})
					case widgets.Draw_Shadow:
						append(&h.shadows, Shadow{v.color, v.radius, v.blur, v.offset_y, {ox + v.x, oy + v.y, v.w, v.h}})
					}
				}
			}
		case .Text:
			td := cmd.renderData.text
			// The copy reads every byte, like a real renderer: a dangling string crashes here.
			text := strings.clone(string(td.stringContents.chars[:td.stringContents.length]), a)
			append(&h.texts, Text{text, td.fontId, td.fontSize, cmd.boundingBox})
		}
	}
}

// ---------------------------------------------------------------------------
// Input (each helper runs the frames it needs)
// ---------------------------------------------------------------------------

h_move :: proc(h: ^H, pos: [2]f32) {
	h.mouse = pos
	frame(h, {mouse_moved = true})
}

// Move, press, release at `pos`.
h_click_at :: proc(h: ^H, pos: [2]f32) {
	h_move(h, pos)
	frame(h, {clicked = true, mouse_down = true, any_button_down = true})
	frame(h, {})
}

// Clicks the centre of element `id`. Fails the test if the last frame has no such element.
h_click :: proc(h: ^H, id: clay.ElementId, loc := #caller_location) -> bool {
	box, ok := h_element(h, id)
	if !testing.expectf(h.t, ok, "element %q not found", id.stringId.chars[:id.stringId.length], loc = loc) {return false}
	h_click_at(h, center(box))
	return true
}

// Clicks the centre of the first drawn text containing `text`. Fails the test if there is none.
h_click_text :: proc(h: ^H, text: string, loc := #caller_location) -> bool {
	box, ok := h_find_text(h, text)
	if !testing.expectf(h.t, ok, "text %q not drawn; drawn: %q", text, h_texts(h), loc = loc) {return false}
	h_click_at(h, center(box))
	return true
}

// Drags with the left button from `from` to `to` (4 moves in between), then releases.
h_drag :: proc(h: ^H, from, to: [2]f32) {
	h_move(h, from)
	frame(h, {clicked = true, mouse_down = true, any_button_down = true})
	for i in 1 ..= 4 {
		h.mouse = from + (to - from) * (f32(i) / 4)
		frame(h, {mouse_moved = true, mouse_down = true, any_button_down = true})
	}
	frame(h, {})
}

// Moves the mouse to `pos` (if it is elsewhere: Clay hit-tests with the previous frame), then one
// wheel frame. Like SDL: positive dy scrolls up (content moves down). Clay's scroll containers
// move 10 px per unit of dy.
h_wheel_at :: proc(h: ^H, dy: f32, pos: [2]f32) {
	if h.mouse != pos {h_move(h, pos)}
	frame(h, {wheel = {0, dy}})
}

// Mouse wheel over the centre of element `id`. Fails the test if it is not there.
h_wheel_over :: proc(h: ^H, dy: f32, id: clay.ElementId, loc := #caller_location) -> bool {
	box, ok := h_element(h, id)
	if !testing.expectf(h.t, ok, "element %q not found", id.stringId.chars[:id.stringId.length], loc = loc) {return false}
	h_wheel_at(h, dy, center(box))
	return true
}

h_wheel :: proc {
	h_wheel_at,
	h_wheel_over,
}

// One frame with key `k` pressed. `ctrl` sets Input.word too (word movement), as on non-Mac hosts.
h_key :: proc(h: ^H, k: widgets.Key, shift := false, ctrl := false) {
	frame(h, {keys = {k}, shift = shift, ctrl = ctrl, word = ctrl})
}

// Types `text` (frames of up to MAX_INPUT_CHARS runes).
h_type :: proc(h: ^H, text: string) {
	rest := text
	for len(rest) > 0 {
		ev: widgets.Input
		n := 0
		for r in rest {
			if ev.n_chars == widgets.MAX_INPUT_CHARS {break}
			ev.chars[ev.n_chars] = r
			ev.n_chars += 1
			n += utf8.rune_size(r)
		}
		rest = rest[n:]
		frame(h, ev)
	}
}

@(private = "file")
center :: proc(b: clay.BoundingBox) -> [2]f32 {
	return {b.x + b.width / 2, b.y + b.height / 2}
}

// ---------------------------------------------------------------------------
// Queries (about the last frame)
// ---------------------------------------------------------------------------

// Box of the first drawn text containing `text`.
h_find_text :: proc(h: ^H, text: string) -> (box: clay.BoundingBox, ok: bool) {
	for d in h.texts {
		if strings.contains(d.text, text) {return d.box, true}
	}
	return {}, false
}

h_has_text :: proc(h: ^H, text: string) -> bool {
	_, ok := h_find_text(h, text)
	return ok
}

// All drawn texts in draw order (the slice is temp-allocated, the strings are valid until the next frame).
h_texts :: proc(h: ^H) -> []string {
	out := make([]string, len(h.texts), context.temp_allocator)
	for d, i in h.texts {out[i] = d.text}
	return out
}

h_element :: proc(h: ^H, id: clay.ElementId) -> (box: clay.BoundingBox, ok: bool) {
	clay.SetCurrentContext(h.ctx)
	el := clay.GetElementData(id)
	return el.boundingBox, bool(el.found)
}

// Position and sizes of a scroll container (`scroll.scrollPosition.y` is <= 0 when scrolled down).
h_scroll :: proc(h: ^H, id: clay.ElementId) -> clay.ScrollContainerData {
	clay.SetCurrentContext(h.ctx)
	return clay.GetScrollContainerData(id)
}
