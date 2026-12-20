/* Force-included when building FreeType (see build.py): our module list and options instead of
 * FreeType's defaults. Our include dir (third_party/freetype) is on the include path. */
#define FT2_BUILD_LIBRARY 1
#define FT_CONFIG_MODULES_H <ft_modules.h>
#define FT_CONFIG_OPTIONS_H <ft_options.h>

/* No exported API: with -fvisibility=hidden our copy stays inside the binary, so it cannot be
 * mixed up with a system FreeType that another library loads. FreeType marks its API
 * visibility("default") on GCC and Clang; take that back. */
#include <freetype/config/public-macros.h>
#undef FT_PUBLIC_FUNCTION_ATTRIBUTE
#define FT_PUBLIC_FUNCTION_ATTRIBUTE
