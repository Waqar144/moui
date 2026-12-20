package backend

// Native open-file dialog and URL opening: thin wrappers over SDL3 so app code never touches
// SDL's C callbacks or thread synchronization directly.

import "base:runtime"
import "core:c"
import "core:log"
import "core:strings"
import "core:sync"
import sdl "vendor:sdl3"

File_Filter :: struct {
	name:    string,
	pattern: string, // semicolon-separated extensions without dots, e.g. "md;markdown", or "*"
}

@(private = "file")
Dialog_State :: struct {
	mu:          sync.Mutex,
	open:        bool,
	filters:     []sdl.DialogFileFilter,
	default_loc: cstring,
	results:     [dynamic]string,
	has_result:  bool,
}

@(private = "file")
dialog: Dialog_State

// Opens the OS native file picker asynchronously (non-blocking). When the user picks file(s)
// or cancels, the UI loop is woken and `take_opened_files` returns `ready = true`. Ignored
// while a dialog is already open.
open_file_dialog :: proc(filters: []File_Filter = nil, default_location: string = "", allow_many := false) {
	sync.mutex_lock(&dialog.mu)
	if dialog.open {
		sync.mutex_unlock(&dialog.mu)
		return
	}
	dialog.open = true
	dialog_free_args_locked()
	if len(filters) > 0 {
		dialog.filters = make([]sdl.DialogFileFilter, len(filters))
		for f, i in filters {
			dialog.filters[i] = {
				name    = strings.clone_to_cstring(f.name),
				pattern = strings.clone_to_cstring(f.pattern),
			}
		}
	}
	if default_location != "" {
		dialog.default_loc = strings.clone_to_cstring(default_location)
	}
	f_ptr := raw_data(dialog.filters) if len(dialog.filters) > 0 else nil
	f_len := c.int(len(dialog.filters))
	loc := dialog.default_loc
	sync.mutex_unlock(&dialog.mu)

	sdl.ShowOpenFileDialog(dialog_callback, nil, plat.window, f_ptr, f_len, loc, allow_many)
}

// Returns the paths picked in the native open dialog, consuming the result. Returns `ready = true`
// once the dialog finishes even if the user cancelled (in which case `paths` is nil/empty).
take_opened_files :: proc(allocator := context.temp_allocator) -> (paths: []string, ready: bool) {
	sync.mutex_lock(&dialog.mu)
	defer sync.mutex_unlock(&dialog.mu)
	if !dialog.has_result {return nil, false}
	if len(dialog.results) > 0 {
		paths = make([]string, len(dialog.results), allocator)
		for p, i in dialog.results {
			paths[i] = strings.clone(p, allocator)
		}
	}
	dialog_clear_results_locked()
	return paths, true
}

// Convenience wrapper returning the first path picked in the native open dialog, if any.
take_opened_file :: proc(allocator := context.temp_allocator) -> (path: string, ok: bool) {
	paths, ready := take_opened_files(allocator)
	if !ready || len(paths) == 0 {return "", false}
	return paths[0], true
}

// Opens a URL (http, https, mailto, ...) in the OS default handler.
open_url :: proc(url: string) -> bool {
	if url == "" {return false}
	if !sdl.OpenURL(strings.clone_to_cstring(url, context.temp_allocator)) {
		log.warnf("SDL_OpenURL failed: %s", sdl.GetError())
		return false
	}
	return true
}

@(private)
dialog_cleanup :: proc() {
	sync.mutex_lock(&dialog.mu)
	defer sync.mutex_unlock(&dialog.mu)
	dialog_free_args_locked()
	dialog_clear_results_locked()
	dialog.open = false
}

@(private = "file")
dialog_free_args_locked :: proc() {
	for f in dialog.filters {
		delete(f.name)
		delete(f.pattern)
	}
	delete(dialog.filters)
	dialog.filters = nil
	if dialog.default_loc != nil {
		delete(dialog.default_loc)
		dialog.default_loc = nil
	}
}

@(private = "file")
dialog_clear_results_locked :: proc() {
	for p in dialog.results {
		delete(p)
	}
	delete(dialog.results)
	dialog.results = nil
	dialog.has_result = false
}

@(private = "file")
dialog_callback :: proc "c" (userdata: rawptr, filelist: [^]cstring, filter: c.int) {
	context = runtime.default_context()
	sync.mutex_lock(&dialog.mu)
	dialog_free_args_locked()
	dialog.open = false
	dialog_clear_results_locked()
	if filelist == nil {
		log.warnf("open file dialog failed: %s", sdl.GetError())
	} else {
		for i := 0; filelist[i] != nil; i += 1 {
			append(&dialog.results, strings.clone(string(filelist[i])))
		}
	}
	dialog.has_result = true
	sync.mutex_unlock(&dialog.mu)
	wake_ui(nil)
}
