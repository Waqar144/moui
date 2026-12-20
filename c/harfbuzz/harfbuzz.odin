// Minimal Odin bindings for HarfBuzz 15 (https://harfbuzz.github.io, MIT): only what the client
// uses. build.py downloads HarfBuzz and compiles its amalgamation (src/harfbuzz.cc) and the
// raster library (hb-raster-*.cc: draws color glyphs) into deps/lib without exceptions, RTTI or
// the C++ runtime. HarfBuzz allocates through
// hb_malloc_impl & co. below (compile-time hooks, counted: see memory_stats).
package moui_harfbuzz

import "core:c"
import "core:c/libc"
import "core:sync"

when ODIN_PLATFORM_SUBTARGET == .Android {
	when ODIN_ARCH == .arm64 {
		LIB_PATH :: #config(MOUI_HARFBUZZ_LIB, "../../deps/lib/android/arm64-v8a/harfbuzz.a")
	} else {
		LIB_PATH :: #config(MOUI_HARFBUZZ_LIB, "../../deps/lib/android/x86_64/harfbuzz.a")
	}
	foreign import lib {LIB_PATH, "system:m"} // pthread is in bionic's libc
} else when ODIN_OS == .Windows {
	LIB_PATH :: #config(MOUI_HARFBUZZ_LIB, "../../deps/lib/harfbuzz.lib")
	foreign import lib {LIB_PATH}
} else when ODIN_OS == .Darwin {
	LIB_PATH :: #config(MOUI_HARFBUZZ_LIB, "../../deps/lib/harfbuzz.a")
	foreign import lib {LIB_PATH}
} else {
	LIB_PATH :: #config(MOUI_HARFBUZZ_LIB, "../../deps/lib/harfbuzz.a")
	foreign import lib {LIB_PATH, "system:m", "system:pthread"}
}

Blob :: distinct rawptr
Face :: distinct rawptr
Font :: distinct rawptr
Buffer :: distinct rawptr
Font_Funcs :: distinct rawptr
Raster_Paint :: distinct rawptr
Raster_Image :: distinct rawptr
Codepoint :: u32
Position :: i32
Bool :: c.int

Memory_Mode :: enum c.int {
	DUPLICATE                  = 0,
	READONLY                   = 1,
	WRITABLE                   = 2,
	READONLY_MAY_MAKE_WRITABLE = 3,
}

Glyph_Info :: struct {
	codepoint: Codepoint, // after hb_shape: the glyph id
	mask:      u32,
	cluster:   u32, // byte offset of the glyph's cluster in the UTF-8 text
	var1:      u32,
	var2:      u32,
}

Glyph_Position :: struct {
	x_advance: Position, // font units (see font_set_scale)
	y_advance: Position,
	x_offset:  Position,
	y_offset:  Position,
	var:       u32,
}

Feature :: struct {
	tag:   u32,
	value: u32,
	start: c.uint,
	end:   c.uint,
}

Font_Extents :: struct {
	ascender:  Position, // font units, > 0 above the baseline
	descender: Position, // < 0 below it
	line_gap:  Position,
	_:         [9]Position, // reserved
}

// Pixel box of a raster image (hb_raster_extents_t): y up, origin = bottom-left.
Raster_Extents :: struct {
	x_origin, y_origin:    c.int,
	width, height, stride: c.uint,
}

Destroy_Func :: #type proc "c" (user_data: rawptr)
Glyph_Advance_Func :: #type proc "c" (font: Font, font_data: rawptr, glyph: Codepoint, user_data: rawptr) -> Position

