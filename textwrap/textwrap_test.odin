package textwrap

import "core:testing"

// 10 px per rune (spaces too).
fixed_measure :: proc(s: string, data: rawptr) -> f32 {
	n := 0
	for _ in s {n += 1}
	return f32(n) * 10
}

@(private = "file")
wrap_t :: proc(text: string, w: f32) -> []Line {
	return wrap(text, w, fixed_measure, nil, context.temp_allocator)
}

@(private = "file")
expect_lines :: proc(t: ^testing.T, text: string, lines: []Line, want: []string, loc := #caller_location) {
	if !testing.expectf(
		t,
		len(lines) == len(want),
		"got %d lines, want %d: %v",
		len(lines),
		len(want),
		lines,
		loc = loc,
	) {return}
	for l, i in lines {
		testing.expect_value(t, text[l.start:l.end], want[i], loc = loc)
	}
}

@(test)
empty_text_has_one_empty_line :: proc(t: ^testing.T) {
	lines := wrap_t("", 100)
	testing.expect_value(t, len(lines), 1)
	testing.expect_value(t, lines[0], Line{0, 0, true})
	line, x := locate("", lines, 0, fixed_measure, nil)
	testing.expect_value(t, line, 0)
	testing.expect_value(t, x, 0)
}

@(test)
hard_newlines_and_trailing_newline :: proc(t: ^testing.T) {
	text := "ab\ncd\n"
	lines := wrap_t(text, 100)
	expect_lines(t, text, lines, {"ab", "cd", ""})
	testing.expect_value(t, lines[2], Line{6, 6, true})
	// caret at the '\n' (offset 2) is at the end of line 0; offset 3 starts line 1
	l, x := locate(text, lines, 2, fixed_measure, nil)
	testing.expect_value(t, l, 0)
	testing.expect_value(t, x, 20)
	l, x = locate(text, lines, 3, fixed_measure, nil)
	testing.expect_value(t, l, 1)
	testing.expect_value(t, x, 0)
	// after the trailing newline the caret sits on the empty last line
	l, _ = locate(text, lines, 6, fixed_measure, nil)
	testing.expect_value(t, l, 2)
	// blank line in the middle
	text2 := "a\n\nb"
	expect_lines(t, text2, wrap_t(text2, 100), {"a", "", "b"})
}

@(test)
words_wrap_and_spaces_stay_at_line_end :: proc(t: ^testing.T) {
	text := "hello world foo"
	lines := wrap_t(text, 100) // 10 runes per line
	expect_lines(t, text, lines, {"hello ", "world foo"})
	testing.expect_value(t, lines[0].end, lines[1].start) // contiguous soft lines
	testing.expect(t, !lines[0].hard)
	testing.expect(t, lines[1].hard)
	// trailing spaces hang: they may exceed the width
	text = "ab      cd"
	expect_lines(t, text, wrap_t(text, 30), {"ab      ", "cd"})
}

@(test)
caret_at_soft_wrap_boundary_belongs_to_next_line :: proc(t: ^testing.T) {
	text := "hello world"
	lines := wrap_t(text, 80)
	expect_lines(t, text, lines, {"hello ", "world"})
	l, x := locate(text, lines, 6, fixed_measure, nil)
	testing.expect_value(t, l, 1)
	testing.expect_value(t, x, 0)
	l, x = locate(text, lines, 5, fixed_measure, nil)
	testing.expect_value(t, l, 0)
	testing.expect_value(t, x, 50)
	testing.expect_value(t, line_of(lines, 11), 1) // end of text
}

@(test)
long_word_breaks_by_runes :: proc(t: ^testing.T) {
	text := "abcdefghij"
	expect_lines(t, text, wrap_t(text, 40), {"abcd", "efgh", "ij"})
	// a long word after a short one moves down first, then breaks
	text = "hi abcdefghij"
	expect_lines(t, text, wrap_t(text, 40), {"hi ", "abcd", "efgh", "ij"})
	// narrower than one rune: one rune per line, no infinite loop
	text = "abc"
	expect_lines(t, text, wrap_t(text, 1), {"a", "b", "c"})
}

