package widgets

import "core:math"
import "core:mem"
import "core:strings"
import "core:text/edit"
import "core:time"
import "core:unicode/utf8"
import "gui:textwrap"
import clay "deps:clay"

// Text input, single- or multi-line. Editing (selection, undo/redo, word moves, clipboard) is
// core:text/edit over a strings.Builder; word wrapping and offset <-> position maths are
// gui:textwrap (pure, unit-tested). One Draw_List element draws the text, the selection and the
// caret, so moving the caret or the selection never re-lays out anything.
//
// Flags, set by the host before use (a zeroed Text_Edit is a single-line field without undo):
// - multiline: wraps to the width its element had in the previous frame, Shift+Enter breaks the
//   line, grows from one line up to TEXT_EDIT_MAX_LINES, then scrolls vertically: to the
//   caret when it moves or the text changes, and as a Clay scroll container by wheel and touch
//   (Scroll_Area, or clay.UpdateScrollContainers). Single-line: line breaks and tabs become
//   spaces, Up/Down are the host's, scrolls horizontally to keep the caret visible.
// - mask: draws bullets (passwords): no copy or cut, no undo, the whole text is one word, and its
//   bytes are zeroed when they leave the text.
// - undo: keeps an undo history (shortcut + Z, Shift + shortcut + Z, shortcut + Y) of at most
//   TEXT_EDIT_UNDO_MAX steps. Ignored when masked.
//
// Enter (send), focus and what happens with the text are the host's business. Font and colors
// come from the Text_Edit_Style given to text_edit_view; input and mouse handling use the font
// of the last view. Memory: text buffer, undo stack and the cached wrapped lines live on the heap
// (long-lived UI state), freed by te_destroy.

TEXT_EDIT_MAX :: 8192 // bytes
TEXT_EDIT_MAX_LINES :: 8 // visible lines of a multi-line edit before it scrolls
TEXT_EDIT_UNDO_MAX :: 32
TEXT_EDIT_CARET_W :: 2
DOUBLE_CLICK_SECONDS :: 0.4

@(private = "file")
BULLET :: "•"

Text_Edit_Style :: struct {
	font:         Text_Font,
	text:         clay.Color,
	muted:        clay.Color, // placeholder
	selection:    clay.Color, // selection background
	caret_hidden: bool, // the caret's off phase while blinking (the host owns the timing)
	scrollbar:    Scrollbar_Style, // multi-line only (zero = none)
}

@(private = "file")
Lines_Key :: struct {
	hash:   u64,
	len:    int,
	wrap_w: f32,
	font:   Text_Font,
	mask:   bool,
}

Text_Edit :: struct {
	multiline:      bool,
	mask:           bool,
	undo:           bool,
	builder:        strings.Builder,
	ed:             edit.State, // selection[0] is the caret, selection[1] the anchor
	ready:          bool,
	id:             string, // Clay id of the text element (static string), set by the view
	font:           Text_Font, // set by the view
	now:            f64, // Input.time of the last handled input (undo grouping)
	wrap_w:         f32, // width available to text (0 = no wrapping)
	scroll_x:       f32, // px hidden left of the text (single-line)
	scroll_y:       f32, // px hidden above the first visible line (multi-line)
	lines:          [dynamic]textwrap.Line, // cache of the wrapped text
	lines_key:      Lines_Key,
	reveal:         bool, // an edit command ran: the next view scrolls to the caret (multi-line)
	seen_caret:     int, // caret and lines_key of the last view: a change scrolls to the caret too
	seen_lines:     Lines_Key,
	bar:            Scrollbar, // the host redraws for its fade: scrollbar_busy, scrollbar_next_wake
	bar_style:      Scrollbar_Style, // set by the view
	dragging:       bool,
	last_click:     f64,
	last_click_pos: [2]f32,
	had_click:      bool,
}

te_destroy :: proc(te: ^Text_Edit) {
	te_wipe(te)
	if te.ready {
		edit.destroy(&te.ed)
		strings.builder_destroy(&te.builder)
	}
	delete(te.lines)
	te^ = {}
}

// Zero the bytes and empty the edit: text, selection, undo history, scroll. Keeps the flags.
te_wipe :: proc(te: ^Text_Edit) {
	if !te.ready {return}
	mem.zero(raw_data(te.builder.buf), cap(te.builder.buf))
	clear(&te.builder.buf)
	te.ed.selection = {}
	drop_history(te)
	te.scroll_x, te.scroll_y = 0, 0
	te.dragging = false
	te.had_click = false
	clear(&te.lines)
	te.lines_key, te.seen_lines = {}, {}
}

