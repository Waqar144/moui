package testkit

// Golden files and fixtures. Paths are relative to the repo root, where build.py runs the tests.
//
//   testkit.expect_golden(t, doc.dump(&d), "tests/fixtures/showcase.golden")
//
// Update the files after an intended change: ./build.py test -- -define:UPDATE_GOLDEN=true
// (then review the diff in git). A trailing newline is ignored when comparing and written on update.

import "base:runtime"
import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"

UPDATE_GOLDEN :: #config(UPDATE_GOLDEN, false)
FIXTURE_DIR :: #config(GUI_FIXTURE_DIR, "tests/fixtures/")
MAX_DIFF_LINES :: 5

// Content of `tests/fixtures/<path>` (temp-allocated). A missing file fails the test (log.error)
// and returns "".
fixture :: proc(path: string, loc := #caller_location) -> string {
	full := strings.concatenate({FIXTURE_DIR, path}, context.temp_allocator)
	data, err := os.read_entire_file(full, context.temp_allocator)
	if err != nil {
		log.errorf("cannot read fixture %s (tests run from the repo root): %v", full, err, location = loc)
		return ""
	}
	return string(data)
}

expect_golden :: proc(t: ^testing.T, got: string, path: string, loc := #caller_location) {
	when UPDATE_GOLDEN {
		write_golden(t, got, path, loc)
		return
	}
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		testing.expectf(
			t,
			false,
			"golden file %s: %v\n  create it with: ./build.py test -- -define:UPDATE_GOLDEN=true",
			path,
			err,
			loc = loc,
		)
		return
	}
	want := string(data)
	if strings.trim_suffix(got, "\n") != strings.trim_suffix(want, "\n") {
		testing.expectf(
			t,
			false,
			"golden file %s differs (update: ./build.py test -- -define:UPDATE_GOLDEN=true):\n%s",
			path,
			line_diff(want, got),
			loc = loc,
		)
	}
}

@(private = "file")
write_golden :: proc(t: ^testing.T, got: string, path: string, loc: runtime.Source_Code_Location) {
	text := got if strings.has_suffix(got, "\n") else strings.concatenate({got, "\n"}, context.temp_allocator)
	_ = os.make_directory_all(filepath.dir(path))
	err := os.write_entire_file(path, text)
	testing.expectf(t, err == nil, "cannot write golden file %s: %v", path, err, loc = loc)
}

// The first MAX_DIFF_LINES differing lines of `want` and `got`, with line numbers (temp-allocated).
// "" when equal (trailing newline ignored).
line_diff :: proc(want, got: string) -> string {
	w := strings.split_lines(strings.trim_suffix(want, "\n"), context.temp_allocator)
	g := strings.split_lines(strings.trim_suffix(got, "\n"), context.temp_allocator)
	sb := strings.builder_make(context.temp_allocator)
	shown, total := 0, 0
	for i in 0 ..< max(len(w), len(g)) {
		wl := w[i] if i < len(w) else "<missing>"
		gl := g[i] if i < len(g) else "<missing>"
		if wl == gl && i < len(w) && i < len(g) {continue}
		total += 1
		if shown < MAX_DIFF_LINES {
			fmt.sbprintf(&sb, "  line %d:\n    want: %s\n    got:  %s\n", i + 1, wl, gl)
			shown += 1
		}
	}
	if total > shown {fmt.sbprintf(&sb, "  ... and %d more differing lines\n", total - shown)}
	return strings.to_string(sb)
}
