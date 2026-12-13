/*
 * CoreUI -- compatibility surface for stock macOS binaries.
 *
 * Firefox's XUL loads CoreUI by name, so the private framework has to exist
 * for dyld to load the application at all.  The only symbol the staged bundle
 * imports from it is CUIDraw, which draws window chrome; ravynOS draws its own
 * chrome through Onyx2D/WindowServer.  The trampoline logs once and returns
 * zero; it never claims a draw happened.
 */
#include <stddef.h>
#include <stdio.h>

typedef struct {
	struct {
		double x;
		double y;
	} origin;
	struct {
		double width;
		double height;
	} size;
} CoreUIRect;

static void
coreui_unimplemented(const char *name)
{
	static int logged;

	if (!logged) {
		logged = 1;
		fprintf(stderr, "[compat] CoreUI: %s is not implemented\n", name);
	}
}

void
CUIDraw(void *renderer, CoreUIRect rect, void *context, const void *options, void **result)
{
	(void)renderer;
	(void)rect;
	(void)context;
	(void)options;
	if (result != NULL)
		*result = NULL;
	coreui_unimplemented("CUIDraw");
}