te_text :: proc(te: ^Text_Edit) -> string {
	return string(te.builder.buf[:])
}

// Replace the content (caret at the end, no undo history).
te_set :: proc(te: ^Text_Edit, s: string) {
	te_wipe(te)
	te_insert(te, s)
	drop_history(te)
}

te_caret :: proc(te: ^Text_Edit) -> int {
	return clamp(te.ed.selection[0], 0, len(te.builder.buf))
}

te_selection :: proc(te: ^Text_Edit) -> (lo, hi: int) {
	if !te.ready {return 0, 0}
	return edit.sorted_selection(&te.ed)
}

te_has_selection :: proc(te: ^Text_Edit) -> bool {
	lo, hi := te_selection(te)
	return lo != hi
}

te_select_all :: proc(te: ^Text_Edit) {
	te_bind(te)
	te.ed.selection = {len(te.builder.buf), 0}
}

@(private = "file")
te_set_clipboard :: proc(_: rawptr, text: string) -> bool {
	if set_clipboard != nil {set_clipboard(text)}
	return true
}

@(private = "file")
one_word :: proc(_: rune) -> edit.Word_Class {
	return .Word
}

// Lazy init + per-frame binding of the edit state (a zeroed Text_Edit is valid).
@(private = "file")
te_bind :: proc(te: ^Text_Edit) {
	if !te.ready {
		te.builder = strings.builder_make()
		edit.init(&te.ed, context.allocator, context.allocator)
		te.ed.set_clipboard = te_set_clipboard
		te.ready = true
	}
	if te.mask && cap(te.builder.buf) < TEXT_EDIT_MAX {
		// Never reallocated, so no copy of a password is left in freed memory.
		mem.zero(raw_data(te.builder.buf), cap(te.builder.buf))
		reserve(&te.builder.buf, TEXT_EDIT_MAX)
	}
	te.ed.word_class = one_word if te.mask else nil
	te.ed.builder = &te.builder
	// Undo groups are split by the Input clock (deterministic in tests).
	te.ed.current_time = time.Tick {
		_nsec = i64(te.now * 1e9),
	}
}

// Drops the undo and redo snapshots (zeroed first: they are copies of the text).
@(private = "file")
drop_history :: proc(te: ^Text_Edit) {
	for stack in ([2]^[dynamic]^edit.Undo_State{&te.ed.undo, &te.ed.redo}) {
		for item in stack^ {mem.zero(&item.text, item.len)}
		edit.undo_clear(&te.ed, stack)
	}
}

// After every edit: history limits, and the bytes past the end of a masked text zeroed.
@(private = "file")
after_edit :: proc(te: ^Text_Edit) {
	if te.mask || !te.undo {drop_history(te)}
	for len(te.ed.undo) > TEXT_EDIT_UNDO_MAX {
		item := te.ed.undo[0]
		ordered_remove(&te.ed.undo, 0)
		free(item, te.ed.undo_text_allocator)
	}
	if te.mask {
		n := len(te.builder.buf)
		mem.zero(rawptr(uintptr(raw_data(te.builder.buf)) + uintptr(n)), cap(te.builder.buf) - n)
	}
}

// textwrap.Measure_Proc; `data` is the ^Text_Edit. Masked: the width of as many bullets.
te_measure :: proc(s: string, data: rawptr) -> f32 {
	te := (^Text_Edit)(data)
	f := te.font
	if te.mask {return measure_string(f.id, f.size, bullets(s))}
	return measure_string(f.id, f.size, s)
}

// One bullet per rune of `s` (temp allocated).
@(private = "file")
bullets :: proc(s: string) -> string {
	return strings.repeat(BULLET, utf8.rune_count_in_string(s), context.temp_allocator)
}

// Wrapped lines of the current text at the current width (cached; one line when single-line).
te_lines :: proc(te: ^Text_Edit) -> []textwrap.Line {
	text := te_text(te)
	h: u64 = 14695981039346656037
	for b in transmute([]u8)text {
		h = (h ~ u64(b)) * 1099511628211
	}
	key := Lines_Key{h, len(text), te.wrap_w, te.font, te.mask}
	if key != te.lines_key || len(te.lines) == 0 {
		w := te.wrap_w if te.wrap_w > 0 else 1e9
		textwrap.wrap_into(&te.lines, text, w, te_measure, te)
		te.lines_key = key
	}
	return te.lines[:]
}