@(test)
multibyte_utf8 :: proc(t: ^testing.T) {
	text := "äöüßéèêë" // 2 bytes each
	lines := wrap_t(text, 30)
	expect_lines(t, text, lines, {"äöü", "ßéè", "êë"})
	for l in lines {
		testing.expect(t, l.start % 2 == 0 && l.end % 2 == 0, "rune boundaries")
	}
	l, x := locate(text, lines, 8, fixed_measure, nil) // 5th rune: line 1, one rune in
	testing.expect_value(t, l, 1)
	testing.expect_value(t, x, 10)
	testing.expect_value(t, offset_at(text, lines, 0, 14, fixed_measure, nil), 2)
	testing.expect_value(t, offset_at(text, lines, 0, 16, fixed_measure, nil), 4)
}

@(test)
offset_at_nearest_and_clamps :: proc(t: ^testing.T) {
	text := "hello world\nxy"
	lines := wrap_t(text, 80)
	expect_lines(t, text, lines, {"hello ", "world", "xy"})
	testing.expect_value(t, offset_at(text, lines, 0, -5, fixed_measure, nil), 0)
	testing.expect_value(t, offset_at(text, lines, 0, 14, fixed_measure, nil), 1)
	testing.expect_value(t, offset_at(text, lines, 0, 16, fixed_measure, nil), 2)
	// far right of a soft-wrapped line: before its last rune (its end belongs to the next line)
	testing.expect_value(t, offset_at(text, lines, 0, 500, fixed_measure, nil), 5)
	// far right of a hard-ended line: its end (before the '\n')
	testing.expect_value(t, offset_at(text, lines, 1, 500, fixed_measure, nil), 11)
	testing.expect_value(t, offset_at(text, lines, 2, 500, fixed_measure, nil), len(text))
	// round trip for every offset of the last line
	for o in 12 ..= 14 {
		l, x := locate(text, lines, o, fixed_measure, nil)
		testing.expect_value(t, offset_at(text, lines, l, x, fixed_measure, nil), o)
	}
}

@(test)
word_left_stops_at_line_boundaries :: proc(t: ^testing.T) {
	text := "one two\n  three\nfour"
	//      0123456 7 89...   line 2 starts at 8, "three" at 10, line 3 at 16
	pos, ok := word_left_line_stop(text, 8) // start of line 2 -> end of line 1
	testing.expect(t, ok)
	testing.expect_value(t, pos, 7)
	pos, ok = word_left_line_stop(text, 10) // before "three", after leading spaces -> line start
	testing.expect(t, ok)
	testing.expect_value(t, pos, 8)
	pos, ok = word_left_line_stop(text, 16) // start of line 3 -> end of line 2
	testing.expect(t, ok)
	testing.expect_value(t, pos, 15)
	_, ok = word_left_line_stop(text, 15) // end of "three": ordinary word move
	testing.expect(t, !ok)
	_, ok = word_left_line_stop(text, 4) // inside line 1: ordinary word move
	testing.expect(t, !ok)
	_, ok = word_left_line_stop(text, 0)
	testing.expect(t, !ok)
	pos, ok = word_left_line_stop("\n\nx", 2) // empty line -> end of the empty line above
	testing.expect(t, ok)
	testing.expect_value(t, pos, 1)
}

@(test)
word_right_stops_at_line_boundaries :: proc(t: ^testing.T) {
	text := "one two  \nthree\n\nx"
	//      0123456789 = '\n' at 9, "three" 10..15, '\n' at 15 and 16, "x" at 17
	pos, ok := word_right_line_stop(text, 7) // end of "two", before trailing spaces -> line end
	testing.expect(t, ok)
	testing.expect_value(t, pos, 9)
	pos, ok = word_right_line_stop(text, 9) // end of line 1 -> start of line 2
	testing.expect(t, ok)
	testing.expect_value(t, pos, 10)
	pos, ok = word_right_line_stop(text, 16) // empty line -> start of the next line
	testing.expect(t, ok)
	testing.expect_value(t, pos, 17)
	_, ok = word_right_line_stop(text, 10) // inside a line: ordinary word move
	testing.expect(t, !ok)
	_, ok = word_right_line_stop(text, 17) // last line, no line break follows
	testing.expect(t, !ok)
	_, ok = word_right_line_stop(text, len(text))
	testing.expect(t, !ok)
}
