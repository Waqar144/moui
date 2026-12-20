// Minimal Odin bindings for stb_image, stb_image_write and stb_image_resize2
// (https://github.com/nothings/stb, public domain / MIT): only what the client uses.
// build_deps.py compiles them from the Odin install's vendor/stb/src into deps/lib (one
// library per target). Ours rather than vendor:stb/image, which has no Android library path.
// The images come back from malloc (free them with image_free); write_png writes with stdio.
package moui_stb

import "core:c"

when ODIN_PLATFORM_SUBTARGET == .Android {
	when ODIN_ARCH == .arm64 {
		LIB_PATH :: #config(MOUI_STB_LIB, "../../deps/lib/android/arm64-v8a/stb.a")
	} else {
		LIB_PATH :: #config(MOUI_STB_LIB, "../../deps/lib/android/x86_64/stb.a")
	}
	foreign import lib {LIB_PATH}
} else when ODIN_OS == .Windows {
	LIB_PATH :: #config(MOUI_STB_LIB, "../../deps/lib/stb.lib")
	foreign import lib {LIB_PATH}
} else {
	LIB_PATH :: #config(MOUI_STB_LIB, "../../deps/lib/stb.a")
	foreign import lib {LIB_PATH, "system:m"}
}

// Pixel layout of resize_uint8_srgb (stbir_pixel_layout).
pixel_layout :: enum c.int {
	BGR       = 0,
	CHANNEL_1 = 1,
	CHANNEL_2 = 2,
	RGB       = 3,
	RGBA      = 4, // alpha not premultiplied
	CHANNEL_4 = 5,
	BGRA      = 6,
	ARGB      = 7,
	ABGR      = 8,
	RA        = 9,
	AR        = 10,
	RGBA_PM   = 11, // alpha premultiplied
	BGRA_PM   = 12,
	ARGB_PM   = 13,
	ABGR_PM   = 14,
	RA_PM     = 15,
	AR_PM     = 16,
}

@(default_calling_convention = "c", link_prefix = "stbi_")
foreign lib {
	load :: proc(filename: cstring, x, y, channels_in_file: ^c.int, desired_channels: c.int) -> [^]byte ---
	load_from_memory :: proc(buffer: [^]byte, len: c.int, x, y, channels_in_file: ^c.int, desired_channels: c.int) -> [^]byte ---
	info :: proc(filename: cstring, x, y, comp: ^c.int) -> c.int ---
	info_from_memory :: proc(buffer: [^]byte, len: c.int, x, y, comp: ^c.int) -> c.int ---
	image_free :: proc(retval_from_load: rawptr) ---
	write_png :: proc(filename: cstring, w, h, comp: c.int, data: rawptr, stride_in_bytes: c.int) -> c.int ---
}

@(default_calling_convention = "c", link_prefix = "stbir_")
foreign lib {
	resize_uint8_srgb :: proc(input_pixels: [^]u8, input_w, input_h: c.int, input_stride_in_bytes: i64, output_pixels: [^]u8, output_w, output_h: c.int, output_stride_in_bytes: i64, pixel_layout: pixel_layout) -> [^]u8 ---
}
