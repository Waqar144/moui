// Pure word wrapping for the multi-line composer. No SDL / Clay: the caller supplies a
// measure proc, tests supply a fixed-width one.
//
// Conventions (all byte offsets, always on rune boundaries):
//  - `wrap` returns visual lines in order. A line is the byte range [start, end) WITHOUT the
//    '\n' that terminates it (hard break). Soft-wrapped lines keep their trailing spaces
//    (they "hang" past the width and are not counted), so consecutive soft lines are
//    contiguous: lines[i].end == lines[i+1].start. After a hard break the next line starts
//    at end + 1. Text ending in '\n' gives an empty last line [len, len); empty text gives
//    one empty line.
//  - Every offset 0..len maps to exactly one line: the LAST line with start <= offset.
//    So a caret exactly at a soft-wrap boundary belongs to the START of the next line, and a
//    caret at a hard '\n' (offset == end of its line) sits at the END of that line.
//  - A word longer than the width is broken by runes (at least one rune per line).
package textwrap

import "base:runtime"
import "core:unicode/utf8"

Measure :: proc(s: string, data: rawptr) -> f32

Line :: struct {
	start, end: int, // [start, end): text without the terminating '\n'
	hard:       bool, // ends at a '\n' or at the end of the text (not a soft wrap)
}

@(private)
is_space :: proc(b: u8) -> bool {
	return b == ' ' || b == '\t'
}

// Start of the rune before `i` (i > 0).
@(private)
prev_rune :: proc(s: string, i: int) -> int {
	j := i - 1
	for j > 0 && (s[j] & 0xC0) == 0x80 {j -= 1}
	return max(j, 0)
}

// Word moves stop at line boundaries (core:text/edit treats '\n' as plain whitespace).
// Ctrl+Left (and Ctrl+Backspace): from the start of a line to the end of the previous line, and
// from within a line's leading whitespace to the line start. ok is false where the ordinary word
// move applies.
word_left_line_stop :: proc(text: string, caret: int) -> (pos: int, ok: bool) {
	if caret <= 0 || caret > len(text) {return 0, false}
	i := caret
	for i > 0 && is_space(text[i - 1]) {i -= 1}
	if i > 0 && text[i - 1] != '\n' {return 0, false}
	if i < caret {return i, true}
	return caret - 1, true // caret right after '\n' (caret > 0, so i > 0 here)
}

// Ctrl+Right (and Ctrl+Delete): from the end of a line to the start of the next line, and from
// within a line's trailing whitespace to the line end. ok is false where the ordinary word move
// applies.
word_right_line_stop :: proc(text: string, caret: int) -> (pos: int, ok: bool) {
	if caret < 0 || caret >= len(text) {return 0, false}
	i := caret
	for i < len(text) && is_space(text[i]) {i += 1}
	if i == len(text) || text[i] != '\n' {return 0, false}
	if i > caret {return i, true}
	return caret + 1, true // caret right before '\n'
}

wrap :: proc(text: string, max_w: f32, measure: Measure, data: rawptr, allocator: runtime.Allocator) -> []Line {
	lines := make([dynamic]Line, allocator)
	wrap_into(&lines, text, max_w, measure, data)
	return lines[:]
}

// Like `wrap`, but reuses `lines` (cleared first).
wrap_into :: proc(lines: ^[dynamic]Line, text: string, max_w: f32, measure: Measure, data: rawptr) {
	clear(lines)
	n := len(text)
	p_start := 0
	for {
		p_end := p_start
		for p_end < n && text[p_end] != '\n' {p_end += 1}
		wrap_paragraph(text, p_start, p_end, max_w, measure, data, lines)
		if p_end >= n {break}
		p_start = p_end + 1
	}
}

@(private)
wrap_paragraph :: proc(
	text: string,
	p_start, p_end: int,
	max_w: f32,
	measure: Measure,
	data: rawptr,
	lines: ^[dynamic]Line,
) {
	ls := p_start
	for {
		if p_end - ls <= 0 {
			append(lines, Line{ls, p_end, true})
			return
		}
		// Greedy: advance word by word while "line so far, without trailing spaces" fits.
		k := ls
		last_break := -1 // end (after trailing spaces) of the last word that fits
		line_end := -1
		for k < p_end {
			word_end := k
			for word_end < p_end && !is_space(text[word_end]) {word_end += 1}
			t_end := word_end
			for t_end < p_end && is_space(text[t_end]) {t_end += 1}
			if measure(text[ls:word_end], data) <= max_w {
				last_break = t_end
				k = t_end
				continue
			}
			if last_break > ls {
				line_end = last_break // the word moves to the next line
			} else {
				line_end = break_by_runes(text, ls, word_end, max_w, measure, data)
			}
			break
		}
		if line_end < 0 || line_end >= p_end {
			append(lines, Line{ls, p_end, true}) // everything left fits
			return
		}
		append(lines, Line{ls, line_end, false})
		ls = line_end
	}
}

// Largest rune boundary e in (ls, word_end] with text[ls:e] fitting, at least one rune.
@(private)
break_by_runes :: proc(text: string, ls, word_end: int, max_w: f32, measure: Measure, data: rawptr) -> int {
	e := ls
	for e < word_end {
		_, sz := utf8.decode_rune_in_string(text[e:])
		nxt := e + max(sz, 1)
		if e > ls && measure(text[ls:nxt], data) > max_w {break}
		e = nxt
	}
	return e
}

// The line owning byte offset `offset` (see the conventions above).
line_of :: proc(lines: []Line, offset: int) -> int {
	lo, hi := 0, len(lines) - 1
	for lo < hi {
		mid := (lo + hi + 1) / 2
		if lines[mid].start <= offset {lo = mid} else {hi = mid - 1}
	}
	return lo
}

// Line index and x (px from the line's left edge) of the caret at `offset`.
locate :: proc(text: string, lines: []Line, offset: int, measure: Measure, data: rawptr) -> (line: int, x: f32) {
	line = line_of(lines, offset)
	l := lines[line]
	o := clamp(offset, l.start, l.end)
	return line, measure(text[l.start:o], data) if o > l.start else 0
}

// Offset in `line` whose x is nearest to `x`. Soft-wrapped lines never return their end
// (that offset belongs to the next line): the last choice is before the final rune.
offset_at :: proc(text: string, lines: []Line, line: int, x: f32, measure: Measure, data: rawptr) -> int {
	l := lines[clamp(line, 0, len(lines) - 1)]
	limit := l.end
	if !l.hard && l.end > l.start {limit = prev_rune(text, l.end)}
	if x <= 0 {return l.start}
	prev_off := l.start
	prev_x: f32 = 0
	for o := l.start; o < limit; {
		_, sz := utf8.decode_rune_in_string(text[o:])
		nxt := min(o + max(sz, 1), limit)
		w := measure(text[l.start:nxt], data)
		if w >= x {
			return prev_off if x - prev_x < w - x else nxt
		}
		prev_off, prev_x = nxt, w
		o = nxt
	}
	return limit
}
