package backend

// Text through FreeType + HarfBuzz (text_ft.odin), drawn into a software renderer.

import "core:fmt"
import "core:log"
import "core:mem"
import "core:mem/virtual"
import "core:sync"
import "core:testing"
import ft "gui:c/freetype"
import hb "gui:c/harfbuzz"
import sdl "vendor:sdl3"

TEST_ASSETS :: #config(GUI_TEST_ASSETS, "assets")

@(private = "file")
TEST_FONTS := [?]Font_Def {
	{"fonts/NotoSans-Regular.ttf", 14},
	{"fonts/NotoSans-Regular.ttf", 13},
	{"fonts/NotoSans-Italic.ttf", 15},
	{"fonts/NotoSans-Bold.ttf", 19},
	{"fonts/NotoSansMono-Regular.ttf", 13},
	{"fonts/NotoSans-Italic.ttf", 14},
	{"fonts/NotoSans-BoldItalic.ttf", 14},
	{"fonts/NotoSansMono-Regular.ttf", 16},
	{"fonts/NotoSans-Regular.ttf", 14}, // same file and size as 0: shares its face
}

@(private = "file")
TEST_STRINGS := [?]string {
	"Hello, world!",
	"AVAVA Ta To Wo yy ff fi fl",
	"Ünïcödé àccénts: ÀÉÎÕÜ çñ ß",
	"The quick brown fox jumps over the lazy dog 0123456789",
	"func main() { return x->y; } // mono",
	"   leading and trailing spaces   ",
	"", // icons (PUA)
	"Ꭿ unknown glyphs ☃ ⌘",
}

@(private = "file")
SURF_W, SURF_H :: 640, 64

// TEST_FONTS at `density`, drawing into `surf` (software renderer).
@(private = "file")
open_fonts :: proc(t: ^testing.T, density: f32) -> (surf: ^sdl.Surface, ok: bool) {
	text_state = {}
	measure_cache = {}
	text_state_setup(TEST_ASSETS, density, TEST_FONTS[:]) // tests run from the repo root
	surf = sdl.CreateSurface(SURF_W, SURF_H, .RGBA32)
	text_state.renderer = sdl.CreateSoftwareRenderer(surf)
	if !testing.expect(t, text_state.renderer != nil) {return surf, false}
	ok = ft_init(text_state.renderer) && ft_open(TEST_ASSETS, density)
	testing.expect(t, ok)
	text_state.inited = ok
	return surf, ok
}

@(private = "file")
close_fonts :: proc(surf: ^sdl.Surface) {
	ft_shutdown()
	emoji_cache_clear()
	emoji_font_close()
	if text_state.renderer != nil {sdl.DestroyRenderer(text_state.renderer)}
	sdl.DestroySurface(surf)
	font_files_release()
	free_all(context.temp_allocator)
	virtual.arena_destroy(&text_state.arena)
	text_state = {}
	measure_cache = {}
}

@(private = "file")
Ink :: struct {
	x0, y0, x1, y1: int, // inclusive; x0 > x1 when empty
	sum:            int, // total coverage
}

@(private = "file")
clear_surface :: proc() {
	_ = sdl.SetRenderDrawColor(text_state.renderer, 0, 0, 0, 255)
	_ = sdl.RenderClear(text_state.renderer)
}

@(private = "file")
ink_of :: proc(surf: ^sdl.Surface) -> (ink: Ink) {
	_ = sdl.FlushRenderer(text_state.renderer)
	ink = {SURF_W, SURF_H, -1, -1, 0}
	px := ([^]u8)(surf.pixels)
	for y in 0 ..< int(surf.h) {
		for x in 0 ..< int(surf.w) {
			v := int(px[y * int(surf.pitch) + x * 4]) // red channel of white text
			if v < 8 {continue}
			ink.sum += v
			ink.x0, ink.y0, ink.x1, ink.y1 = min(ink.x0, x), min(ink.y0, y), max(ink.x1, x), max(ink.y1, y)
		}
	}
	return
}

@(private = "file")
WHITE :: [4]u8{255, 255, 255, 255}


