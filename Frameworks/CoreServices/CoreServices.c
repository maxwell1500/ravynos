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

/* Scheme, MIME, and content-type handler lookups live in
 * LaunchServices.framework, which CoreServices re-exports; keep them out of
 * CoreServices.c so the real LaunchServices database answers directly. */

/* Pre-10.15 LaunchServices application lookups used by Gecko / XUL.
 * In ravynOS, default handlers are not in a system database, so report the
 * honest result: kLSApplicationNotFoundErr (-10814). */
OSStatus LSGetApplicationForInfo(OSType inType, OSType inCreator, CFStringRef inExtension, uint32_t inRoleMask, void *outAppRef, CFURLRef *outAppURL)
{
    if (outAppURL)
        *outAppURL = NULL;
    return -10814; /* kLSApplicationNotFoundErr */
}

OSStatus LSGetApplicationForItem(void *inItemRef, uint32_t inRoleMask, void *outAppRef, CFURLRef *outAppURL)
{
    if (outAppURL)
        *outAppURL = NULL;
    return -10814; /* kLSApplicationNotFoundErr */
}

OSStatus LSCopyItemAttribute(CFURLRef inItemURL, uint32_t whichInfo, CFStringRef inAttributeName, CFTypeRef *outValue)
{
    if (outValue)
        *outValue = NULL;
    return -10814; /* kLSApplicationNotFoundErr */
}

OSStatus LSCopyItemInfoForURL(CFURLRef inURL, uint32_t inWhichInfo, void *outItemInfo)
{
    return -10814; /* kLSApplicationNotFoundErr */
}

OSStatus LSOpenFSRef(const void *inRef, void *outLaunchedRef)
{
    return -10814; /* kLSApplicationNotFoundErr */
}

OSStatus LSOpenFromRefSpec(const void *inLaunchSpec, void *outLaunchedRef)
{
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
