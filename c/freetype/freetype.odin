// Minimal Odin bindings for FreeType 2.15 (https://freetype.org, FTL): only what the client
// uses. build.py downloads FreeType and compiles the modules in ft_modules.h with the options in
// ft_options.h into deps/lib. The library allocates through `memory` below (counted, see
// memory_stats); create it with new_library.
package moui_freetype

import "core:c"
import "core:c/libc"
import "core:sync"

when ODIN_PLATFORM_SUBTARGET == .Android {
	when ODIN_ARCH == .arm64 {
		LIB_PATH :: #config(MOUI_FREETYPE_LIB, "../../deps/lib/android/arm64-v8a/freetype.a")
	} else {
		LIB_PATH :: #config(MOUI_FREETYPE_LIB, "../../deps/lib/android/x86_64/freetype.a")
	}
	foreign import lib {LIB_PATH}
} else when ODIN_OS == .Windows {
	LIB_PATH :: #config(MOUI_FREETYPE_LIB, "../../deps/lib/freetype.lib")
	foreign import lib {LIB_PATH}
} else {
	LIB_PATH :: #config(MOUI_FREETYPE_LIB, "../../deps/lib/freetype.a")
	foreign import lib {LIB_PATH}
}

Error :: c.int // 0 = success
Long :: c.long
Pos :: c.long // 26.6 fixed point in outlines and metrics
Fixed :: c.long // 16.16

Library :: distinct rawptr
Face :: ^Face_Rec
Glyph_Slot :: ^Glyph_Slot_Rec
Size :: ^Size_Rec
Memory :: ^Memory_Rec

Alloc_Func :: #type proc "c" (memory: Memory, size: c.long) -> rawptr
Free_Func :: #type proc "c" (memory: Memory, block: rawptr)
Realloc_Func :: #type proc "c" (memory: Memory, cur_size, new_size: c.long, block: rawptr) -> rawptr

Memory_Rec :: struct {
	user:    rawptr,
	alloc:   Alloc_Func,
	free:    Free_Func,
	realloc: Realloc_Func,
}

Generic :: struct {
	data:      rawptr,
	finalizer: rawptr,
}

Vector :: struct {
	x, y: Pos,
}

BBox :: struct {
	x_min, y_min, x_max, y_max: Pos,
}

List_Rec :: struct {
	head, tail: rawptr,
}

Face_Rec :: struct {
	num_faces:           Long,
	face_index:          Long,
	face_flags:          Long,
	style_flags:         Long,
	num_glyphs:          Long,
	family_name:         cstring,
	style_name:          cstring,
	num_fixed_sizes:     c.int,
	available_sizes:     rawptr,
	num_charmaps:        c.int,
	charmaps:            rawptr,
	generic:             Generic,
	bbox:                BBox,
	units_per_em:        c.ushort,
	ascender:            c.short,
	descender:           c.short,
	height:              c.short,
	max_advance_width:   c.short,
	max_advance_height:  c.short,
	underline_position:  c.short,
	underline_thickness: c.short,
	glyph:               Glyph_Slot,
	size:                Size,
	charmap:             rawptr,
	driver:              rawptr,
	memory:              Memory,
	stream:              rawptr,
	sizes_list:          List_Rec,
	autohint:            Generic,
	extensions:          rawptr,
	internal:            rawptr,
}

Size_Metrics :: struct {
	x_ppem:      c.ushort,
	y_ppem:      c.ushort,
	x_scale:     Fixed,
	y_scale:     Fixed,
	ascender:    Pos, // 26.6, rounded
	descender:   Pos, // 26.6, rounded, negative
	height:      Pos, // 26.6, rounded
	max_advance: Pos,
}

Size_Rec :: struct {
	face:     Face,
	generic:  Generic,
	metrics:  Size_Metrics,
	internal: rawptr,
}

Glyph_Metrics :: struct {
	width:          Pos,
	height:         Pos,
	hori_bearing_x: Pos,
	hori_bearing_y: Pos,
	hori_advance:   Pos,
	vert_bearing_x: Pos,
	vert_bearing_y: Pos,
	vert_advance:   Pos,
}

Pixel_Mode :: enum u8 {
	NONE  = 0,
	MONO  = 1,
	GRAY  = 2,
	GRAY2 = 3,
	GRAY4 = 4,
	LCD   = 5,
	LCD_V = 6,
	BGRA  = 7,
}

Bitmap :: struct {
	rows:         c.uint,
	width:        c.uint,
	pitch:        c.int,
	buffer:       [^]u8,
	num_grays:    c.ushort,
	pixel_mode:   Pixel_Mode,
	palette_mode: u8,
	palette:      rawptr,
}

Outline :: struct {
	n_contours: c.ushort,
	n_points:   c.ushort,
	points:     [^]Vector,
	tags:       [^]u8,
	contours:   [^]c.ushort,
	flags:      c.int,
}

Glyph_Format :: enum c.int {
	NONE      = 0,
	COMPOSITE = 'c' << 24 | 'o' << 16 | 'm' << 8 | 'p',
	BITMAP    = 'b' << 24 | 'i' << 16 | 't' << 8 | 's',
	OUTLINE   = 'o' << 24 | 'u' << 16 | 't' << 8 | 'l',
	PLOTTER   = 'p' << 24 | 'l' << 16 | 'o' << 8 | 't',
	SVG       = 'S' << 24 | 'V' << 16 | 'G' << 8 | ' ',
}