@(test)
ft_atlas_overflow_clears_and_redraws :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	surf, ok := open_fonts(t, 1)
	defer close_fonts(surf)
	if !ok {return}
	clear_surface()
	ft_draw(3, 19, "Hg", 4, 8, WHITE)
	want := ink_of(surf)

	// A small atlas, filled by many distinct glyphs of the 19 px bold font.
	ft_state.atlas = {
		w = 96,
		h = 96,
	}
	for i in 0 ..< 400 {
		clear_surface()
		ft_draw(3, 19, fmt.tprintf("%r%r", rune('A' + i % 58), rune(0xC0 + i % 64)), 4, 8, WHITE)
	}
	testing.expectf(t, ft_state.atlas_clears > 2, "atlas cleared %d times", ft_state.atlas_clears)
	clear_surface()
	ft_draw(3, 19, "Hg", 4, 8, WHITE)
	got := ink_of(surf)
	testing.expectf(t, got == want, "after clears: ink %v, want %v", got, want)
}

// A second identical frame allocates nothing: shaped runs, glyphs and emoji are cached.
@(test)
ft_steady_frame_allocates_nothing :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	surf, ok := open_fonts(t, 1)
	defer close_fonts(surf)
	if !ok {return}
	frame :: proc() {
		clear_surface()
		for s, i in TEST_STRINGS {
			ft_draw(u16(i % len(TEST_FONTS)), 14, s, 4, f32(i * 6), WHITE)
		}
		ft_draw(0, 14, "Emoji 😀 and 👍🏽 in a line", 4, 40, WHITE) // plain path draws them as glyphs
		if text_state.emoji.font != nil {
			_ = emoji_texture("😀", 14)
			_ = emoji_texture("🇩🇪", 14)
		}
		_, _ = ft_measure(2, 14, "measured too")
	}
	frame()
	tracking: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracking, context.allocator)
	defer mem.tracking_allocator_destroy(&tracking)
	ft0, hb0 := ft.memory_stats(), hb.memory_stats()
	{
		context.allocator = mem.tracking_allocator(&tracking)
		context.temp_allocator = mem.tracking_allocator(&tracking)
		frame()
	}
	ft1, hb1 := ft.memory_stats(), hb.memory_stats()
	testing.expect_value(t, ft1.allocs - ft0.allocs, 0)
	testing.expect_value(t, hb1.allocs - hb0.allocs, 0)
	testing.expect_value(t, tracking.total_allocation_count, 0)
}

// Many distinct runs (more than the shape cache holds) leave FreeType's and HarfBuzz's live
// memory where it was after warm-up.
@(test)
ft_memory_is_bounded :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	surf, ok := open_fonts(t, 1)
	defer close_fonts(surf)
	if !ok {return}
	run :: proc(i: int) {
		s := fmt.tprintf("message %d: %x %r", i, i * 7919, rune(0x400 + i % 200))
		ft_draw(u16(i % 7), 14, s, 4, 8, WHITE)
		free_all(context.temp_allocator)
	}
	for i in 0 ..< FT_SHAPE_CAP {run(i)} // every font and rune once
	ft0, hb0 := ft.memory_stats(), hb.memory_stats()
	for i in FT_SHAPE_CAP ..< 4 * FT_SHAPE_CAP {run(i)}
	ft1, hb1 := ft.memory_stats(), hb.memory_stats()
	testing.expectf(t, ft_state.shape_clears > 0, "shape cache never filled")
	testing.expectf(t, ft1.live_bytes - ft0.live_bytes <= 0, "FreeType grew by %d bytes", ft1.live_bytes - ft0.live_bytes)
	testing.expectf(t, hb1.live_bytes - hb0.live_bytes <= 0, "HarfBuzz grew by %d bytes", hb1.live_bytes - hb0.live_bytes)
}

