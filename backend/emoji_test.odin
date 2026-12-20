package backend

import "core:sync"
import "core:testing"

// No fonts are open in these tests (text_test_lock keeps the font tests out): plain runs
// measure 0, so only emoji advances show up.

@(test)
emoji_detection :: proc(t: ^testing.T) {
	testing.expect(t, !has_emoji("plain text — with a dash and “quotes” ✓"))
	testing.expect(t, has_emoji("hi 😀"))
	testing.expect(t, has_emoji("❤️"))
}

@(test)
emoji_clusters_advance_once :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	one := measure_string(0, 14, "😀")
	testing.expect(t, abs(one - 14 * EMOJI_ADVANCE) < 0.001)
	testing.expect_value(t, measure_string(0, 14, "a😀b"), one)
	testing.expect_value(t, measure_string(0, 14, "😀😀"), 2 * one)
	testing.expect_value(t, measure_string(0, 14, "👍🏽"), one) // skin tone modifier
	testing.expect_value(t, measure_string(0, 14, "👨‍👩‍👧"), one) // ZWJ sequence
	testing.expect_value(t, measure_string(0, 14, "🇩🇪"), one) // flag: two regional indicators
	testing.expect_value(t, measure_string(0, 14, "❤️"), one) // base + VS16
}

@(test)
emoji_text_default_symbols :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	// Text-default symbols, keycap bases and plain digits stay text without VS16 / U+20E3.
	for s in ([]string{"© 2026", "a ® b", "1 # * 0", "A‼B", "↔ ⤴ 〰 ㊗", "✔", "#1 *bold*", "x️", "️", "⃣"}) {
		testing.expectf(t, !has_emoji(s), "%q: not emoji", s)
	}
	one := measure_string(0, 14, "😀")
	for s in ([]string{"©️", "®️", "‼️", "⁉️", "™️", "↔️", "⤴️", "〰️", "〽️", "㊗️", "㊙️", "✔️", "1️⃣", "#️⃣", "*️⃣", "1⃣", "⬛", "🙂‍↔️", "🐈‍⬛", "🏳️‍🌈"}) {
		testing.expectf(t, has_emoji(s), "%q: emoji", s)
		testing.expectf(t, measure_string(0, 14, s) == one, "%q: one cluster", s)
	}
	testing.expect_value(t, measure_string(0, 14, "1️⃣2️⃣"), 2 * one)
	testing.expect_value(t, measure_string(0, 14, "x©️y"), one)
	end, emoji := next_segment("12️⃣", 0)
	testing.expect(t, !emoji && end == 1) // "1" plain, then the keycap
	end, emoji = next_segment("12️⃣", 1)
	testing.expect(t, emoji && end == len("12️⃣"))
}
