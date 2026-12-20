package widgets

import "core:sync"
import "core:testing"
import "gui:textwrap"
import clay "deps:clay"

// The widgets without a host app: no fonts, no window, no Clay layout (input handling only).

// Tests run in parallel; the ones that set the package's host hooks (text_measurer,
// set_clipboard) hold this lock.
@(private = "file")
hooks_mu: sync.Mutex

@(private = "file")
clip: [64]u8
@(private = "file")
clip_len: int

@(private = "file")
fake_clipboard :: proc(text: string) {
	clip_len = copy(clip[:], text)
}

@(private = "file")
fixed_measure :: proc(_: u16, _: u16, text: string) -> f32 {
	return f32(len(text)) * 8
}

@(private = "file")
typed :: proc(text: string, time: f64, keys: Keys = {}, ctrl := false, shift := false) -> Input {
	i := Input {
		time  = time,
		keys  = keys,
		ctrl  = ctrl,
		word  = ctrl, // Linux/Windows: Ctrl is both
		shift = shift,
	}
	input_type(&i, text)
	return i
}

@(test)
single_line_edits_and_masks :: proc(t: ^testing.T) {
	sync.mutex_lock(&hooks_mu)
	defer sync.mutex_unlock(&hooks_mu)
	text_measurer = fixed_measure // 8 px per byte
	defer text_measurer = nil
	tf: Text_Edit
	defer te_destroy(&tf)
	i := typed("héllo", 0)
	te_handle_input(&tf, &i)
	i = typed("", 0, {.Left})
	te_handle_input(&tf, &i)
	i = typed("", 0, {.Backspace})
	te_handle_input(&tf, &i)
	testing.expect_value(t, te_text(&tf), "hélo")
	i = {
		keys  = {.Paste},
		paste = "a\nb\tc", // single line: breaks and tabs become spaces
	}
	te_handle_input(&tf, &i)
	testing.expect_value(t, te_text(&tf), "héla b co")
	tf.mask = true // measured (and drawn) as one 3-byte bullet per rune
	testing.expect_value(t, te_measure("hé", &tf), 2 * 3 * 8)
}

@(test)
single_line_word_moves_and_selection :: proc(t: ^testing.T) {
	sync.mutex_lock(&hooks_mu)
	defer sync.mutex_unlock(&hooks_mu)
	set_clipboard = fake_clipboard
	defer set_clipboard = nil
	clip_len = 0
	tf: Text_Edit
	defer te_destroy(&tf)
	te_set(&tf, "one two  three")
	i := typed("", 0, {.Left}, ctrl = true)
	te_handle_input(&tf, &i)
	testing.expect_value(t, te_caret(&tf), 9) // start of "three"
	i = typed("", 0, {.Left}, ctrl = true, shift = true)
	te_handle_input(&tf, &i)
	lo, hi := te_selection(&tf)
	testing.expect_value(t, lo, 4)
	testing.expect_value(t, hi, 9)
	i = typed("", 0, {.C}, ctrl = true)
	te_handle_input(&tf, &i)
	testing.expect_value(t, string(clip[:clip_len]), "two  ")
	i = typed("X", 0) // typing replaces the selection
	te_handle_input(&tf, &i)
	testing.expect_value(t, te_text(&tf), "one Xthree")
	i = typed("", 0, {.Home})
	te_handle_input(&tf, &i)
	i = typed("", 0, {.Right}, ctrl = true)
	te_handle_input(&tf, &i)
	testing.expect_value(t, te_caret(&tf), 3) // end of "one"
	i = typed("", 0, {.Delete}, ctrl = true)
	te_handle_input(&tf, &i)
	testing.expect_value(t, te_text(&tf), "one")
	i = typed("", 0, {.Backspace}, ctrl = true)
	te_handle_input(&tf, &i)
	testing.expect_value(t, te_text(&tf), "")
}

// macOS: the shortcut modifier (Cmd, Input.ctrl) and the word modifier (Option, Input.word) are
// different keys. Only the word modifier moves by word; only the shortcut modifier blocks typing.
@(test)
word_and_shortcut_modifiers_are_separate :: proc(t: ^testing.T) {
	tf: Text_Edit
	defer te_destroy(&tf)
	te_set(&tf, "one two")
	i := Input {
		keys = {.Left},
		ctrl = true,
	}
	te_handle_input(&tf, &i)
	testing.expect_value(t, te_caret(&tf), 6) // one character
	i = {
		keys = {.Left},
		word = true,
	}
	te_handle_input(&tf, &i)
	testing.expect_value(t, te_caret(&tf), 4) // start of "two"
	i = {
		word = true,
	}
	input_type(&i, "x")
	te_handle_input(&tf, &i)
	testing.expect_value(t, te_text(&tf), "one xtwo") // Option+key still types

	ta: Text_Edit
	defer te_destroy(&ta)
	te_set(&ta, "one two")
	i = {
		keys = {.Backspace},
		ctrl = true,
	}
	te_handle_input(&ta, &i)
	testing.expect_value(t, te_text(&ta), "one tw")
	i = {
		keys = {.Backspace},
		word = true,
	}
	te_handle_input(&ta, &i)
	testing.expect_value(t, te_text(&ta), "one ")
}

