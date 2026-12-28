/*
 * Metal -- ravynOS Metal surface.
 *
 * ravynOS has no Metal GPU driver; device creation queries report no Metal
 * hardware cleanly so callers fall back to OpenGL/software rendering.
 */
#include "CoreFoundation.h"

#define MTL_EXPORT __attribute__((visibility("default")))

void *MTL_EXPORT
MTLCreateSystemDefaultDevice(void)
{
	return NULL;
}

CFArrayRef MTL_EXPORT
MTLCopyAllDevices(void)
{
	return CFArrayCreate(kCFAllocatorDefault, NULL, 0, &kCFTypeArrayCallBacks);
}