// The placeholder, cut with "…" to the field's width in the previous frame (one line).
@(private = "file")
te_placeholder :: proc(st: ^Text_Edit_Style, id, placeholder: string) -> string {
	el := clay.GetElementData(clay.ID(id))
	if !el.found {return placeholder}
	avail := el.boundingBox.width - TEXT_EDIT_CARET_W
	if measure_string(st.font.id, st.font.size, placeholder) <= avail {return placeholder}
	return elide_text(st.font, avail, placeholder, context.temp_allocator)
}

// Width for wrapping, from the element's size in the previous frame (multi-line only).
@(private = "file")
te_update_width :: proc(te: ^Text_Edit) {
	if te.id == "" || !te.multiline {
		te.wrap_w = 0
		return
	}
	el := clay.GetElementData(clay.ID(te.id))
	te.wrap_w = max(0, el.boundingBox.width - TEXT_EDIT_CARET_W - 1) if el.found else 0
}

// Number of visual lines now (>= 1).
te_line_count :: proc(te: ^Text_Edit) -> int {
	return len(te_lines(te))
}

// Height in px of the visible part: 1..TEXT_EDIT_MAX_LINES lines (one when single-line).
te_visible_h :: proc(te: ^Text_Edit) -> f32 {
	n := min(te_line_count(te), TEXT_EDIT_MAX_LINES) if te.multiline else 1
	return f32(n) * te.font.line_h
}

@(private = "file")
trim_end_spaces :: proc(text: string, lo, hi: int) -> int {
	e := hi
	for e > lo && (text[e - 1] == ' ' || text[e - 1] == '\t') {e -= 1}
	return e
}

// Tells core:text/edit where the caret's visual line starts/ends and where Up/Down go.
@(private = "file")
te_prepare_vertical :: proc(te: ^Text_Edit) {
	text := te_text(te)
	lines := te_lines(te)
	li, x := textwrap.locate(text, lines, te_caret(te), te_measure, te)
	l := lines[li]
	te.ed.line_start = l.start
	if l.hard {
		te.ed.line_end = l.end
	} else {
		// End on a wrapped line stops before its hanging spaces (its real end is the next
		// line's start)
		e := trim_end_spaces(text, l.start, l.end)
		if e == l.end && e > l.start {
			e -= 1
			for e > l.start && (text[e] & 0xC0) == 0x80 {e -= 1}
		}
		te.ed.line_end = e
	}
	te.ed.up_index = 0 if li == 0 else textwrap.offset_at(text, lines, li - 1, x, te_measure, te)
	te.ed.down_index =
		len(text) if li == len(lines) - 1 else textwrap.offset_at(text, lines, li + 1, x, te_measure, te)
}

// Runs an edit command (keys, menus); see te_handle_input for the bindings.
te_command :: proc(te: ^Text_Edit, cmd: edit.Command) {
	te_bind(te)
	defer after_edit(te)
	if cmd != .Copy {te.reveal = true}
	#partial switch cmd {
	case .Up, .Down, .Select_Up, .Select_Down, .Line_Start, .Line_End, .Select_Line_Start, .Select_Line_End:
		te_prepare_vertical(te)
	case .Cut, .Copy:
		if !edit.has_selection(&te.ed) || te.mask {return}
	case .Backspace:
		if te.ed.selection[0] <= 0 && !edit.has_selection(&te.ed) {return}
	case .Delete:
		if te.ed.selection[0] >= len(te.builder.buf) && !edit.has_selection(&te.ed) {return}
	case .Word_Left, .Select_Word_Left, .Word_Right, .Select_Word_Right:
		// Word moves stop at line boundaries (see textwrap.word_left_line_stop).
		if pos, ok := line_stop(te, cmd == .Word_Left || cmd == .Select_Word_Left); ok {
			te.ed.selection[0] = pos
			if cmd == .Word_Left || cmd == .Word_Right {te.ed.selection[1] = pos}
			return
		}
	case .Delete_Word_Left, .Delete_Word_Right:
		if edit.has_selection(&te.ed) {break}
		if pos, ok := line_stop(te, cmd == .Delete_Word_Left); ok {
			te.ed.selection = {te.ed.selection[0], pos}
			edit.perform_command(&te.ed, .Backspace) // deletes the selection (one undo step)
			return
		}
	}
	edit.perform_command(&te.ed, cmd)
	n := len(te.builder.buf)
	te.ed.selection = {clamp(te.ed.selection[0], 0, n), clamp(te.ed.selection[1], 0, n)}
}