Glyph_Slot_Rec :: struct {
	library:             Library,
	face:                Face,
	next:                Glyph_Slot,
	glyph_index:         c.uint,
	generic:             Generic,
	metrics:             Glyph_Metrics,
	linear_hori_advance: Fixed,
	linear_vert_advance: Fixed,
	advance:             Vector,
	format:              Glyph_Format,
	bitmap:              Bitmap,
	bitmap_left:         c.int,
	bitmap_top:          c.int,
	outline:             Outline,
	num_subglyphs:       c.uint,
	subglyphs:           rawptr,
	control_data:        rawptr,
	control_len:         c.long,
	lsb_delta:           Pos,
	rsb_delta:           Pos,
	other:               rawptr,
	internal:            rawptr,
}

Render_Mode :: enum c.int {
	NORMAL = 0,
	LIGHT  = 1,
	MONO   = 2,
	LCD    = 3,
	LCD_V  = 4,
	SDF    = 5,
}

FACE_FLAG_SCALABLE :: 1 << 0

// FT_Load_Glyph flags.
LOAD_DEFAULT :: 0
LOAD_NO_HINTING :: 1 << 1
LOAD_RENDER :: 1 << 2
LOAD_NO_BITMAP :: 1 << 3
LOAD_FORCE_AUTOHINT :: 1 << 5
LOAD_TARGET_NORMAL :: i32(Render_Mode.NORMAL) << 16
LOAD_TARGET_LIGHT :: i32(Render_Mode.LIGHT) << 16

@(default_calling_convention = "c", link_prefix = "FT_")
foreign lib {
	New_Library :: proc(memory: Memory, alibrary: ^Library) -> Error ---
	Add_Default_Modules :: proc(library: Library) ---
	Done_Library :: proc(library: Library) -> Error ---
	New_Memory_Face :: proc(library: Library, file_base: [^]u8, file_size: Long, face_index: Long, aface: ^Face) -> Error ---
	Done_Face :: proc(face: Face) -> Error ---
	Set_Pixel_Sizes :: proc(face: Face, pixel_width, pixel_height: c.uint) -> Error ---
	Set_Char_Size :: proc(face: Face, char_width, char_height: Pos, horz_resolution, vert_resolution: c.uint) -> Error ---
	Get_Char_Index :: proc(face: Face, charcode: c.ulong) -> c.uint ---
	Load_Glyph :: proc(face: Face, glyph_index: c.uint, load_flags: i32) -> Error ---
	Get_Advance :: proc(face: Face, gindex: c.uint, load_flags: i32, padvance: ^Fixed) -> Error ---
	Render_Glyph :: proc(slot: Glyph_Slot, render_mode: Render_Mode) -> Error ---
	Outline_Translate :: proc(outline: ^Outline, x_offset, y_offset: Pos) ---
}

// ---- memory ----

// FreeType's allocations, counted. Live counts include the library's own bookkeeping.
Memory_Stats :: struct {
	live_allocs: int,
	live_bytes:  int,
	allocs:      int, // allocation calls so far (malloc + growing realloc)
}

@(private)
stats: Memory_Stats

// Allocator handed to FreeType by new_library: libc's heap with a size header, counted.
memory := Memory_Rec {
	alloc   = ft_alloc,
	free    = ft_free,
	realloc = ft_realloc,
}

memory_stats :: proc "contextless" () -> Memory_Stats {
	return {sync.atomic_load(&stats.live_allocs), sync.atomic_load(&stats.live_bytes), sync.atomic_load(&stats.allocs)}
}

@(private)
HEADER :: 16 // keeps the block 16-byte aligned; holds the size

@(private)
ft_alloc :: proc "c" (_: Memory, size: c.long) -> rawptr {
	if size <= 0 {return nil}
	p := ([^]u8)(libc.malloc(uint(size) + HEADER))
	if p == nil {return nil}
	(^int)(p)^ = int(size)
	sync.atomic_add(&stats.allocs, 1)
	sync.atomic_add(&stats.live_allocs, 1)
	sync.atomic_add(&stats.live_bytes, int(size))
	return p[HEADER:]
}

@(private)
ft_free :: proc "c" (_: Memory, block: rawptr) {
	if block == nil {return}
	p := ([^]u8)(block)[-HEADER:]
	sync.atomic_sub(&stats.live_allocs, 1)
	sync.atomic_sub(&stats.live_bytes, (^int)(p)^)
	libc.free(p)
}

@(private)
ft_realloc :: proc "c" (m: Memory, _: c.long, new_size: c.long, block: rawptr) -> rawptr {
	if block == nil {return ft_alloc(m, new_size)}
	if new_size <= 0 {
		ft_free(m, block)
		return nil
	}
	old := ([^]u8)(block)[-HEADER:]
	old_size := (^int)(old)^
	p := ([^]u8)(libc.realloc(old, uint(new_size) + HEADER))
	if p == nil {return nil}
	(^int)(p)^ = int(new_size)
	if int(new_size) > old_size {sync.atomic_add(&stats.allocs, 1)}
	sync.atomic_add(&stats.live_bytes, int(new_size) - old_size)
	return p[HEADER:]
}

// A library with the modules of ft_modules.h, allocating through `memory`.
new_library :: proc() -> (lib: Library, err: Error) {
	err = New_Library(&memory, &lib)
	if err != 0 {return nil, err}
	Add_Default_Modules(lib)
	return lib, 0
}
