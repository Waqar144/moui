package touch

import "core:testing"

@(test)
tap_within_slop :: proc(t: ^testing.T) {
	g: Gesture
	testing.expect(t, down(&g, 1, {100, 100}, 0))
	testing.expect_value(t, move(&g, 1, {104, 97}, 0.05), [2]f32{})
	tap, fling, scroll, ok := up(&g, 1, {105, 98}, 0.1)
	testing.expect(t, ok && tap)
	testing.expect_value(t, fling, [2]f32{})
	testing.expect_value(t, scroll, [2]f32{})
	testing.expect(t, !g.active)
}

@(test)
drag_scrolls_along_the_first_axis :: proc(t: ^testing.T) {
	g: Gesture
	down(&g, 1, {100, 100}, 0)
	// Leaving the slop: the step covers the whole way from the start (content under the finger).
	testing.expect_value(t, move(&g, 1, {103, 120}, 0.02), [2]f32{0, 20})
	// x moves are dropped once locked to y.
	testing.expect_value(t, move(&g, 1, {130, 110}, 0.04), [2]f32{0, -10})
	tap, _, _, ok := up(&g, 1, {130, 110}, 0.2)
	testing.expect(t, ok && !tap)
}

@(test)
fast_release_flings :: proc(t: ^testing.T) {
	g: Gesture
	down(&g, 1, {0, 500}, 0)
	for i in 1 ..= 10 {move(&g, 1, {0, 500 - f32(i) * 20}, f64(i) * 0.01)} 	// 2000 px/s up
	_, fling, _, _ := up(&g, 1, {0, 300}, 0.105)
	testing.expectf(t, fling.y < -1500 && fling.y > -2500 && fling.x == 0, "fling %v", fling)
}

@(test)
rest_before_release_does_not_fling :: proc(t: ^testing.T) {
	g: Gesture
	down(&g, 1, {0, 500}, 0)
	for i in 1 ..= 10 {move(&g, 1, {0, 500 - f32(i) * 20}, f64(i) * 0.01)}
	_, fling, _, _ := up(&g, 1, {0, 300}, 0.5)
	testing.expect_value(t, fling, [2]f32{})
}

@(test)
second_finger_ignored :: proc(t: ^testing.T) {
	g: Gesture
	down(&g, 1, {0, 0}, 0)
	testing.expect(t, !down(&g, 2, {50, 50}, 0.01))
	testing.expect_value(t, move(&g, 2, {50, 150}, 0.02), [2]f32{})
	_, _, _, ok := up(&g, 2, {50, 150}, 0.03)
	testing.expect(t, !ok)
	testing.expect(t, g.active)
	cancel(&g, 1)
	testing.expect(t, !g.active)
}

@(test)
fling_decays_to_its_distance :: proc(t: ^testing.T) {
	f: Fling
	fling_start(&f, {0, 2000})
	total: f32
	frames := 0
	for fling_active(f) && frames < 1000 {
		total += fling_step(&f, 1.0 / 60).y
		frames += 1
	}
	testing.expectf(t, total > 490 && total <= 500, "distance %v (v / decay = 500)", total)
	testing.expectf(t, frames < 120, "stops within 2 s (%d frames)", frames)
}