@(test)
masked_never_copies :: proc(t: ^testing.T) {
	sync.mutex_lock(&hooks_mu)
	defer sync.mutex_unlock(&hooks_mu)
	set_clipboard = fake_clipboard
	defer set_clipboard = nil
	clip_len = 0
	tf: Text_Edit
	defer te_destroy(&tf)
	tf.mask = true
	te_set(&tf, "pass word")
	i := typed("", 0, {.Left}, ctrl = true) // whole text is one word
	te_handle_input(&tf, &i)
	testing.expect_value(t, te_caret(&tf), 0)
	i = typed("", 0, {.A}, ctrl = true)
	te_handle_input(&tf, &i)
	i = typed("", 0, {.X}, ctrl = true)
	te_handle_input(&tf, &i)
	testing.expect_value(t, clip_len, 0)
	testing.expect_value(t, te_text(&tf), "pass word")
}

@(test)
offset_at_x_plain_and_masked :: proc(t: ^testing.T) {
	sync.mutex_lock(&hooks_mu)
	defer sync.mutex_unlock(&hooks_mu)
	text_measurer = fixed_measure
	defer text_measurer = nil
	tf: Text_Edit
	defer te_destroy(&tf)
	te_set(&tf, "abcd")
	at :: proc(tf: ^Text_Edit, x: f32) -> int {
		return textwrap.offset_at(te_text(tf), te_lines(tf), 0, x, te_measure, tf)
	}
	testing.expect_value(t, at(&tf, -5), 0)
	testing.expect_value(t, at(&tf, 11), 1) // 8 px per byte
	testing.expect_value(t, at(&tf, 13), 2)
	testing.expect_value(t, at(&tf, 100), 4)
	tf.mask = true // 24 px per bullet
	testing.expect_value(t, at(&tf, 11), 0)
	testing.expect_value(t, at(&tf, 13), 1)
}

@(test)
multiline_types_copies_and_undoes :: proc(t: ^testing.T) {
	sync.mutex_lock(&hooks_mu)
	defer sync.mutex_unlock(&hooks_mu)
	text_measurer, set_clipboard = fixed_measure, fake_clipboard
	defer {text_measurer, set_clipboard = nil, nil}
	clip_len = 0

	ta := Text_Edit {
		multiline = true,
		undo      = true,
	}
	defer te_destroy(&ta)
	i := typed("one", 1)
	te_handle_input(&ta, &i)
	i = typed("", 1, {.Enter}, shift = true)
	te_handle_input(&ta, &i)
	i = typed("two", 1)
	te_handle_input(&ta, &i)
	testing.expect_value(t, te_text(&ta), "one\ntwo")
	testing.expect_value(t, te_line_count(&ta), 2)

	i = typed("", 2, {.A, .C}, ctrl = true)
	te_handle_input(&ta, &i)
	testing.expect_value(t, string(clip[:clip_len]), "one\ntwo")

	// typed later (new undo group), then undone
	i = typed("", 5, {.End}, ctrl = true)
	te_handle_input(&ta, &i)
	i = typed("!", 5)
	te_handle_input(&ta, &i)
	testing.expect_value(t, te_text(&ta), "one\ntwo!")
	i = typed("", 10, {.Z}, ctrl = true)
	te_handle_input(&ta, &i)
	testing.expect_value(t, te_text(&ta), "one\ntwo")
}

// Ctrl+Left at the start of a line goes to the end of the previous line, not into its last word.
@(test)
multiline_word_left_across_lines :: proc(t: ^testing.T) {
	ta := Text_Edit {
		multiline = true,
	}
	defer te_destroy(&ta)
	te_set(&ta, "one two\nthree")
	ta.ed.selection = {8, 8} // start of "three"
	i := typed("", 0, {.Left}, ctrl = true)
	te_handle_input(&ta, &i)
	testing.expect_value(t, ta.ed.selection, [2]int{7, 7}) // end of "one two"
	i = typed("", 0, {.Left}, ctrl = true)
	te_handle_input(&ta, &i)
	testing.expect_value(t, ta.ed.selection, [2]int{4, 4}) // then by words again
	ta.ed.selection = {8, 8}
	i = typed("", 0, {.Left}, ctrl = true, shift = true)
	te_handle_input(&ta, &i)
	testing.expect_value(t, ta.ed.selection, [2]int{7, 8}) // Shift selects just the line break
}