// Crisp at 1x: horizontal edges snap to whole pixels (light autohinting: the bar of a "-" is one
// nearly full row, not two half-covered ones), and the same letters look the same wherever they
// sit (whole-pixel pen positions and origins).
@(test)
ft_text_is_crisp :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	surf, ok := open_fonts(t, 1)
	defer close_fonts(surf)
	if !ok {return}
	px := ([^]u8)(surf.pixels)
	at :: proc(px: [^]u8, surf: ^sdl.Surface, x, y: int) -> u8 {return px[y * int(surf.pitch) + x * 4]}

	clear_surface()
	ft_draw(0, 14, "-", 4, 8.4, WHITE)
	ink := ink_of(surf)
	full, faint := 0, 0 // rows whose inner pixels are all >= 224, all <= 48
	for y in ink.y0 ..= ink.y1 {
		lo, hi: u8 = 255, 0
		for x in ink.x0 + 1 ..< ink.x1 {
			v := at(px, surf, x, y)
			lo, hi = min(lo, v), max(hi, v)
		}
		if lo >= 224 {full += 1} else if hi <= 48 {faint += 1}
	}
	rows := ink.y1 - ink.y0 + 1
	testing.expectf(t, ink.x1 - ink.x0 >= 2 && full >= 1 && full + faint == rows, "bar of -: %d full, %d faint of %d rows (%v)", full, faint, rows, ink)

	// "nn" twice in one run, drawn at a fractional origin: both pairs have the same pixels.
	clear_surface()
	ft_draw(0, 14, "nn nn", 10.4, 8.4, WHITE)
	ink = ink_of(surf)
	w, _ := ft_measure(0, 14, "nn ")
	shift := int(w)
	same := true
	for y in ink.y0 ..= ink.y1 {
		for x in ink.x0 ..< ink.x0 + shift {
			if at(px, surf, x, y) != at(px, surf, x + shift, y) {same = false}
		}
	}
	testing.expectf(t, same, "the two \"nn\" differ (shift %d, ink %v)", shift, ink)
	clear_surface()
	ft_draw(0, 14, "nn nn", 10, 8, WHITE)
	testing.expect_value(t, ink_of(surf), ink)
}

@(test)
contrast_classes_of_theme_colors :: proc(t: ^testing.T) {
	testing.expect_value(t, contrast_of({222, 225, 232, 255}), Contrast.Light_Text) // dark theme text
	testing.expect_value(t, contrast_of({255, 255, 255, 255}), Contrast.Light_Text) // text on accent
	testing.expect_value(t, contrast_of({140, 146, 163, 255}), Contrast.Mid_Text) // dark theme muted
	testing.expect_value(t, contrast_of({105, 112, 130, 255}), Contrast.Mid_Text) // light theme muted
	testing.expect_value(t, contrast_of({28, 31, 40, 255}), Contrast.Dark_Text) // light theme text
}

// Ink stays inside the run's box: from the origin, `measure` wide, below the top, not clipped.
@(test)
ft_draws_inside_its_box :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	for density in ([?]f32{1, 2}) {
		surf, ok := open_fonts(t, density)
		defer close_fonts(surf)
		if !ok {return}
		for def, id in TEST_FONTS {
			for s in TEST_STRINGS[:5] {
				clear_surface()
				ft_draw(u16(id), u16(def.size), s, 4, 8, WHITE)
				ink := ink_of(surf)
				w, _ := ft_measure(u16(id), u16(def.size), s)
				if ink.x1 < 0 {continue} // nothing drawn (icons font without these glyphs)
				testing.expectf(
					t,
					ink.x0 >= 4 && ink.x1 < 4 + int(w) && ink.y0 >= 8 && ink.y1 < SURF_H - 1,
					"density %v font %d %q: ink %v, box from (4, 8), %v wide",
					density,
					id,
					s,
					ink,
					w,
				)
			}
		}
	}
}

// A reopen that fails partway (density change, a font missing) leaves no face open: drawing and
// measuring then do nothing instead of using a closed face.
@(test)
ft_failed_reopen_draws_nothing :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	surf, ok := open_fonts(t, 1)
	defer close_fonts(surf)
	if !ok {return}
	ft_close()
	text_state.defs[3].path = "fonts/missing.ttf" // fonts 0-2 open, then this one fails
	{
		context.logger = log.nil_logger() // the expected "could not read font" error fails a test
		testing.expect(t, !ft_open(TEST_ASSETS, 2))
	}
	testing.expect_value(t, ft_state.n_faces, 0)
	clear_surface()
	ft_draw(0, 14, "Hello", 4, 8, WHITE)
	testing.expect(t, ink_of(surf).x1 < 0)
	_, ok = ft_measure(5, 14, "Hello")
	testing.expect(t, !ok)
}

// A new font size takes effect at the next text_set_density, at the same density too, and leaves
// the other fonts alone, also one that shared the opened font.
@(test)
ft_font_size_change :: proc(t: ^testing.T) {
	sync.guard(&text_test_lock)
	surf, ok := open_fonts(t, 1)
	defer close_fonts(surf)
	if !ok {return}
	before, _ := ft_measure(0, 14, "Hello")
	text_set_font_size(0, 28)
	text_set_density(TEST_ASSETS, 1)
	after, _ := ft_measure(0, 28, "Hello")
	shared, _ := ft_measure(8, 14, "Hello")
	testing.expectf(t, abs(after - 2 * before) < 3, "%v -> %v", before, after)
	testing.expect_value(t, shared, before)
}