@(default_calling_convention = "c", link_prefix = "hb_")
foreign lib {
	blob_create :: proc(data: [^]u8, length: c.uint, mode: Memory_Mode, user_data: rawptr, destroy: Destroy_Func) -> Blob ---
	blob_destroy :: proc(blob: Blob) ---
	blob_get_data :: proc(blob: Blob, length: ^c.uint) -> [^]u8 ---
	blob_get_length :: proc(blob: Blob) -> c.uint ---

	face_create :: proc(blob: Blob, index: c.uint) -> Face ---
	face_destroy :: proc(face: Face) ---
	face_get_upem :: proc(face: Face) -> c.uint ---
	face_get_glyph_count :: proc(face: Face) -> c.uint ---

	font_create :: proc(face: Face) -> Font ---
	font_destroy :: proc(font: Font) ---
	font_set_scale :: proc(font: Font, x_scale, y_scale: c.int) ---
	font_set_ppem :: proc(font: Font, x_ppem, y_ppem: c.uint) ---
	font_get_h_extents :: proc(font: Font, extents: ^Font_Extents) -> Bool ---
	font_get_glyph_h_advance :: proc(font: Font, glyph: Codepoint) -> Position ---
	font_get_nominal_glyph :: proc(font: Font, unicode: Codepoint, glyph: ^Codepoint) -> Bool ---
	font_create_sub_font :: proc(parent: Font) -> Font ---
	font_set_funcs :: proc(font: Font, klass: Font_Funcs, font_data: rawptr, destroy: Destroy_Func) ---

	font_funcs_create :: proc() -> Font_Funcs ---
	font_funcs_destroy :: proc(ffuncs: Font_Funcs) ---
	font_funcs_make_immutable :: proc(ffuncs: Font_Funcs) ---
	font_funcs_set_glyph_h_advance_func :: proc(ffuncs: Font_Funcs, func: Glyph_Advance_Func, user_data: rawptr, destroy: Destroy_Func) ---

	buffer_create :: proc() -> Buffer ---
	buffer_destroy :: proc(buffer: Buffer) ---
	buffer_reset :: proc(buffer: Buffer) ---
	buffer_clear_contents :: proc(buffer: Buffer) ---
	buffer_add_utf8 :: proc(buffer: Buffer, text: [^]u8, text_length: c.int, item_offset: c.uint, item_length: c.int) ---
	buffer_guess_segment_properties :: proc(buffer: Buffer) ---
	buffer_get_length :: proc(buffer: Buffer) -> c.uint ---
	buffer_get_glyph_infos :: proc(buffer: Buffer, length: ^c.uint) -> [^]Glyph_Info ---
	buffer_get_glyph_positions :: proc(buffer: Buffer, length: ^c.uint) -> [^]Glyph_Position ---

	shape :: proc(font: Font, buffer: Buffer, features: [^]Feature, num_features: c.uint) ---

	ot_color_has_png :: proc(face: Face) -> Bool ---
	ot_color_glyph_reference_png :: proc(font: Font, glyph: Codepoint) -> Blob ---
	ot_color_has_paint :: proc(face: Face) -> Bool --- // COLRv1

	// hb-raster: one color glyph into premultiplied BGRA pixels, rows bottom-up.
	raster_paint_create_or_fail :: proc() -> Raster_Paint ---
	raster_paint_destroy :: proc(paint: Raster_Paint) ---
	raster_paint_set_transform :: proc(paint: Raster_Paint, xx, yx, xy, yy, dx, dy: f32) --- // font units -> pixels
	raster_paint_set_extents :: proc(paint: Raster_Paint, extents: ^Raster_Extents) ---
	raster_paint_glyph_or_fail :: proc(paint: Raster_Paint, font: Font, glyph: Codepoint) -> Bool --- // false: no color paint
	raster_paint_render :: proc(paint: Raster_Paint) -> Raster_Image --- // clears the paint state
	raster_paint_clear :: proc(paint: Raster_Paint) ---
	raster_paint_recycle_image :: proc(paint: Raster_Paint, image: Raster_Image) --- // hands the image back for reuse
	raster_image_get_buffer :: proc(image: Raster_Image) -> [^]u8 ---
	raster_image_get_extents :: proc(image: Raster_Image, extents: ^Raster_Extents) ---
	raster_image_destroy :: proc(image: Raster_Image) ---
}

// Read-only blob over `data` (not copied: it must outlive every face made from the blob).
blob_from_bytes :: proc(data: []byte) -> Blob {
	return blob_create(raw_data(data), c.uint(len(data)), .READONLY, nil, nil)
}

// Glyphs of the shaped `buffer` (valid until the buffer changes).
glyphs :: proc(buffer: Buffer) -> (infos: []Glyph_Info, positions: []Glyph_Position) {
	n: c.uint
	i := buffer_get_glyph_infos(buffer, &n)
	p := buffer_get_glyph_positions(buffer, nil)
	if n == 0 || i == nil || p == nil {return nil, nil}
	return i[:n], p[:n]
}

// ---- memory ----

// HarfBuzz's allocations, counted (all threads).
Memory_Stats :: struct {
	live_allocs: int,
	live_bytes:  int,
	allocs:      int, // allocation calls so far (malloc/calloc + growing realloc)
}

@(private)
stats: Memory_Stats

memory_stats :: proc "contextless" () -> Memory_Stats {
	return {sync.atomic_load(&stats.live_allocs), sync.atomic_load(&stats.live_bytes), sync.atomic_load(&stats.allocs)}
}

@(private)
HEADER :: 16 // keeps the block 16-byte aligned; holds the size

@(private)
counted :: proc "contextless" (p: [^]u8, size: int) -> rawptr {
	if p == nil {return nil}
	(^int)(p)^ = size
	sync.atomic_add(&stats.allocs, 1)
	sync.atomic_add(&stats.live_allocs, 1)
	sync.atomic_add(&stats.live_bytes, size)
	return p[HEADER:]
}

@(export, link_name = "hb_malloc_impl")
hb_malloc_impl :: proc "c" (size: c.size_t) -> rawptr {
	return counted(([^]u8)(libc.malloc(size + HEADER)), int(size))
}

@(export, link_name = "hb_calloc_impl")
hb_calloc_impl :: proc "c" (nmemb, size: c.size_t) -> rawptr {
	if size != 0 && nmemb > (max(c.size_t) - HEADER) / size {return nil}
	return counted(([^]u8)(libc.calloc(1, nmemb * size + HEADER)), int(nmemb * size))
}

@(export, link_name = "hb_realloc_impl")
hb_realloc_impl :: proc "c" (ptr: rawptr, size: c.size_t) -> rawptr {
	if ptr == nil {return hb_malloc_impl(size)}
	old := ([^]u8)(ptr)[-HEADER:]
	old_size := (^int)(old)^
	p := ([^]u8)(libc.realloc(old, size + HEADER))
	if p == nil {return nil}
	(^int)(p)^ = int(size)
	if int(size) > old_size {sync.atomic_add(&stats.allocs, 1)}
	sync.atomic_add(&stats.live_bytes, int(size) - old_size)
	return p[HEADER:]
}

@(export, link_name = "hb_free_impl")
hb_free_impl :: proc "c" (ptr: rawptr) {
	if ptr == nil {return}
	p := ([^]u8)(ptr)[-HEADER:]
	sync.atomic_sub(&stats.live_allocs, 1)
	sync.atomic_sub(&stats.live_bytes, (^int)(p)^)
	libc.free(p)
}