// Ctrl+Right at the end of a line goes to the start of the next line; Ctrl+Backspace /
// Ctrl+Delete at a line boundary remove just the line break (undoable).
@(test)
multiline_word_right_and_delete_across_lines :: proc(t: ^testing.T) {
	ta := Text_Edit {
		multiline = true,
		undo      = true,
	}
	defer te_destroy(&ta)
	te_set(&ta, "one two\nthree")
	ta.ed.selection = {7, 7} // end of "one two"
	i := typed("", 0, {.Right}, ctrl = true)
	te_handle_input(&ta, &i)
	testing.expect_value(t, ta.ed.selection, [2]int{8, 8}) // start of "three"
	i = typed("", 0, {.Right}, ctrl = true)
	te_handle_input(&ta, &i)
	testing.expect_value(t, ta.ed.selection, [2]int{13, 13})

	ta.ed.selection = {8, 8}
	i = typed("", 10, {.Backspace}, ctrl = true) // later than the undo grouping timeout
	te_handle_input(&ta, &i)
	testing.expect_value(t, te_text(&ta), "one twothree")
	testing.expect_value(t, ta.ed.selection, [2]int{7, 7})
	i = typed("", 11, {.Z}, ctrl = true)
	te_handle_input(&ta, &i)
	testing.expect_value(t, te_text(&ta), "one two\nthree")

	ta.ed.selection = {7, 7}
	i = typed("", 0, {.Delete}, ctrl = true)
	te_handle_input(&ta, &i)
	testing.expect_value(t, te_text(&ta), "one twothree")
	testing.expect_value(t, ta.ed.selection, [2]int{7, 7})
}

@(test)
elide_text_fits_or_cuts_at_a_rune_boundary :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	sync.mutex_lock(&hooks_mu)
	defer sync.mutex_unlock(&hooks_mu)
	text_measurer = fixed_measure // 8 px per byte
	defer text_measurer = nil

	font := Text_Font{id = 1, size = 10, line_h = 12}
	testing.expect_value(t, elide_text(font, 40, "hello", context.temp_allocator), "hello")
	testing.expect_value(t, elide_text(font, 40, "hello world", context.temp_allocator), "he…")
	testing.expect_value(t, elide_text(font, 40, "héllo", context.temp_allocator), "h…")
	testing.expect_value(t, elide_text(font, 40, "", context.temp_allocator), "")
}

@(test)
draw_list_skips_empty_ops_and_rides_a_custom_command :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	l := draw_list_make()
	draw_rect(l, 0, 0, 10, 4, {1, 2, 3, 255})
	draw_rect(l, 0, 0, 0, 4, {1, 2, 3, 255}) // no width
	draw_rect(l, 0, 0, 10, 4, {1, 2, 3, 0}) // transparent
	draw_text(l, 2, 3, "hi", 1, 14, {255, 255, 255, 255})
	draw_text(l, 2, 3, "", 1, 14, {255, 255, 255, 255})
	draw_image(l, 0, 0, 8, 8, nil)
	testing.expect_value(t, len(l.ops), 2)
	txt, ok := l.ops[1].(Draw_Text)
	testing.expect(t, ok && txt.text == "hi" && txt.x == 2 && txt.y == 3)

	cmd := clay.RenderCommand {
		commandType = .Custom,
	}
	cmd.renderData.custom.customData = draw_list_custom(l).customData
	testing.expect(t, draw_list_of(&cmd) == l)
	cmd.commandType = .Rectangle
	testing.expect(t, draw_list_of(&cmd) == nil)
}

// A masked edit keeps no copies of its text: no undo snapshots, removed bytes zeroed.
@(test)
masked_leaves_no_copies :: proc(t: ^testing.T) {
	te := Text_Edit {
		mask = true,
		undo = true, // ignored when masked
	}
	defer te_destroy(&te)
	i := typed("secret", 1)
	te_handle_input(&te, &i)
	i = typed("", 5, {.Left})
	te_handle_input(&te, &i)
	i = typed("", 6, {.Backspace})
	te_handle_input(&te, &i)
	testing.expect_value(t, te_text(&te), "secrt")
	testing.expect_value(t, len(te.ed.undo) + len(te.ed.redo), 0)
	spare := ([^]u8)(raw_data(te.builder.buf))[len(te.builder.buf):cap(te.builder.buf)]
	for b in spare {if !testing.expect_value(t, b, 0) {break}}
	te_wipe(&te)
	all := ([^]u8)(raw_data(te.builder.buf))[:cap(te.builder.buf)]
	for b in all {if !testing.expect_value(t, b, 0) {break}}
}