// Where a word move from the caret stops at a line boundary instead (ok = false: no boundary).
@(private = "file")
line_stop :: proc(te: ^Text_Edit, left: bool) -> (pos: int, ok: bool) {
	if !te.multiline {return}
	text := string(te.builder.buf[:])
	caret := te.ed.selection[0]
	if left {return textwrap.word_left_line_stop(text, caret)}
	return textwrap.word_right_line_stop(text, caret)
}

// Inserts `s` at the caret, replacing the selection, like typing or pasting it (one undo
// step). Normalises line breaks (single-line: spaces), tabs become spaces, other control
// characters are dropped; stops at TEXT_EDIT_MAX.
te_insert :: proc(te: ^Text_Edit, s: string) {
	te_bind(te)
	defer after_edit(te)
	te.reveal = true
	clean := strings.builder_make(0, len(s), context.temp_allocator)
	defer if te.mask {mem.zero(raw_data(clean.buf), cap(clean.buf))}
	brk: u8 = '\n' if te.multiline else ' '
	prev: rune
	for r in s {
		defer prev = r
		switch {
		case r == '\n':
			if prev != '\r' {strings.write_byte(&clean, brk)}
		case r == '\r':
			strings.write_byte(&clean, brk)
		case r == '\t':
			strings.write_byte(&clean, ' ')
		case r < 32 || r == 127 || r == utf8.RUNE_ERROR:
		case:
			strings.write_rune(&clean, r)
		}
	}
	text := strings.to_string(clean)
	lo, hi := edit.sorted_selection(&te.ed)
	room := TEXT_EDIT_MAX - (len(te.builder.buf) - (hi - lo))
	if len(text) > room {
		n := max(room, 0)
		for n > 0 && (text[n] & 0xC0) == 0x80 {n -= 1}
		text = text[:n]
	}
	if len(text) == 0 {return}
	edit.input_text(&te.ed, text)
}

// Applies this frame's typing and editing keys (call for the focused edit only). Word modifier
// (Input.word) + Left/Right/Backspace/Delete work by word and + Home/End go to the text's ends,
// Shift extends the selection, shortcut modifier (Input.ctrl) + A/C/X select all, copy, cut.
te_handle_input :: proc(te: ^Text_Edit, i: ^Input) {
	if te == nil {return}
	te.now = i.time
	te_bind(te)
	te_update_width(te)
	shift, ctrl, word := i.shift, i.ctrl, i.word
	if !ctrl {
		for c in input_chars(i) {
			if c >= 32 && c != 127 {
				bytes, n := utf8.encode_rune(c)
				te_insert(te, string(bytes[:n]))
			}
		}
	}
	if .Backspace in i.keys {te_command(te, .Delete_Word_Left if word else .Backspace)}
	if .Delete in i.keys {te_command(te, .Delete_Word_Right if word else .Delete)}
	if .Left in i.keys {
		te_command(te, (.Select_Word_Left if shift else .Word_Left) if word else (.Select_Left if shift else .Left))
	}
	if .Right in i.keys {
		te_command(
			te,
			(.Select_Word_Right if shift else .Word_Right) if word else (.Select_Right if shift else .Right),
		)
	}
	if te.multiline {
		if .Up in i.keys {te_command(te, .Select_Up if shift else .Up)}
		if .Down in i.keys {te_command(te, .Select_Down if shift else .Down)}
		if .Enter in i.keys && shift {te_command(te, .New_Line)}
	}
	if .Home in i.keys {
		te_command(
			te,
			(.Select_Start if shift else .Start) if word else (.Select_Line_Start if shift else .Line_Start),
		)
	}
	if .End in i.keys {
		te_command(te, (.Select_End if shift else .End) if word else (.Select_Line_End if shift else .Line_End))
	}
	if ctrl {
		if .A in i.keys {te_command(te, .Select_All)}
		if .C in i.keys {te_command(te, .Copy)}
		if .X in i.keys {te_command(te, .Cut)}
		if .Z in i.keys {te_command(te, .Redo if shift else .Undo)}
		if .Y in i.keys {te_command(te, .Redo)}
	}
	if .Paste in i.keys && i.paste != "" {te_insert(te, i.paste)}
}

@(private = "file")
te_offset_at :: proc(te: ^Text_Edit, box: clay.BoundingBox, p: [2]f32) -> int {
	lines := te_lines(te)
	lh := te.font.line_h
	li := clamp(int(math.floor((p.y - box.y + te.scroll_y) / lh)), 0, len(lines) - 1)
	return textwrap.offset_at(te_text(te), lines, li, p.x - box.x + te.scroll_x, te_measure, te)
}

