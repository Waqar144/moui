package widgets

// Platform contract of the widget library: what the UI reads from the platform for one frame
// (Input, filled by gui:backend's platform_input; tests build it directly), and the few
// services widgets need from the host app (text measuring, clipboard). Widgets never call
// SDL for input, time or window size.

Key :: enum u8 {
	Enter,
	Tab,
	Escape,
	F2,
	Home,
	End,
	Backspace, // Backspace..Space include key auto-repeat
	Delete,
	Left,
	Right,
	Up,
	Down,
	Page_Up,
	Page_Down,
	Space, // also typed as a character (Input.chars)
	A, // letter keys: with ctrl they are editing shortcuts (select all, copy, cut, undo, redo)
	C,
	F, // with ctrl only (apps: find)
	O, // with ctrl only (apps: open file)
	X,
	Z,
	Y,
	K, // with ctrl only (apps: jump to search)
	Paste, // Ctrl+V; the clipboard text is in Input.paste
	Comma, // "," (with ctrl: account preferences)
	Digit_1, // Digit_1..Digit_9: with ctrl only (apps: switch account), in order
	Digit_2,
	Digit_3,
	Digit_4,
	Digit_5,
	Digit_6,
	Digit_7,
	Digit_8,
	Digit_9,
	Digit_0, // Digit_0, Plus and Minus: with ctrl only (apps: zoom)
	Plus, // "+" or "=" (the same key on many layouts); Plus and Minus include key auto-repeat
	Minus,
}

Keys :: bit_set[Key]

MAX_INPUT_CHARS :: 32

Input :: struct {
	time:            f64, // seconds, monotonic (animations, throttling, timeouts)
	wall_ms:         i64, // unix ms (day separators: "Today", "Yesterday")
	dt:              f32, // seconds since the previous frame, capped
	screen:          [2]f32,
	mouse:           [2]f32,
	mouse_moved:     bool,
	mouse_down:      bool, // left button held
	any_button_down: bool,
	clicked:         bool, // left button pressed this frame
	right_clicked:   bool, // right button pressed this frame (context menus)
	wheel:           [2]f32,
	touch_scroll:    [2]f32, // logical px a dragging finger moved the content this frame (+y = down, like wheel)
	fling:           [2]f32, // px/s: a drag ended this frame with this release velocity
	touch_down:      bool, // a finger is on the screen
	keys:            Keys, // pressed this frame
	shift:           bool,
	ctrl:            bool, // the shortcut modifier: Ctrl, Cmd on macOS (copy, select all, app shortcuts)
	alt:             bool, // Alt, Option on macOS (where it is also `word`)
	word:            bool, // moves and deletes by word: Ctrl, Option on macOS
	chars:           [MAX_INPUT_CHARS]rune, // typed text this frame
	n_chars:         int,
	paste:           string, // clipboard text when .Paste in keys (temp allocated)
	focused:         bool, // the window has keyboard focus
	dropped:         []string, // files dropped on the window this frame (temp allocated)
	click_count:     int, // on a `clicked` frame: presses in a row at one spot (2 = double click); see click_track
}

// Consecutive presses, for Input.click_count.
Click_Tracker :: struct {
	n:    int,
	last: f64,
	pos:  [2]f32,
}

// Sets `i.click_count` on a press: one more than the previous press when it was less than
// DOUBLE_CLICK_SECONDS ago and within 5 px, else 1 (the rule of the text field's double click).
click_track :: proc(c: ^Click_Tracker, i: ^Input) {
	if !i.clicked {return}
	m := i.mouse
	again := c.n > 0 && i.time - c.last < DOUBLE_CLICK_SECONDS && abs(m.x - c.pos.x) < 5 && abs(m.y - c.pos.y) < 5
	c.n = c.n + 1 if again else 1
	c.last, c.pos = i.time, m
	i.click_count = c.n
}

input_chars :: proc(i: ^Input) -> []rune {
	return i.chars[:i.n_chars]
}

// For building inputs: appends typed characters (drops what does not fit).
input_type :: proc(i: ^Input, text: string) {
	for r in text {
		if i.n_chars >= MAX_INPUT_CHARS {return}
		i.chars[i.n_chars] = r
		i.n_chars += 1
	}
}

// Mouse cursor shapes a UI can ask for (gui:backend's set_cursor applies them).
Cursor :: enum {
	Default,
	Resize_H,
	Text, // I-beam over text areas
	Pointer, // hand over links
}

// Logical width of `text` in font `font_id` at `size`. The host installs the real measurer
// (gui:backend's measure_string); tests install a deterministic fake. Per thread: tests run in
// parallel, each with its own.
Text_Measurer :: proc(font_id: u16, size: u16, text: string) -> f32

@(thread_local)
text_measurer: Text_Measurer

measure_string :: proc(font_id: u16, size: u16, text: string) -> f32 {
	return text_measurer(font_id, size, text) if text_measurer != nil else 0
}

// Height of a run's glyph box in font `font_id` at `size`, as the host's Clay measure callback
// reports it: widgets drawing text themselves (Draw_List) centre it in a line like Clay does.
Text_Box_Measurer :: proc(font_id: u16, size: u16) -> f32

@(thread_local)
text_box_measurer: Text_Box_Measurer

measure_box_height :: proc(font_id: u16, size: u16) -> f32 {
	return text_box_measurer(font_id, size) if text_box_measurer != nil else f32(size)
}

// Copy / cut in text areas. nil: copying does nothing.
set_clipboard: proc(text: string)
