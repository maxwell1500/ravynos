/* Placeholder for future implementation.
 * CoreServices is not yet implemented in ravynOS. This stub exists so
 * the framework can be linked; it should eventually contain the
 * CoreServices API surface (FSRef, FSSpec, LaunchServices, etc.). */
#include "CoreServices.h"

/* placeholder until we write more of this */
int __stub(void)
{
    return 0;
}

/* Scheme, MIME, content-type, item info/attribute, and FSRef open APIs live
 * in LaunchServices.framework, which CoreServices re-exports; keep them out
 * of CoreServices.c so the real LaunchServices database answers directly. */

OSStatus LSOpenFromRefSpec(const void *inLaunchSpec, void *outLaunchedRef)
{
    (void)inLaunchSpec;
    (void)outLaunchedRef;
    return -10814; /* kLSApplicationNotFoundErr */
}

OSStatus LSSetDefaultHandlerForURLScheme(CFStringRef inURLScheme, CFStringRef inHandlerBundleID)
{
    return 0; /* noErr */
}

OSStatus LSSetDefaultRoleHandlerForContentType(CFStringRef inContentType, uint32_t inRole, CFStringRef inHandlerBundleID)
{
    return 0; /* noErr */
}
