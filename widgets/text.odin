package widgets

import "core:strings"
import "core:unicode/utf8"

// elide_text returns `text` (cloned) when it measures at most `max_w` in `font`; otherwise the
// longest rune prefix that still fits followed by "…". For single-line labels (file names, rows).
// The result is allocated in `allocator`; a per-frame caller should use a cached/arena result.
elide_text :: proc(font: Text_Font, max_w: f32, text: string, allocator := context.allocator) -> string {
	if text == "" do return ""
	if measure_string(font.id, font.size, text) <= max_w do return strings.clone(text, allocator)

	ellipsis := "…"
	avail := max_w - measure_string(font.id, font.size, ellipsis)
	// Binary search over rune boundaries (prefix widths grow with length): a few measures, not
	// one per rune. `lo` always fits, `hi` never does.
	lo, hi := 0, len(text)
	for hi - lo > 1 {
		mid := (lo + hi) / 2
		for mid > lo && !utf8.rune_start(text[mid]) {mid -= 1}
		if mid == lo {
			_, size := utf8.decode_rune_in_string(text[lo:])
			mid = lo + size
			if mid >= hi {break}
		}
		if measure_string(font.id, font.size, text[:mid]) <= avail {lo = mid} else {hi = mid}
	}
	cut := lo
	return strings.concatenate({text[:cut], ellipsis}, allocator)
}
