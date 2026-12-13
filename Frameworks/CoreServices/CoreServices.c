/* Placeholder for future implementation.
 * CoreServices is not yet implemented in ravynOS. This stub exists so
 * the framework can be linked; it should eventually contain the
 * CoreServices API surface (FSRef, FSSpec, LaunchServices, etc.). */
#include "CoreServices.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <string.h>

/* placeholder until we write more of this */
int __stub(void)
{
    return 0;
}

/* Scheme, MIME, content-type, item info/attribute, and FSRef open APIs live
 * in LaunchServices.framework, which CoreServices re-exports; keep them out
 * of CoreServices.c so the real LaunchServices database answers directly. */

typedef struct {
    uint8_t opaque[80];
} RavynCoreFSRef;

#pragma pack(push, 2)
typedef struct {
    const RavynCoreFSRef *appRef;
    unsigned long numDocs;
    const RavynCoreFSRef *itemRefs;
    const void *passThruParams;
    uint32_t launchFlags;
    void *asyncRefCon;
} RavynLSLaunchFSRefSpec;
#pragma pack(pop)

typedef struct {
    CFURLRef appURL;
    void *asyncRefCon;
    CFArrayRef itemURLs;
    uint32_t launchFlags;
    const void *passThruParams;
    CFArrayRef taskArgs;
    CFDictionaryRef taskEnv;
} RavynLSLaunchURLSpec;

static CFURLRef
ravyn_url_from_fsref(const RavynCoreFSRef *ref)
{
    if (ref == NULL)
        return NULL;
    const char *path = (const char *)ref->opaque;
    if (memchr(path, '\0', sizeof(ref->opaque)) == NULL || path[0] == '\0')
        return NULL;
    CFStringRef s = CFStringCreateWithCString(kCFAllocatorDefault, path, kCFStringEncodingUTF8);
    if (s == NULL)
        return NULL;
    CFURLRef url = CFURLCreateWithFileSystemPath(kCFAllocatorDefault, s, kCFURLPOSIXPathStyle, false);
    CFRelease(s);
    return url;
}

OSStatus LSOpenFromRefSpec(const void *inLaunchSpec, void *outLaunchedRef)
{
    typedef OSStatus (*LSOpenFromURLSpecFn)(const RavynLSLaunchURLSpec *, CFURLRef *);
    const RavynLSLaunchFSRefSpec *refSpec = (const RavynLSLaunchFSRefSpec *)inLaunchSpec;
    if (refSpec == NULL)
        return -50; /* paramErr */

    LSOpenFromURLSpecFn openFn = (LSOpenFromURLSpecFn)dlsym(RTLD_DEFAULT, "LSOpenFromURLSpec");
    if (openFn == NULL)
        return -10814; /* kLSApplicationNotFoundErr */

    RavynLSLaunchURLSpec urlSpec;
    memset(&urlSpec, 0, sizeof(urlSpec));
    urlSpec.asyncRefCon = refSpec->asyncRefCon;
    urlSpec.launchFlags = refSpec->launchFlags;
    urlSpec.passThruParams = refSpec->passThruParams;

    if (refSpec->appRef != NULL) {
        urlSpec.appURL = ravyn_url_from_fsref(refSpec->appRef);
        if (urlSpec.appURL == NULL)
            return -43; /* fnfErr */
    }

    CFMutableArrayRef items = NULL;
    if (refSpec->numDocs > 0 && refSpec->itemRefs != NULL) {
        items = CFArrayCreateMutable(kCFAllocatorDefault, (CFIndex)refSpec->numDocs,
                                     &kCFTypeArrayCallBacks);
        if (items != NULL) {
            for (unsigned long i = 0; i < refSpec->numDocs; i++) {
                CFURLRef itemURL = ravyn_url_from_fsref(&refSpec->itemRefs[i]);
                if (itemURL != NULL) {
                    CFArrayAppendValue(items, itemURL);
                    CFRelease(itemURL);
                }
            }
            urlSpec.itemURLs = items;
        }
    }

    CFURLRef launchedURL = NULL;
    OSStatus rc = openFn(&urlSpec, outLaunchedRef ? &launchedURL : NULL);

    if (urlSpec.appURL != NULL)
        CFRelease(urlSpec.appURL);
    if (items != NULL)
        CFRelease(items);

    if (rc == 0 && outLaunchedRef != NULL) {
        RavynCoreFSRef *outRef = (RavynCoreFSRef *)outLaunchedRef;
        memset(outRef, 0, sizeof(*outRef));
        if (launchedURL != NULL) {
            CFStringRef pathStr = CFURLCopyFileSystemPath(launchedURL, kCFURLPOSIXPathStyle);
            if (pathStr != NULL) {
                CFStringGetCString(pathStr, (char *)outRef->opaque,
                                   (CFIndex)sizeof(outRef->opaque), kCFStringEncodingUTF8);
                CFRelease(pathStr);
            }
            CFRelease(launchedURL);
        } else if (refSpec->appRef != NULL) {
            *outRef = *refSpec->appRef;
        }
    } else if (launchedURL != NULL) {
        CFRelease(launchedURL);
    }

    return rc;
}

static void
ravyn_ls_persist_handler(CFStringRef dictKey, CFStringRef entryKey, CFStringRef handlerBundleID)
{
    CFStringRef appID = CFSTR("com.apple.LaunchServices");
    CFPropertyListRef existing = CFPreferencesCopyAppValue(dictKey, appID);
    CFMutableDictionaryRef map = NULL;
    if (existing != NULL && CFGetTypeID(existing) == CFDictionaryGetTypeID()) {
        map = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, (CFDictionaryRef)existing);
    } else {
        map = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                          &kCFTypeDictionaryKeyCallBacks,
                                          &kCFTypeDictionaryValueCallBacks);
    }
    if (existing != NULL)
        CFRelease(existing);
    if (map != NULL) {
        CFDictionarySetValue(map, entryKey, handlerBundleID);
        CFPreferencesSetAppValue(dictKey, map, appID);
        CFPreferencesAppSynchronize(appID);
        CFRelease(map);
    }
}

OSStatus LSSetDefaultHandlerForURLScheme(CFStringRef inURLScheme, CFStringRef inHandlerBundleID)
{
    if (inURLScheme == NULL || inHandlerBundleID == NULL)
        return -50; /* paramErr */
    CFMutableStringRef lowerScheme = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, inURLScheme);
    if (lowerScheme != NULL) {
        CFStringLowercase(lowerScheme, NULL);
        ravyn_ls_persist_handler(CFSTR("LSURLSchemeHandlers"), lowerScheme, inHandlerBundleID);
        CFRelease(lowerScheme);
    }
    return 0; /* noErr */
}

OSStatus LSSetDefaultRoleHandlerForContentType(CFStringRef inContentType, uint32_t inRole, CFStringRef inHandlerBundleID)
{
    if (inContentType == NULL || inHandlerBundleID == NULL)
        return -50; /* paramErr */
    CFStringRef key = CFStringCreateWithFormat(kCFAllocatorDefault, NULL, CFSTR("%@#0x%x"),
                                               inContentType, (unsigned int)inRole);
    if (key != NULL) {
        ravyn_ls_persist_handler(CFSTR("LSContentTypeRoleHandlers"), key, inHandlerBundleID);
        CFRelease(key);
    }
    return 0; /* noErr */
}