// Mouse: click places the caret (Shift+click extends, double click selects a word, all of a
// masked text), drag with the left button extends; the scrollbar's thumb goes first.
// Works on the layout of the previous frame; any focus state.
te_mouse :: proc(te: ^Text_Edit, i: ^Input) {
	if te.id == "" {return}
	el := clay.GetElementData(clay.ID(te.id))
	if !el.found {
		te.dragging = false
		te.bar.dragging = false
		return
	}
	if te.multiline && scrollbar_input(te.bar_style, &te.bar, te_scroll_id(te), i) {
		te.dragging = false
		return
	}
	box := el.boundingBox
	m := i.mouse
	inside := m.x >= box.x && m.x < box.x + box.width && m.y >= box.y && m.y < box.y + box.height
	if i.clicked && inside {
		te.now = i.time
		te_bind(te)
		te_update_width(te)
		pos := te_offset_at(te, box, m)
		double :=
			te.had_click &&
			i.time - te.last_click < DOUBLE_CLICK_SECONDS &&
			abs(m.x - te.last_click_pos.x) < 5 &&
			abs(m.y - te.last_click_pos.y) < 5
		te.had_click, te.last_click, te.last_click_pos = true, i.time, m
		switch {
		case double:
			te.ed.selection = {pos, pos}
			start := edit.translate_position(&te.ed, .Word_Start)
			end := edit.translate_position(&te.ed, .Word_End)
			te.ed.selection = {end, start}
			te.had_click = false // no triple click
			te.dragging = false
		case i.shift:
			te.ed.selection[0] = pos
			te.dragging = true
		case:
			te.ed.selection = {pos, pos}
			te.dragging = true
		}
	} else if te.dragging && i.mouse_down {
		if i.mouse_moved {te.ed.selection[0] = te_offset_at(te, box, m)}
	}
	if !i.mouse_down {te.dragging = false}
}

// ---------------------------------------------------------------------------
// Layout
// ---------------------------------------------------------------------------

// The Clay scroll container inside element te.id. Clay keeps scroll positions by element id, so
// edits shown in turn under the same id (one per chat session) each get their own.
@(private = "file")
te_scroll_id :: proc(te: ^Text_Edit) -> clay.ElementId {
	return clay.ID(te.id, u32(uintptr(te) >> 3))
}

