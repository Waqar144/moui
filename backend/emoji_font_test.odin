package backend

import "core:fmt"
import "core:log"
import "core:mem/virtual"
import "core:sync"
import "core:testing"
import hb "gui:c/harfbuzz"
import sdl "vendor:sdl3"

// Tests that use text_state, the text implementations or the allocation counters: one at a time.
@(private)
text_test_lock: sync.Mutex

// Opens the emoji font into a fresh text_state; false (test skipped) if none is installed.
@(private = "file")
open_emoji :: proc(t: ^testing.T) -> bool {
	text_state = {}
	_ = virtual.arena_init_growing(&text_state.arena)
	text_state.emoji_path = find_emoji_font(TEST_ASSETS, virtual.arena_allocator(&text_state.arena)) // tests run from the repo root
	if text_state.emoji_path == "" {
		log.warn("no color emoji font installed, skipping")
		return false
	}
	emoji_font_open()
	testing.expect(t, text_state.emoji.font != nil)
	return text_state.emoji.font != nil
}

@(private = "file")
close_emoji :: proc() {
	emoji_font_close()
	emoji_cache_clear()
	font_files_release()
	virtual.arena_destroy(&text_state.arena)
	text_state = {}
}

// Pixels with clearly different channels (not gray, not transparent).
@(private = "file")
colored_pixels :: proc(px: []u8) -> int {
	n := 0
	for i := 0; i + 3 < len(px); i += 4 {
		r, g, b, a := int(px[i]), int(px[i + 1]), int(px[i + 2]), int(px[i + 3])
		if a > 128 && (abs(r - g) > 40 || abs(g - b) > 40 || abs(r - b) > 40) {n += 1}
	}
	return n
}

// Formerly a regression test for SDL_ttf, which kept every rendered glyph (~70 KB per color
// emoji) until the font was closed. Now: rendering 400 distinct emoji must not grow HarfBuzz's
// live allocations (the buffer and the raster images are reused; a CBDT font's PNG is referenced
// inside the font bytes).
@(test)
emoji_font_memory_is_bounded :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	saved := text_state
	defer text_state = saved
	if !open_emoji(t) {return}
	defer close_emoji()

	N :: 400
	WARM :: 64 // renders before the baseline, past HarfBuzz's lazily loaded tables
	MAX_GROWTH :: 16
	out: [EMOJI_MAX_PX * EMOJI_MAX_PX * 4]u8
	drawn := 0
	base: hb.Memory_Stats
	for i in 0 ..< N {
		if i == WARM {base = hb.memory_stats()}
		cluster := fmt.tprintf("%r", rune(0x1F300 + i)) // Misc Symbols and Pictographs, Emoticons, ...
		if emoji_rgba(cluster, 17, 16, out[:]) {drawn += 1}
	}
	now := hb.memory_stats()
	testing.expectf(t, drawn > N / 2, "only %d of %d emoji rendered", drawn, N)
	testing.expectf(
		t,
		now.live_allocs - base.live_allocs <= MAX_GROWTH,
		"HarfBuzz holds %d more allocations (%d bytes) after %d more emoji",
		now.live_allocs - base.live_allocs,
		now.live_bytes - base.live_bytes,
		N - WARM,
	)
}

// The emoji font (5 MB) is mapped, not read: only the pages of the emoji drawn
// become resident. HarfBuzz must not copy it either (a READONLY blob is copied if it has to be
// written to).
@(test)
emoji_font_is_mapped_not_copied :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	saved := text_state
	defer text_state = saved
	if !open_emoji(t) {return}
	defer close_emoji()

	if !testing.expect_value(t, len(text_state.files), 1) {return}
	f := text_state.files[0]
	testing.expect(t, f.mapped, "emoji font was read into memory instead of mapped")
	testing.expectf(t, len(f.data) > 1 << 20, "emoji font is only %d bytes", len(f.data))

	out: [EMOJI_MAX_PX * EMOJI_MAX_PX * 4]u8
	testing.expect(t, emoji_rgba("😀", 17, 16, out[:]))
	stats := hb.memory_stats()
	testing.expectf(t, stats.live_bytes < len(f.data) / 4, "HarfBuzz holds %d bytes (font copied?)", stats.live_bytes)
}

// The bundled font is COLRv1 and goes through hb-raster; its rows come out top first: the German
// flag's top stripe is black, the bottom one gold.
@(test)
emoji_colrv1_draws_upright :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	saved := text_state
	defer text_state = saved
	text_state = {}
	_ = virtual.arena_init_growing(&text_state.arena)
	text_state.emoji_path = TEST_ASSETS + "/fonts/NotoColorEmoji.ttf"
	emoji_font_open()
	defer close_emoji()
	if !testing.expect(t, text_state.emoji.paint != nil, "the bundled emoji font is not COLRv1 (run ./build.py deps)") {return}

	W, H :: 36, 34
	out: [W * H * 4]u8
	if !testing.expect(t, emoji_rgba("🇩🇪", W, H, out[:])) {return}
	top, bottom := -1, -1
	for y in 0 ..< H {
		if out[(y * W + W / 2) * 4 + 3] > 200 {
			if top < 0 {top = y}
			bottom = y
		}
	}
	if !testing.expectf(t, top >= 0 && bottom - top > H / 3, "flag rows %d..%d", top, bottom) {return}
	tp := out[((top + 2) * W + W / 2) * 4:]
	bp := out[((bottom - 2) * W + W / 2) * 4:]
	testing.expectf(t, tp[0] < 80 && tp[1] < 80 && tp[2] < 80, "top stripe %v, want black", tp[:4])
	testing.expectf(t, bp[0] > 200 && bp[1] > 150 && bp[2] < 100, "bottom stripe %v, want gold", bp[:4])
}

@(test)
emoji_sequences_render_as_one_image :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	saved := text_state
	defer text_state = saved
	if !open_emoji(t) {return}
	defer close_emoji()

	W, H :: 24, 23
	cases := [?]string {
		"😀",
		"🇩🇪", // flag: two regional indicators
		"1️⃣", // keycap: digit, VS16, U+20E3
		"👍🏽", // skin tone modifier
		"👩‍💻", // ZWJ sequence
	}
	for s in cases {
		out: [W * H * 4]u8
		testing.expectf(t, emoji_rgba(s, W, H, out[:]), "%q: no image", s)
		infos, _ := hb.glyphs(text_state.emoji.buffer)
		testing.expectf(t, len(infos) == 1, "%q: %d glyphs, want one ligature", s, len(infos))
		testing.expectf(t, colored_pixels(out[:]) > W * H / 10, "%q: %d coloured pixels", s, colored_pixels(out[:]))
	}

	// Not in the font: no image (not .notdef's).
	for s in ([?]string{"", "\U0010FFFD"}) {
		out: [W * H * 4]u8
		testing.expectf(t, !emoji_rgba(s, W, H, out[:]), "%q: got an image", s)
	}

	// The texture path on a software renderer.
	surf := sdl.CreateSurface(64, 64, .RGBA32)
	defer sdl.DestroySurface(surf)
	text_state.renderer = sdl.CreateSoftwareRenderer(surf)
	testing.expect(t, text_state.renderer != nil)
	defer sdl.DestroyRenderer(text_state.renderer)
	tex := emoji_texture("😀", 14)
	testing.expect(t, tex != nil)
	if tex != nil {testing.expect(t, tex.w == 17 && tex.h == 16)}
	emoji_cache_clear()
}
