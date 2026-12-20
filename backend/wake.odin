package backend

import "core:sync"
import sdl "vendor:sdl3"

// Wakes the UI thread when it is blocked in SDL_WaitEvent: other threads push one registered
// user event (SDL_PushEvent is thread-safe). The event itself carries no data.
wake_event: u32 // atomic; 0 until wake_init

wake_init :: proc() {
	sync.atomic_store(&wake_event, sdl.RegisterEvents(1))
}

// Callable from any thread (a "c" proc taking user data, e.g. a net thread's wake callback).
wake_ui :: proc "c" (_: rawptr) {
	t := sync.atomic_load(&wake_event)
	if t == 0 {return}
	e: sdl.Event
	e.type = sdl.EventType(t)
	e.common.type = sdl.EventType(t)
	_ = sdl.PushEvent(&e)
}