// The edit: its visible lines, selection highlight, caret (when focused), placeholder when
// empty. `id` must be unique and static. Its row is at least `min_h` high and grows with the
// text (centred when shorter). hovered: the mouse is over the text (the host may show
// Cursor.Text).
text_edit_view :: proc(
	st: ^Text_Edit_Style,
	te: ^Text_Edit,
	id: string,
	focused: bool,
	placeholder: string,
	min_h: f32 = 0,
) -> (
	hovered: bool,
) {
	te.id = id
	te.font = st.font
	te.bar_style = st.scrollbar
	te_bind(te)
	te_update_width(te)
	text := te_text(te)
	lines := te_lines(te)
	lh := te.font.line_h
	n := len(lines)
	vis_h := te_visible_h(te)
	caret := te_caret(te)
	caret_line, caret_x := textwrap.locate(text, lines, caret, te_measure, te)
	scroll_id := te_scroll_id(te)
	if te.multiline {
		// where the wheel or a finger moved it (not found: not shown in the previous frame)
		if d := clay.GetScrollContainerData(scroll_id); d.found {te.scroll_y = -d.scrollPosition.y}
		if te.reveal || caret != te.seen_caret || te.lines_key != te.seen_lines {
			top := f32(caret_line) * lh
			if top < te.scroll_y {te.scroll_y = top}
			if top + lh > te.scroll_y + vis_h {te.scroll_y = top + lh - vis_h}
		}
		te.reveal, te.seen_caret, te.seen_lines = false, caret, te.lines_key
		te.scroll_y = clamp(te.scroll_y, 0, max(0, f32(n) * lh - vis_h))
		te.scroll_x = 0
	} else {
		// keep the caret visible
		el := clay.GetElementData(clay.ID(id)) // previous frame
		avail := el.boundingBox.width if el.found else 0
		if avail > 0 {
			if focused {
				if caret_x < te.scroll_x {te.scroll_x = caret_x}
				if caret_x + TEXT_EDIT_CARET_W > te.scroll_x + avail {te.scroll_x = caret_x + TEXT_EDIT_CARET_W - avail}
			}
			te.scroll_x = clamp(te.scroll_x, 0, max(0, te_measure(text, te) + TEXT_EDIT_CARET_W - avail))
		} else {
			te.scroll_x = 0
		}
		te.scroll_y = 0
	}
	sel_lo, sel_hi := edit.sorted_selection(&te.ed)
	if !focused {sel_lo, sel_hi = 0, 0}

	l := draw_list_make()
	if clay.UI()(
	{layout = {sizing = {clay.SizingGrow(), clay.SizingFixed(max(min_h, vis_h))}, childAlignment = {y = .Center}}},
	) {
		if clay.UI(clay.ID(id))({layout = {sizing = {clay.SizingGrow(), clay.SizingFixed(vis_h)}}}) {
			hovered = clay.Hovered() && !te.bar.dragging
			if clay.UI(scroll_id)(
			{
				layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}},
				clip = {horizontal = true, vertical = true, childOffset = {0, -te.scroll_y}},
			},
			) {
				if d := clay.GetScrollContainerData(scroll_id); d.found {d.scrollPosition.y = -te.scroll_y}
				// all the lines high, so Clay knows how far it scrolls; only the visible ones are drawn
				if clay.UI()(
				{
					layout = {sizing = {clay.SizingGrow(), clay.SizingFixed(f32(n) * lh)}},
					custom = draw_list_custom(l),
				},
				) {}
			}
			if te.multiline {scrollbar_view(st.scrollbar, &te.bar, scroll_id, vis_h, f32(n) * lh, te.scroll_y)}
		}
	}

	ty := (lh - measure_box_height(st.font.id, st.font.size)) / 2 // text top in its line
	first := int(te.scroll_y / lh)
	last := min(n - 1, int((te.scroll_y + vis_h - 0.5) / lh))
	for li in first ..= last {
		ln := lines[li]
		x0, y := -te.scroll_x, f32(li) * lh
		a, b := clamp(sel_lo, ln.start, ln.end), clamp(sel_hi, ln.start, ln.end)
		if sel_lo < sel_hi && b > a {
			xa := te_measure(text[ln.start:a], te)
			draw_rect(l, x0 + xa, y, te_measure(text[ln.start:b], te) - xa, lh, st.selection)
		}
		line := text[ln.start:ln.end]
		// a selected line break shows as a small highlighted gap
		if sel_lo < sel_hi && ln.hard && li < n - 1 && sel_lo <= ln.end && sel_hi > ln.end {
			draw_rect(l, x0 + te_measure(line, te), y, 5, lh, st.selection)
		}
		draw_text(l, x0, y + ty, bullets(line) if te.mask else line, st.font.id, st.font.size, st.text)
		if text == "" {draw_text(l, x0, y + ty, te_placeholder(st, id, placeholder), st.font.id, st.font.size, st.muted)}
		if focused && !st.caret_hidden && li == caret_line {
			x := te_measure(text[ln.start:clamp(caret, ln.start, ln.end)], te)
			draw_rect(l, x0 + x, y, TEXT_EDIT_CARET_W, lh, st.text)
		}
	}
	return hovered
}

Text_Field_Style :: struct {
	edit:           Text_Edit_Style,
	bg:             clay.Color,
	border:         clay.Color,
	border_focused: clay.Color,
	radius:         f32,
	height:         f32,
	pad_x:          u16,
}

// A single-line field: the edit (text_edit_view) in a framed box, element clay.ID(id, 1), whose
// border is `border_focused` while focused. For a frame holding more than the text (icons,
// buttons), wrap text_edit_view directly. clicked: pressed on the box this frame (the host
// focuses the field); hovered: the pointer is over it (the host may show Cursor.Text).
text_field :: proc(
	st: ^Text_Field_Style,
	i: ^Input,
	te: ^Text_Edit,
	id: string,
	focused: bool,
	placeholder: string,
) -> (
	clicked, hovered: bool,
) {
	if clay.UI(clay.ID(id, 1))(
	{
		layout = {
			sizing = {clay.SizingGrow(), clay.SizingFixed(st.height)},
			padding = {st.pad_x, st.pad_x, 0, 0},
			childAlignment = {y = .Center},
		},
		backgroundColor = st.bg,
		cornerRadius = clay.CornerRadiusAll(st.radius),
		border = {color = st.border_focused if focused else st.border, width = clay.BorderOutside(1)},
	},
	) {
		clicked, hovered = pressed(i)
		text_edit_view(&st.edit, te, id, focused, placeholder)
	}
	return
}
