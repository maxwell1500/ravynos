/*
 * ApplicationServices.framework runtime for ravynOS.
 *
 * ApplicationServices is the umbrella for CoreGraphics, CoreText, CoreImage,
 * ATS, ColorSync, PrintCore and the Carbon-era process/accessibility calls.
 * CoreGraphics and CoreText are their own frameworks here and are re-exported;
 * this file implements the process, accessibility, PrintCore, HIShape, and
 * Carbon Pasteboard entry points.
 *
 * Everything answers honestly: a process query describes this process
 * truthfully, and accessibility trust/UI-automation checks report "not trusted"
 * / "API disabled" rather than granting access this system cannot enforce.
 */

#include <CoreFoundation/CoreFoundation.h>
#include <CoreFoundation/CFRuntime.h>
#include <CoreGraphics/CoreGraphics.h>
#include <dispatch/dispatch.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <math.h>
#include <pthread.h>
#include <servers/bootstrap.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

extern mach_port_t bootstrap_port;
extern void bootstrap_init(void);

/* ------------------------------------------------------------------ */
/* Forward declarations / public prototypes                            */
/* ------------------------------------------------------------------ */

typedef struct {
    ProcessSerialNumber processInfo;
    UInt32 processSignature;
    UInt32 processType;
    UInt32 processMode;
    UInt32 processLocation;
    char processName[32];
} ProcessInfoRec;

typedef struct __AXUIElement *AXUIElementRef;
typedef struct __AXObserver *AXObserverRef;
typedef int AXError;
typedef int AXValueType;
typedef struct __AXValue *AXValueRef;

typedef struct __AXTextMarker *AXTextMarkerRef;
typedef struct __AXTextMarkerRange *AXTextMarkerRangeRef;

typedef struct __HIShape *HIShapeRef;
typedef struct __HIShape *HIMutableShapeRef;
typedef OSStatus (*HIShapeEnumerateProcPtr)(int inMessage, HIShapeRef inShape,
    const CGRect *inRect, void *inRefcon);

typedef struct __PMPrintSession *PMPrintSession;
typedef struct __PMPrintSettings *PMPrintSettings;
typedef struct __PMPageFormat *PMPageFormat;
typedef uint16_t PMDestinationType;

typedef struct __Pasteboard *PasteboardRef;
typedef uint32_t PasteboardSyncFlags;
typedef void *PasteboardItemID;
typedef OptionBits PasteboardFlavorFlags;

OSStatus GetCurrentProcess(ProcessSerialNumber *psn);
OSStatus SameProcess(const ProcessSerialNumber *psn1, const ProcessSerialNumber *psn2, Boolean *result);
OSStatus GetProcessInformation(const ProcessSerialNumber *psn, ProcessInfoRec *info);
OSStatus TransformProcessType(const ProcessSerialNumber *psn, UInt32 transformState);
OSStatus SetFrontProcess(const ProcessSerialNumber *psn);
OSStatus SetFrontProcessWithOptions(const ProcessSerialNumber *psn, OptionBits inOptions);
OSStatus ProcessSerialNumberToProcessID(const ProcessSerialNumber *psn, void *options, pid_t *pid);

Boolean AXIsProcessTrusted(void);
Boolean AXIsProcessTrustedWithOptions(CFDictionaryRef options);
AXUIElementRef AXUIElementCreateApplication(pid_t pid);
AXUIElementRef AXUIElementCreateSystemWide(void);
AXError AXUIElementCopyAttributeValue(AXUIElementRef element, CFStringRef attribute, CFTypeRef *value);
AXError AXUIElementCopyAttributeNames(AXUIElementRef element, CFArrayRef *names);
AXError AXUIElementSetAttributeValue(AXUIElementRef element, CFStringRef attribute, CFTypeRef value);
AXError AXUIElementPerformAction(AXUIElementRef element, CFStringRef action);
AXError AXObserverCreate(pid_t application, void *callback, AXObserverRef *observer);
AXError AXObserverAddNotification(AXObserverRef observer, AXUIElementRef element,
    CFStringRef notification, void *refcon);
CFRunLoopSourceRef AXObserverGetRunLoopSource(AXObserverRef observer);
AXValueRef AXValueCreate(AXValueType theType, const void *valuePtr);
Boolean AXValueGetValue(AXValueRef value, AXValueType theType, void *valuePtr);
Boolean AXAPIEnabled(void);

CFTypeID AXTextMarkerGetTypeID(void);
AXTextMarkerRef AXTextMarkerCreate(CFAllocatorRef allocator, const UInt8 *bytes, CFIndex length);
CFIndex AXTextMarkerGetLength(AXTextMarkerRef marker);
const UInt8 *AXTextMarkerGetBytePtr(AXTextMarkerRef marker);
CFTypeID AXTextMarkerRangeGetTypeID(void);
AXTextMarkerRangeRef AXTextMarkerRangeCreate(CFAllocatorRef allocator,
    AXTextMarkerRef startMarker, AXTextMarkerRef endMarker);
AXTextMarkerRef AXTextMarkerRangeCopyStartMarker(AXTextMarkerRangeRef range);
AXTextMarkerRef AXTextMarkerRangeCopyEndMarker(AXTextMarkerRangeRef range);

CFTypeID HIShapeGetTypeID(void);
HIShapeRef HIShapeCreateEmpty(void);
HIShapeRef HIShapeCreateWithRect(const CGRect *inRect);
HIShapeRef HIShapeCreateCopy(HIShapeRef inShape);
HIMutableShapeRef HIShapeCreateMutable(void);
HIMutableShapeRef HIShapeCreateMutableCopy(HIShapeRef inShape);
HIMutableShapeRef HIShapeCreateMutableWithRect(const CGRect *inRect);
Boolean HIShapeIsEmpty(HIShapeRef inShape);
Boolean HIShapeIsRectangular(HIShapeRef inShape);
Boolean HIShapeContainsPoint(HIShapeRef inShape, const CGPoint *inPoint);
Boolean HIShapeIntersectsRect(HIShapeRef inShape, const CGRect *inRect);
CGRect *HIShapeGetBounds(HIShapeRef inShape, CGRect *outRect);
OSStatus HIShapeSetEmpty(HIMutableShapeRef inShape);
OSStatus HIShapeSetWithShape(HIMutableShapeRef inDestShape, HIShapeRef inSrcShape);
HIShapeRef HIShapeCreateUnion(HIShapeRef inShape1, HIShapeRef inShape2);
OSStatus HIShapeUnion(HIShapeRef inShape1, HIShapeRef inShape2, HIMutableShapeRef outResult);
OSStatus HIShapeUnionWithRect(HIMutableShapeRef inShape, const CGRect *inRect);
HIShapeRef HIShapeCreateIntersection(HIShapeRef inShape1, HIShapeRef inShape2);
OSStatus HIShapeIntersect(HIShapeRef inShape1, HIShapeRef inShape2, HIMutableShapeRef outResult);
HIShapeRef HIShapeCreateDifference(HIShapeRef inShape1, HIShapeRef inShape2);
OSStatus HIShapeDifference(HIShapeRef inShape1, HIShapeRef inShape2, HIMutableShapeRef outResult);
HIShapeRef HIShapeCreateXor(HIShapeRef inShape1, HIShapeRef inShape2);
OSStatus HIShapeXor(HIShapeRef inShape1, HIShapeRef inShape2, HIMutableShapeRef outResult);
OSStatus HIShapeOffset(HIMutableShapeRef inShape, CGFloat inDX, CGFloat inDY);
OSStatus HIShapeInset(HIMutableShapeRef inShape, CGFloat inDX, CGFloat inDY);
OSStatus HIShapeEnumerate(HIShapeRef inShape, OptionBits inOptions,
    HIShapeEnumerateProcPtr inProc, void *inRefcon);
OSStatus HIShapeReplacePathInCGContext(HIShapeRef inShape, CGContextRef inContext);

OSStatus PMCreateSession(PMPrintSession *printSession);
OSStatus PMCreatePageFormat(PMPageFormat *pageFormat);
OSStatus PMCreatePrintSettings(PMPrintSettings *printSettings);
OSStatus PMRetain(void *object);
OSStatus PMRelease(void *object);
OSStatus PMSessionError(void *session);
OSStatus PMSessionSetError(void *session, OSStatus printError);
OSStatus PMSessionDefaultPageFormat(void *session, void *pageFormat);
OSStatus PMSessionDefaultPrintSettings(void *session, void *printSettings);
OSStatus PMSessionValidatePageFormat(void *session, void *pageFormat, Boolean *changed);
OSStatus PMSessionValidatePrintSettings(void *session, void *printSettings, Boolean *changed);
OSStatus PMSessionBeginCGDocumentNoDialog(void *session, void *settings, void *pageFormat);
OSStatus PMSessionEndDocumentNoDialog(void *session);
OSStatus PMSessionBeginPageNoDialog(void *session, void *pageFormat, const void *pageFrame);
OSStatus PMSessionEndPageNoDialog(void *session);
OSStatus PMSessionGetCGGraphicsContext(void *session, CGContextRef *context);
OSStatus PMSessionGetDestinationType(void *session, void *settings, PMDestinationType *destinationType);
OSStatus PMSessionSetDestination(void *session, void *settings, PMDestinationType destType,
    CFStringRef destFormat, CFURLRef destLocation);
OSStatus PMSetFirstPage(void *settings, UInt32 first, Boolean lock);
OSStatus PMGetFirstPage(void *settings, UInt32 *first);
OSStatus PMSetLastPage(void *settings, UInt32 last, Boolean lock);
OSStatus PMGetLastPage(void *settings, UInt32 *last);
OSStatus PMPrintSettingsSetJobName(void *settings, CFStringRef name);
OSStatus PMPrintSettingsGetJobName(void *settings, CFStringRef *name);
OSStatus PMGetAdjustedPaperRect(void *pageFormat, CGRect *paperRect);
OSStatus PMGetAdjustedPageRect(void *pageFormat, CGRect *pageRect);

extern const CFStringRef kPasteboardClipboard;
extern const CFStringRef kPasteboardFind;
extern const CFStringRef kPasteboardUniqueName;

const CFStringRef kPasteboardClipboard = CFSTR("com.apple.pasteboard.clipboard");
const CFStringRef kPasteboardFind = CFSTR("com.apple.pasteboard.find");
const CFStringRef kPasteboardUniqueName = CFSTR("com.apple.pasteboard.unique");

CFTypeID PasteboardGetTypeID(void);
OSStatus PasteboardCreate(CFStringRef name, PasteboardRef *pasteboard);
PasteboardSyncFlags PasteboardSynchronize(PasteboardRef pasteboard);
OSStatus PasteboardClear(PasteboardRef pasteboard);
OSStatus PasteboardGetItemCount(PasteboardRef pasteboard, ItemCount *outItemCount);
OSStatus PasteboardGetItemIdentifier(PasteboardRef pasteboard, CFIndex inIndex, PasteboardItemID *outItem);
OSStatus PasteboardCopyItemFlavors(PasteboardRef pasteboard, PasteboardItemID inItem, CFArrayRef *outFlavorTypes);
OSStatus PasteboardGetItemFlavorFlags(PasteboardRef pasteboard, PasteboardItemID inItem,
    CFStringRef inFlavorType, PasteboardFlavorFlags *outFlags);
OSStatus PasteboardCopyItemFlavorData(PasteboardRef pasteboard, PasteboardItemID inItem,
    CFStringRef inFlavorType, CFDataRef *outData);
OSStatus PasteboardPutItemFlavor(PasteboardRef pasteboard, PasteboardItemID inItem,
    CFStringRef inFlavorType, CFDataRef inData, PasteboardFlavorFlags inFlags);
OSStatus PasteboardCopyPasteLocation(PasteboardRef pasteboard, CFURLRef *location);
OSStatus PasteboardSetPasteLocation(PasteboardRef pasteboard, CFURLRef location);

Boolean UAZoomEnabled(void);

/* ------------------------------------------------------------------ */
/* Carbon process manager (Processes.h)                                */
/* ------------------------------------------------------------------ */

static ProcessSerialNumber g_self_psn = { 0, 1 };

OSStatus GetCurrentProcess(ProcessSerialNumber *psn) {
    if (psn == NULL) return -50;   /* paramErr */
    *psn = g_self_psn;
    return 0;
}

OSStatus SameProcess(const ProcessSerialNumber *psn1, const ProcessSerialNumber *psn2, Boolean *result) {
    if (psn1 == NULL || psn2 == NULL || result == NULL) return -50;
    *result = (memcmp(psn1, psn2, sizeof(ProcessSerialNumber)) == 0) ? true : false;
    return 0;
}

OSStatus GetProcessInformation(const ProcessSerialNumber *psn, ProcessInfoRec *info) {
    if (info == NULL) return -50;
    /* Only this process can be described: there is no process database. */
    if (psn != NULL && memcmp(psn, &g_self_psn, sizeof(ProcessSerialNumber)) != 0) {
        return -600;   /* procNotFound */
    }
    memset(info, 0, sizeof(*info));
    info->processInfo = g_self_psn;
    info->processType = 0x464F5247;   /* 'FORG' */
    info->processSignature = 0;
    const char *name = getprogname();
    if (name) {
        strncpy(info->processName, name, sizeof(info->processName) - 1);
    }
    return 0;
}

enum {
    kProcessTransformToForegroundApplication = 1,
    kProcessTransformToBackgroundApplication = 2,
    kProcessTransformToUIElementApplication = 4,
};

OSStatus TransformProcessType(const ProcessSerialNumber *psn, UInt32 transformState) {
    (void)psn;
    (void)transformState;
    return 0;
}

OSStatus SetFrontProcess(const ProcessSerialNumber *psn) {
    (void)psn;
    return 0;
}

OSStatus SetFrontProcessWithOptions(const ProcessSerialNumber *psn, OptionBits inOptions) {
    (void)psn;
    (void)inOptions;
    return 0;
}

OSStatus ProcessSerialNumberToProcessID(const ProcessSerialNumber *psn, void *options, pid_t *pid) {
    (void)options;
    if (psn == NULL || pid == NULL) return -50;
    *pid = getpid();
    return 0;
}

/* ------------------------------------------------------------------ */
/* Accessibility (trust & UI element checks stay honest)               */
/* ------------------------------------------------------------------ */

enum {
    kAXErrorSuccess = 0,
    kAXErrorFailure = -25200,
    kAXErrorIllegalArgument = -25201,
    kAXErrorInvalidUIElement = -25202,
    kAXErrorInvalidUIElementObserver = -25203,
    kAXErrorCannotComplete = -25204,
    kAXErrorAttributeUnsupported = -25205,
    kAXErrorActionUnsupported = -25206,
    kAXErrorNotificationUnsupported = -25207,
    kAXErrorNotImplemented = -25208,
    kAXErrorAPIDisabled = -25211,
};

Boolean AXIsProcessTrusted(void) {
    /* No accessibility TCC database exists. Reporting "not trusted" is the
     * conservative answer. */
    return false;
}

Boolean AXIsProcessTrustedWithOptions(CFDictionaryRef options) {
    (void)options;
    return false;
}

AXUIElementRef AXUIElementCreateApplication(pid_t pid) {
    (void)pid;
    return NULL;
}

AXUIElementRef AXUIElementCreateSystemWide(void) {
    return NULL;
}

AXError AXUIElementCopyAttributeValue(AXUIElementRef element, CFStringRef attribute, CFTypeRef *value) {
    (void)element;
    (void)attribute;
    if (value) *value = NULL;
    return kAXErrorAPIDisabled;
}

AXError AXUIElementCopyAttributeNames(AXUIElementRef element, CFArrayRef *names) {
    (void)element;
    if (names) *names = NULL;
    return kAXErrorAPIDisabled;
}

AXError AXUIElementSetAttributeValue(AXUIElementRef element, CFStringRef attribute, CFTypeRef value) {
    (void)element;
    (void)attribute;
    (void)value;
    return kAXErrorAPIDisabled;
}

AXError AXUIElementPerformAction(AXUIElementRef element, CFStringRef action) {
    (void)element;
    (void)action;
    return kAXErrorAPIDisabled;
}

AXError AXObserverCreate(pid_t application, void *callback, AXObserverRef *observer) {
    (void)application;
    (void)callback;
    if (observer) *observer = NULL;
    return kAXErrorAPIDisabled;
}

AXError AXObserverAddNotification(AXObserverRef observer, AXUIElementRef element,
                                  CFStringRef notification, void *refcon) {
    (void)observer;
    (void)element;
    (void)notification;
    (void)refcon;
    return kAXErrorAPIDisabled;
}

CFRunLoopSourceRef AXObserverGetRunLoopSource(AXObserverRef observer) {
    (void)observer;
    return NULL;
}

AXValueRef AXValueCreate(AXValueType theType, const void *valuePtr) {
    (void)theType;
    (void)valuePtr;
    return NULL;
}

Boolean AXValueGetValue(AXValueRef value, AXValueType theType, void *valuePtr) {
    (void)value;
    (void)theType;
    (void)valuePtr;
    return false;
}

Boolean AXAPIEnabled(void) {
    return false;
}

/* ------------------------------------------------------------------ */
/* Accessibility text markers (HIServices, CFRuntime-backed)           */
/* ------------------------------------------------------------------ */

struct __AXTextMarker {
    CFRuntimeBase _base;
    CFIndex length;
    UInt8 *bytes;
};

struct __AXTextMarkerRange {
    CFRuntimeBase _base;
    AXTextMarkerRef startMarker;
    AXTextMarkerRef endMarker;
};

static CFTypeID __kAXTextMarkerTypeID = _kCFRuntimeNotATypeID;
static CFTypeID __kAXTextMarkerRangeTypeID = _kCFRuntimeNotATypeID;

static void __AXTextMarkerFinalize(CFTypeRef cf) {
    struct __AXTextMarker *m = (struct __AXTextMarker *)(uintptr_t)cf;
    free(m->bytes);
    m->bytes = NULL;
    m->length = 0;
}

static Boolean __AXTextMarkerEqual(CFTypeRef cf1, CFTypeRef cf2) {
    const struct __AXTextMarker *m1 = (const struct __AXTextMarker *)cf1;
    const struct __AXTextMarker *m2 = (const struct __AXTextMarker *)cf2;
    if (m1->length != m2->length)
        return false;
    if (m1->length == 0)
        return true;
    return memcmp(m1->bytes, m2->bytes, (size_t)m1->length) == 0 ? true : false;
}

static CFHashCode __AXTextMarkerHash(CFTypeRef cf) {
    const struct __AXTextMarker *m = (const struct __AXTextMarker *)cf;
    CFHashCode h = 2166136261u;
    for (CFIndex i = 0; i < m->length; i++) {
        h ^= m->bytes[i];
        h *= 16777619u;
    }
    return h;
}

static const CFRuntimeClass __AXTextMarkerClass = {
    0,
    "AXTextMarker",
    NULL,
    NULL,
    __AXTextMarkerFinalize,
    __AXTextMarkerEqual,
    __AXTextMarkerHash,
    NULL,
    NULL
};

static void __AXTextMarkerRangeFinalize(CFTypeRef cf) {
    struct __AXTextMarkerRange *r = (struct __AXTextMarkerRange *)(uintptr_t)cf;
    if (r->startMarker) CFRelease(r->startMarker);
    if (r->endMarker) CFRelease(r->endMarker);
    r->startMarker = NULL;
    r->endMarker = NULL;
}

static Boolean __AXTextMarkerRangeEqual(CFTypeRef cf1, CFTypeRef cf2) {
    const struct __AXTextMarkerRange *r1 = (const struct __AXTextMarkerRange *)cf1;
    const struct __AXTextMarkerRange *r2 = (const struct __AXTextMarkerRange *)cf2;
    return (CFEqual(r1->startMarker, r2->startMarker) &&
            CFEqual(r1->endMarker, r2->endMarker)) ? true : false;
}

static CFHashCode __AXTextMarkerRangeHash(CFTypeRef cf) {
    const struct __AXTextMarkerRange *r = (const struct __AXTextMarkerRange *)cf;
    return CFHash(r->startMarker) ^ (CFHash(r->endMarker) * 31u);
}

static const CFRuntimeClass __AXTextMarkerRangeClass = {
    0,
    "AXTextMarkerRange",
    NULL,
    NULL,
    __AXTextMarkerRangeFinalize,
    __AXTextMarkerRangeEqual,
    __AXTextMarkerRangeHash,
    NULL,
    NULL
};

CFTypeID AXTextMarkerGetTypeID(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        __kAXTextMarkerTypeID = _CFRuntimeRegisterClass(&__AXTextMarkerClass);
    });
    return __kAXTextMarkerTypeID;
}

AXTextMarkerRef AXTextMarkerCreate(CFAllocatorRef allocator,
    const UInt8 *bytes, CFIndex length) {
    if (length < 0 || (length > 0 && bytes == NULL))
        return NULL;
    CFTypeID tid = AXTextMarkerGetTypeID();
    struct __AXTextMarker *m = (struct __AXTextMarker *)(uintptr_t)_CFRuntimeCreateInstance(
        allocator, tid, sizeof(struct __AXTextMarker) - sizeof(CFRuntimeBase), NULL);
    if (m == NULL)
        return NULL;
    m->length = length;
    m->bytes = NULL;
    if (length > 0) {
        m->bytes = (UInt8 *)malloc((size_t)length);
        if (m->bytes == NULL) {
            m->length = 0;
            CFRelease(m);
            return NULL;
        }
        memcpy(m->bytes, bytes, (size_t)length);
    }
    return m;
}

CFIndex AXTextMarkerGetLength(AXTextMarkerRef marker) {
    if (marker == NULL || CFGetTypeID(marker) != AXTextMarkerGetTypeID())
        return 0;
    return marker->length;
}

const UInt8 *AXTextMarkerGetBytePtr(AXTextMarkerRef marker) {
    if (marker == NULL || CFGetTypeID(marker) != AXTextMarkerGetTypeID())
        return NULL;
    return marker->bytes;
}

CFTypeID AXTextMarkerRangeGetTypeID(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        __kAXTextMarkerRangeTypeID = _CFRuntimeRegisterClass(&__AXTextMarkerRangeClass);
    });
    return __kAXTextMarkerRangeTypeID;
}

AXTextMarkerRangeRef AXTextMarkerRangeCreate(CFAllocatorRef allocator,
    AXTextMarkerRef startMarker, AXTextMarkerRef endMarker) {
    if (startMarker == NULL || endMarker == NULL)
        return NULL;
    CFTypeID mTid = AXTextMarkerGetTypeID();
    if (CFGetTypeID(startMarker) != mTid || CFGetTypeID(endMarker) != mTid)
        return NULL;
    CFTypeID rTid = AXTextMarkerRangeGetTypeID();
    struct __AXTextMarkerRange *r = (struct __AXTextMarkerRange *)(uintptr_t)_CFRuntimeCreateInstance(
        allocator, rTid, sizeof(struct __AXTextMarkerRange) - sizeof(CFRuntimeBase), NULL);
    if (r == NULL)
        return NULL;
    r->startMarker = (AXTextMarkerRef)(uintptr_t)CFRetain(startMarker);
    r->endMarker = (AXTextMarkerRef)(uintptr_t)CFRetain(endMarker);
    return r;
}

AXTextMarkerRef AXTextMarkerRangeCopyStartMarker(AXTextMarkerRangeRef range) {
    if (range == NULL || CFGetTypeID(range) != AXTextMarkerRangeGetTypeID())
        return NULL;
    return range->startMarker ? (AXTextMarkerRef)(uintptr_t)CFRetain(range->startMarker) : NULL;
}

AXTextMarkerRef AXTextMarkerRangeCopyEndMarker(AXTextMarkerRangeRef range) {
    if (range == NULL || CFGetTypeID(range) != AXTextMarkerRangeGetTypeID())
        return NULL;
    return range->endMarker ? (AXTextMarkerRef)(uintptr_t)CFRetain(range->endMarker) : NULL;
}

/* ------------------------------------------------------------------ */
/* HIShape (CFRuntime-backed non-overlapping Y-X banded CGRects)       */
/* ------------------------------------------------------------------ */

enum {
    kHIShapeEnumerateInit = 1,
    kHIShapeEnumerateRect = 2,
    kHIShapeEnumerateTerminate = 3
};

enum {
    kHIShapeParseFromTop = 0,
    kHIShapeParseFromBottom = 1 << 0,
    kHIShapeParseFromLeft = 0,
    kHIShapeParseFromRight = 1 << 1
};

struct __HIShape {
    CFRuntimeBase _base;
    size_t count;
    size_t capacity;
    CGRect *rects;
    CGRect bounds;
    Boolean isMutable;
};

static CFTypeID __kHIShapeTypeID = _kCFRuntimeNotATypeID;

static void __HIShapeFinalize(CFTypeRef cf) {
    struct __HIShape *s = (struct __HIShape *)(uintptr_t)cf;
    free(s->rects);
    s->rects = NULL;
    s->count = 0;
    s->capacity = 0;
}

static Boolean __HIShapeEqual(CFTypeRef cf1, CFTypeRef cf2) {
    const struct __HIShape *s1 = (const struct __HIShape *)cf1;
    const struct __HIShape *s2 = (const struct __HIShape *)cf2;
    if (s1->count != s2->count)
        return false;
    for (size_t i = 0; i < s1->count; i++) {
        if (!CGRectEqualToRect(s1->rects[i], s2->rects[i]))
            return false;
    }
    return true;
}

static CFHashCode __HIShapeHash(CFTypeRef cf) {
    const struct __HIShape *s = (const struct __HIShape *)cf;
    CFHashCode h = (CFHashCode)s->count * 2654435761u;
    if (s->count > 0) {
        h ^= (CFHashCode)llround(s->bounds.origin.x * 16.0);
        h ^= ((CFHashCode)llround(s->bounds.origin.y * 16.0) << 8);
        h ^= ((CFHashCode)llround(s->bounds.size.width * 16.0) << 16);
        h ^= ((CFHashCode)llround(s->bounds.size.height * 16.0) << 24);
    }
    return h;
}

static const CFRuntimeClass __HIShapeClass = {
    0,
    "HIShape",
    NULL,
    NULL,
    __HIShapeFinalize,
    __HIShapeEqual,
    __HIShapeHash,
    NULL,
    NULL
};

CFTypeID HIShapeGetTypeID(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        __kHIShapeTypeID = _CFRuntimeRegisterClass(&__HIShapeClass);
    });
    return __kHIShapeTypeID;
}

static void hi_shape_recompute_bounds(struct __HIShape *s) {
    if (s->count == 0) {
        s->bounds = CGRectZero;
        return;
    }
    CGRect b = s->rects[0];
    for (size_t i = 1; i < s->count; i++)
        b = CGRectUnion(b, s->rects[i]);
    s->bounds = b;
}

static Boolean hi_shape_set_rects(struct __HIShape *s, CGRect *rects, size_t count) {
    free(s->rects);
    s->rects = rects;
    s->count = count;
    s->capacity = count;
    hi_shape_recompute_bounds(s);
    return true;
}

static struct __HIShape *hi_shape_alloc(Boolean isMutable) {
    CFTypeID tid = HIShapeGetTypeID();
    struct __HIShape *s = (struct __HIShape *)(uintptr_t)_CFRuntimeCreateInstance(
        kCFAllocatorDefault, tid, sizeof(struct __HIShape) - sizeof(CFRuntimeBase), NULL);
    if (s == NULL)
        return NULL;
    s->count = 0;
    s->capacity = 0;
    s->rects = NULL;
    s->bounds = CGRectZero;
    s->isMutable = isMutable;
    return s;
}

typedef struct {
    CGFloat x0;
    CGFloat x1;
} HIXSpan;

typedef enum {
    HI_OP_UNION = 0,
    HI_OP_INTERSECT = 1,
    HI_OP_DIFF = 2,
    HI_OP_XOR = 3
} HICombineOp;

static int cmp_cgfloat(const void *a, const void *b) {
    CGFloat da = *(const CGFloat *)a;
    CGFloat db = *(const CGFloat *)b;
    if (da < db) return -1;
    if (da > db) return 1;
    return 0;
}

static int cmp_xspan(const void *a, const void *b) {
    const HIXSpan *sa = (const HIXSpan *)a;
    const HIXSpan *sb = (const HIXSpan *)b;
    if (sa->x0 < sb->x0) return -1;
    if (sa->x0 > sb->x0) return 1;
    if (sa->x1 < sb->x1) return -1;
    if (sa->x1 > sb->x1) return 1;
    return 0;
}

static size_t normalize_spans(HIXSpan *spans, size_t n) {
    if (n == 0)
        return 0;
    qsort(spans, n, sizeof(HIXSpan), cmp_xspan);
    size_t out = 0;
    for (size_t i = 0; i < n; i++) {
        if (spans[i].x1 <= spans[i].x0)
            continue;
        if (out == 0 || spans[i].x0 > spans[out - 1].x1 + 1e-12) {
            spans[out++] = spans[i];
        } else if (spans[i].x1 > spans[out - 1].x1) {
            spans[out - 1].x1 = spans[i].x1;
        }
    }
    return out;
}

static size_t collect_band_spans(const struct __HIShape *s, CGFloat y0, CGFloat y1, HIXSpan *out) {
    size_t n = 0;
    if (s == NULL)
        return 0;
    for (size_t i = 0; i < s->count; i++) {
        const CGRect *r = &s->rects[i];
        CGFloat ry0 = r->origin.y;
        CGFloat ry1 = ry0 + r->size.height;
        if (ry0 <= y0 + 1e-12 && ry1 >= y1 - 1e-12) {
            out[n].x0 = r->origin.x;
            out[n].x1 = r->origin.x + r->size.width;
            n++;
        }
    }
    return normalize_spans(out, n);
}

static size_t subtract_spans(const HIXSpan *a, size_t na, const HIXSpan *b, size_t nb, HIXSpan *out) {
    size_t k = 0;
    for (size_t i = 0; i < na; i++) {
        CGFloat cur = a[i].x0;
        CGFloat end = a[i].x1;
        for (size_t j = 0; j < nb; j++) {
            if (b[j].x1 <= cur)
                continue;
            if (b[j].x0 >= end)
                break;
            if (b[j].x0 > cur) {
                out[k].x0 = cur;
                out[k].x1 = b[j].x0;
                k++;
            }
            if (b[j].x1 > cur)
                cur = b[j].x1;
            if (cur >= end)
                break;
        }
        if (cur < end) {
            out[k].x0 = cur;
            out[k].x1 = end;
            k++;
        }
    }
    return k;
}

/* Core Y-X banded region combiner: produces strictly non-overlapping,
 * canonically coalesced CGRects for union, intersection, difference, and xor. */
static Boolean hi_shape_combine(const struct __HIShape *a, const struct __HIShape *b,
    HICombineOp op, CGRect **outRects, size_t *outCount) {
    *outRects = NULL;
    *outCount = 0;

    size_t na = a ? a->count : 0;
    size_t nb = b ? b->count : 0;
    if (na == 0 && nb == 0)
        return true;
    if (op == HI_OP_INTERSECT && (na == 0 || nb == 0))
        return true;
    if (op == HI_OP_DIFF && na == 0)
        return true;

    size_t maxY = (na + nb) * 2;
    CGFloat *ys = (CGFloat *)malloc(maxY * sizeof(CGFloat));
    HIXSpan *spansA = (HIXSpan *)malloc((na ? na : 1) * sizeof(HIXSpan));
    HIXSpan *spansB = (HIXSpan *)malloc((nb ? nb : 1) * sizeof(HIXSpan));
    size_t maxBandSpans = na + nb + 2;
    HIXSpan *bandOut = (HIXSpan *)malloc(maxBandSpans * 2 * sizeof(HIXSpan));
    if (!ys || !spansA || !spansB || !bandOut) {
        free(ys); free(spansA); free(spansB); free(bandOut);
        return false;
    }

    size_t ny = 0;
    for (size_t i = 0; i < na; i++) {
        ys[ny++] = a->rects[i].origin.y;
        ys[ny++] = a->rects[i].origin.y + a->rects[i].size.height;
    }
    for (size_t i = 0; i < nb; i++) {
        ys[ny++] = b->rects[i].origin.y;
        ys[ny++] = b->rects[i].origin.y + b->rects[i].size.height;
    }
    qsort(ys, ny, sizeof(CGFloat), cmp_cgfloat);
    size_t uniqY = 0;
    for (size_t i = 0; i < ny; i++) {
        if (uniqY == 0 || ys[i] > ys[uniqY - 1] + 1e-12)
            ys[uniqY++] = ys[i];
    }

    size_t cap = (na + nb) * 2 + 8;
    CGRect *res = (CGRect *)malloc(cap * sizeof(CGRect));
    if (!res) {
        free(ys); free(spansA); free(spansB); free(bandOut);
        return false;
    }
    size_t count = 0;
    size_t prevBandStart = 0;
    size_t prevBandCount = 0;

    for (size_t yi = 0; yi + 1 < uniqY; yi++) {
        CGFloat y0 = ys[yi];
        CGFloat y1 = ys[yi + 1];
        if (y1 <= y0 + 1e-12)
            continue;

        size_t cntA = collect_band_spans(a, y0, y1, spansA);
        size_t cntB = collect_band_spans(b, y0, y1, spansB);
        size_t cntOut = 0;

        switch (op) {
            case HI_OP_UNION:
                for (size_t i = 0; i < cntA; i++) bandOut[cntOut++] = spansA[i];
                for (size_t i = 0; i < cntB; i++) bandOut[cntOut++] = spansB[i];
                cntOut = normalize_spans(bandOut, cntOut);
                break;
            case HI_OP_INTERSECT: {
                size_t ia = 0, ib = 0;
                while (ia < cntA && ib < cntB) {
                    CGFloat lo = spansA[ia].x0 > spansB[ib].x0 ? spansA[ia].x0 : spansB[ib].x0;
                    CGFloat hi = spansA[ia].x1 < spansB[ib].x1 ? spansA[ia].x1 : spansB[ib].x1;
                    if (hi > lo + 1e-12) {
                        bandOut[cntOut].x0 = lo;
                        bandOut[cntOut].x1 = hi;
                        cntOut++;
                    }
                    if (spansA[ia].x1 < spansB[ib].x1) ia++;
                    else ib++;
                }
                break;
            }
            case HI_OP_DIFF:
                cntOut = subtract_spans(spansA, cntA, spansB, cntB, bandOut);
                break;
            case HI_OP_XOR: {
                size_t k1 = subtract_spans(spansA, cntA, spansB, cntB, bandOut);
                size_t k2 = subtract_spans(spansB, cntB, spansA, cntA, bandOut + k1);
                cntOut = normalize_spans(bandOut, k1 + k2);
                break;
            }
        }

        if (cntOut == 0) {
            prevBandCount = 0;
            continue;
        }

        /* Coalesce vertically if this strip matches the preceding adjacent strip. */
        if (prevBandCount == cntOut &&
            fabs((res[prevBandStart].origin.y + res[prevBandStart].size.height) - y0) <= 1e-12) {
            Boolean same = true;
            for (size_t i = 0; i < cntOut; i++) {
                const CGRect *pr = &res[prevBandStart + i];
                if (fabs(pr->origin.x - bandOut[i].x0) > 1e-12 ||
                    fabs(pr->size.width - (bandOut[i].x1 - bandOut[i].x0)) > 1e-12) {
                    same = false;
                    break;
                }
            }
            if (same) {
                for (size_t i = 0; i < cntOut; i++)
                    res[prevBandStart + i].size.height = y1 - res[prevBandStart + i].origin.y;
                continue;
            }
        }

        if (count + cntOut > cap) {
            size_t newCap = (cap * 2) + cntOut;
            CGRect *grown = (CGRect *)realloc(res, newCap * sizeof(CGRect));
            if (!grown) {
                free(res); free(ys); free(spansA); free(spansB); free(bandOut);
                return false;
            }
            res = grown;
            cap = newCap;
        }

        prevBandStart = count;
        prevBandCount = cntOut;
        for (size_t i = 0; i < cntOut; i++) {
            res[count++] = CGRectMake(bandOut[i].x0, y0, bandOut[i].x1 - bandOut[i].x0, y1 - y0);
        }
    }

    free(ys); free(spansA); free(spansB); free(bandOut);
    if (count == 0) {
        free(res);
        res = NULL;
    }
    *outRects = res;
    *outCount = count;
    return true;
}

HIShapeRef HIShapeCreateEmpty(void) {
    return hi_shape_alloc(false);
}

HIShapeRef HIShapeCreateWithRect(const CGRect *inRect) {
    struct __HIShape *s = hi_shape_alloc(false);
    if (s == NULL || inRect == NULL)
        return s;
    CGRect r = CGRectStandardize(*inRect);
    if (!CGRectIsEmpty(r) && !CGRectIsNull(r)) {
        CGRect *arr = (CGRect *)malloc(sizeof(CGRect));
        if (arr == NULL) {
            CFRelease(s);
            return NULL;
        }
        arr[0] = r;
        hi_shape_set_rects(s, arr, 1);
    }
    return s;
}

HIShapeRef HIShapeCreateCopy(HIShapeRef inShape) {
    if (inShape == NULL)
        return NULL;
    struct __HIShape *copy = hi_shape_alloc(false);
    if (copy == NULL)
        return NULL;
    if (inShape->count > 0) {
        CGRect *arr = (CGRect *)malloc(inShape->count * sizeof(CGRect));
        if (arr == NULL) {
            CFRelease(copy);
            return NULL;
        }
        memcpy(arr, inShape->rects, inShape->count * sizeof(CGRect));
        hi_shape_set_rects(copy, arr, inShape->count);
    }
    return copy;
}

HIMutableShapeRef HIShapeCreateMutable(void) {
    return hi_shape_alloc(true);
}

HIMutableShapeRef HIShapeCreateMutableCopy(HIShapeRef inShape) {
    if (inShape == NULL)
        return NULL;
    struct __HIShape *copy = hi_shape_alloc(true);
    if (copy == NULL)
        return NULL;
    if (inShape->count > 0) {
        CGRect *arr = (CGRect *)malloc(inShape->count * sizeof(CGRect));
        if (arr == NULL) {
            CFRelease(copy);
            return NULL;
        }
        memcpy(arr, inShape->rects, inShape->count * sizeof(CGRect));
        hi_shape_set_rects(copy, arr, inShape->count);
    }
    return copy;
}

HIMutableShapeRef HIShapeCreateMutableWithRect(const CGRect *inRect) {
    struct __HIShape *s = hi_shape_alloc(true);
    if (s == NULL || inRect == NULL)
        return s;
    CGRect r = CGRectStandardize(*inRect);
    if (!CGRectIsEmpty(r) && !CGRectIsNull(r)) {
        CGRect *arr = (CGRect *)malloc(sizeof(CGRect));
        if (arr == NULL) {
            CFRelease(s);
            return NULL;
        }
        arr[0] = r;
        hi_shape_set_rects(s, arr, 1);
    }
    return s;
}

Boolean HIShapeIsEmpty(HIShapeRef inShape) {
    if (inShape == NULL)
        return true;
    return (inShape->count == 0) ? true : false;
}

Boolean HIShapeIsRectangular(HIShapeRef inShape) {
    if (inShape == NULL)
        return true;
    return (inShape->count <= 1) ? true : false;
}

Boolean HIShapeContainsPoint(HIShapeRef inShape, const CGPoint *inPoint) {
    if (inShape == NULL || inPoint == NULL)
        return false;
    for (size_t i = 0; i < inShape->count; i++) {
        if (CGRectContainsPoint(inShape->rects[i], *inPoint))
            return true;
    }
    return false;
}

Boolean HIShapeIntersectsRect(HIShapeRef inShape, const CGRect *inRect) {
    if (inShape == NULL || inRect == NULL || inShape->count == 0)
        return false;
    CGRect r = CGRectStandardize(*inRect);
    if (CGRectIsEmpty(r) || CGRectIsNull(r))
        return false;
    if (!CGRectIntersectsRect(inShape->bounds, r))
        return false;
    for (size_t i = 0; i < inShape->count; i++) {
        if (CGRectIntersectsRect(inShape->rects[i], r))
            return true;
    }
    return false;
}

CGRect *HIShapeGetBounds(HIShapeRef inShape, CGRect *outRect) {
    if (outRect == NULL)
        return NULL;
    if (inShape == NULL || inShape->count == 0)
        *outRect = CGRectZero;
    else
        *outRect = inShape->bounds;
    return outRect;
}

OSStatus HIShapeSetEmpty(HIMutableShapeRef inShape) {
    if (inShape == NULL || !inShape->isMutable)
        return -50;
    hi_shape_set_rects(inShape, NULL, 0);
    return 0;
}

OSStatus HIShapeSetWithShape(HIMutableShapeRef inDestShape, HIShapeRef inSrcShape) {
    if (inDestShape == NULL || inSrcShape == NULL || !inDestShape->isMutable)
        return -50;
    if (inDestShape == inSrcShape)
        return 0;
    CGRect *arr = NULL;
    if (inSrcShape->count > 0) {
        arr = (CGRect *)malloc(inSrcShape->count * sizeof(CGRect));
        if (arr == NULL)
            return -108;
        memcpy(arr, inSrcShape->rects, inSrcShape->count * sizeof(CGRect));
    }
    hi_shape_set_rects(inDestShape, arr, inSrcShape->count);
    return 0;
}

static HIShapeRef hi_shape_create_combined(HIShapeRef inShape1, HIShapeRef inShape2, HICombineOp op) {
    if (inShape1 == NULL || inShape2 == NULL)
        return NULL;
    CGRect *rects = NULL;
    size_t count = 0;
    if (!hi_shape_combine(inShape1, inShape2, op, &rects, &count))
        return NULL;
    struct __HIShape *out = hi_shape_alloc(false);
    if (out == NULL) {
        free(rects);
        return NULL;
    }
    hi_shape_set_rects(out, rects, count);
    return out;
}

static OSStatus hi_shape_mutate_combined(HIShapeRef inShape1, HIShapeRef inShape2,
    HIMutableShapeRef outResult, HICombineOp op) {
    if (inShape1 == NULL || inShape2 == NULL || outResult == NULL || !outResult->isMutable)
        return -50;
    CGRect *rects = NULL;
    size_t count = 0;
    if (!hi_shape_combine(inShape1, inShape2, op, &rects, &count))
        return -108;
    hi_shape_set_rects(outResult, rects, count);
    return 0;
}

HIShapeRef HIShapeCreateUnion(HIShapeRef inShape1, HIShapeRef inShape2) {
    return hi_shape_create_combined(inShape1, inShape2, HI_OP_UNION);
}

OSStatus HIShapeUnion(HIShapeRef inShape1, HIShapeRef inShape2, HIMutableShapeRef outResult) {
    return hi_shape_mutate_combined(inShape1, inShape2, outResult, HI_OP_UNION);
}

OSStatus HIShapeUnionWithRect(HIMutableShapeRef inShape, const CGRect *inRect) {
    if (inShape == NULL || inRect == NULL || !inShape->isMutable)
        return -50;
    HIShapeRef rShape = HIShapeCreateWithRect(inRect);
    if (rShape == NULL)
        return -108;
    OSStatus err = HIShapeUnion(inShape, rShape, inShape);
    CFRelease(rShape);
    return err;
}

HIShapeRef HIShapeCreateIntersection(HIShapeRef inShape1, HIShapeRef inShape2) {
    return hi_shape_create_combined(inShape1, inShape2, HI_OP_INTERSECT);
}

OSStatus HIShapeIntersect(HIShapeRef inShape1, HIShapeRef inShape2, HIMutableShapeRef outResult) {
    return hi_shape_mutate_combined(inShape1, inShape2, outResult, HI_OP_INTERSECT);
}

HIShapeRef HIShapeCreateDifference(HIShapeRef inShape1, HIShapeRef inShape2) {
    return hi_shape_create_combined(inShape1, inShape2, HI_OP_DIFF);
}

OSStatus HIShapeDifference(HIShapeRef inShape1, HIShapeRef inShape2, HIMutableShapeRef outResult) {
    return hi_shape_mutate_combined(inShape1, inShape2, outResult, HI_OP_DIFF);
}

HIShapeRef HIShapeCreateXor(HIShapeRef inShape1, HIShapeRef inShape2) {
    return hi_shape_create_combined(inShape1, inShape2, HI_OP_XOR);
}

OSStatus HIShapeXor(HIShapeRef inShape1, HIShapeRef inShape2, HIMutableShapeRef outResult) {
    return hi_shape_mutate_combined(inShape1, inShape2, outResult, HI_OP_XOR);
}

OSStatus HIShapeOffset(HIMutableShapeRef inShape, CGFloat inDX, CGFloat inDY) {
    if (inShape == NULL || !inShape->isMutable)
        return -50;
    for (size_t i = 0; i < inShape->count; i++) {
        inShape->rects[i].origin.x += inDX;
        inShape->rects[i].origin.y += inDY;
    }
    hi_shape_recompute_bounds(inShape);
    return 0;
}

OSStatus HIShapeInset(HIMutableShapeRef inShape, CGFloat inDX, CGFloat inDY) {
    if (inShape == NULL || !inShape->isMutable)
        return -50;
    if (inShape->count == 0 || (inDX == 0 && inDY == 0))
        return 0;
    if (inShape->count == 1) {
        CGRect r = CGRectInset(inShape->rects[0], inDX, inDY);
        if (CGRectIsEmpty(r) || CGRectIsNull(r))
            return HIShapeSetEmpty(inShape);
        inShape->rects[0] = r;
        hi_shape_recompute_bounds(inShape);
        return 0;
    }

    if (inDX <= 0 && inDY <= 0) {
        HIMutableShapeRef acc = HIShapeCreateMutable();
        if (acc == NULL)
            return -108;
        for (size_t i = 0; i < inShape->count; i++) {
            CGRect expanded = CGRectInset(inShape->rects[i], inDX, inDY);
            HIShapeUnionWithRect(acc, &expanded);
        }
        OSStatus err = HIShapeSetWithShape(inShape, acc);
        CFRelease(acc);
        return err;
    }

    /* Shrink by intersecting shifted copies along +/-dx and +/-dy. */
    HIMutableShapeRef eroded = HIShapeCreateMutableCopy(inShape);
    HIMutableShapeRef shifted = HIShapeCreateMutableCopy(inShape);
    if (eroded == NULL || shifted == NULL) {
        if (eroded) CFRelease(eroded);
        if (shifted) CFRelease(shifted);
        return -108;
    }
    const CGFloat dxShifts[2] = { -inDX, inDX };
    for (int i = 0; i < 2 && inDX != 0; i++) {
        HIShapeSetWithShape(shifted, inShape);
        HIShapeOffset(shifted, dxShifts[i], 0);
        HIShapeIntersect(eroded, shifted, eroded);
    }
    const CGFloat dyShifts[2] = { -inDY, inDY };
    for (int i = 0; i < 2 && inDY != 0; i++) {
        HIShapeSetWithShape(shifted, inShape);
        HIShapeOffset(shifted, 0, dyShifts[i]);
        HIShapeIntersect(eroded, shifted, eroded);
    }
    OSStatus err = HIShapeSetWithShape(inShape, eroded);
    CFRelease(shifted);
    CFRelease(eroded);
    return err;
}

OSStatus HIShapeEnumerate(HIShapeRef inShape, OptionBits inOptions,
    HIShapeEnumerateProcPtr inProc, void *inRefcon) {
    if (inShape == NULL || inProc == NULL)
        return -50;
    OSStatus err = inProc(kHIShapeEnumerateInit, inShape, NULL, inRefcon);
    if (err != 0)
        return err;
    Boolean fromBottom = (inOptions & kHIShapeParseFromBottom) != 0;
    for (size_t i = 0; i < inShape->count; i++) {
        size_t idx = fromBottom ? (inShape->count - 1 - i) : i;
        err = inProc(kHIShapeEnumerateRect, inShape, &inShape->rects[idx], inRefcon);
        if (err != 0)
            return err;
    }
    return inProc(kHIShapeEnumerateTerminate, inShape, NULL, inRefcon);
}

OSStatus HIShapeReplacePathInCGContext(HIShapeRef inShape, CGContextRef inContext) {
    if (inShape == NULL || inContext == NULL)
        return -50;
    CGContextBeginPath(inContext);
    if (inShape->count > 0)
        CGContextAddRects(inContext, inShape->rects, inShape->count);
    return 0;
}

/* ------------------------------------------------------------------ */
/* PrintCore (CFRuntime-backed sessions backed by CGPDFContext)        */
/* ------------------------------------------------------------------ */

enum {
    kPMDestinationInvalid = 0,
    kPMDestinationPrinter = 1,
    kPMDestinationFile = 2,
    kPMDestinationFax = 3,
    kPMDestinationPreview = 4
};

struct __PMPageFormat {
    CFRuntimeBase _base;
    CGRect paperRect;
    CGRect pageRect;
    uint16_t orientation;
    double scale;
};

struct __PMPrintSettings {
    CFRuntimeBase _base;
    UInt32 firstPage;
    UInt32 lastPage;
    UInt32 copies;
    CFStringRef jobName;
    PMDestinationType destinationType;
    CFURLRef destinationLocation;
};

struct __PMPrintSession {
    CFRuntimeBase _base;
    OSStatus lastError;
    Boolean inDocument;
    Boolean inPage;
    PMPrintSettings settings;
    PMPageFormat pageFormat;
    CFMutableDataRef pdfData;
    CGDataConsumerRef consumer;
    CGContextRef pdfContext;
    CGRect currentMediaBox;
};

static CFTypeID __kPMPrintSessionTypeID = _kCFRuntimeNotATypeID;
static CFTypeID __kPMPrintSettingsTypeID = _kCFRuntimeNotATypeID;
static CFTypeID __kPMPageFormatTypeID = _kCFRuntimeNotATypeID;

static void __PMPageFormatFinalize(CFTypeRef cf) {
    (void)cf;
}

static const CFRuntimeClass __PMPageFormatClass = {
    0, "PMPageFormat", NULL, NULL, __PMPageFormatFinalize, NULL, NULL, NULL, NULL
};

static void __PMPrintSettingsFinalize(CFTypeRef cf) {
    struct __PMPrintSettings *ps = (struct __PMPrintSettings *)(uintptr_t)cf;
    if (ps->jobName) CFRelease(ps->jobName);
    if (ps->destinationLocation) CFRelease(ps->destinationLocation);
    ps->jobName = NULL;
    ps->destinationLocation = NULL;
}

static const CFRuntimeClass __PMPrintSettingsClass = {
    0, "PMPrintSettings", NULL, NULL, __PMPrintSettingsFinalize, NULL, NULL, NULL, NULL
};

static void pm_session_close_pdf(struct __PMPrintSession *s) {
    if (s->pdfContext != NULL) {
        if (s->inPage) {
            CGContextEndPage(s->pdfContext);
            s->inPage = false;
        }
        if (s->inDocument) {
            CGPDFContextClose(s->pdfContext);
            s->inDocument = false;
        }
        CGContextRelease(s->pdfContext);
        s->pdfContext = NULL;
    }
    if (s->consumer != NULL) {
        CGDataConsumerRelease(s->consumer);
        s->consumer = NULL;
    }
    if (s->pdfData != NULL) {
        CFRelease(s->pdfData);
        s->pdfData = NULL;
    }
}

static void __PMPrintSessionFinalize(CFTypeRef cf) {
    struct __PMPrintSession *s = (struct __PMPrintSession *)(uintptr_t)cf;
    pm_session_close_pdf(s);
    if (s->settings) CFRelease(s->settings);
    if (s->pageFormat) CFRelease(s->pageFormat);
    s->settings = NULL;
    s->pageFormat = NULL;
}

static const CFRuntimeClass __PMPrintSessionClass = {
    0, "PMPrintSession", NULL, NULL, __PMPrintSessionFinalize, NULL, NULL, NULL, NULL
};

static CFTypeID pm_session_type_id(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        __kPMPrintSessionTypeID = _CFRuntimeRegisterClass(&__PMPrintSessionClass);
    });
    return __kPMPrintSessionTypeID;
}

static CFTypeID pm_settings_type_id(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        __kPMPrintSettingsTypeID = _CFRuntimeRegisterClass(&__PMPrintSettingsClass);
    });
    return __kPMPrintSettingsTypeID;
}

static CFTypeID pm_pageformat_type_id(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        __kPMPageFormatTypeID = _CFRuntimeRegisterClass(&__PMPageFormatClass);
    });
    return __kPMPageFormatTypeID;
}

static Boolean pm_is_valid_object(const void *object) {
    if (object == NULL)
        return false;
    CFTypeID tid = CFGetTypeID(object);
    return (tid == pm_session_type_id() ||
            tid == pm_settings_type_id() ||
            tid == pm_pageformat_type_id()) ? true : false;
}

OSStatus PMCreateSession(PMPrintSession *printSession) {
    if (printSession == NULL)
        return -50;
    struct __PMPrintSession *s = (struct __PMPrintSession *)(uintptr_t)_CFRuntimeCreateInstance(
        kCFAllocatorDefault, pm_session_type_id(),
        sizeof(struct __PMPrintSession) - sizeof(CFRuntimeBase), NULL);
    if (s == NULL) {
        *printSession = NULL;
        return -108;
    }
    memset((uint8_t *)s + sizeof(CFRuntimeBase), 0,
           sizeof(struct __PMPrintSession) - sizeof(CFRuntimeBase));
    *printSession = s;
    return 0;
}

OSStatus PMCreatePageFormat(PMPageFormat *pageFormat) {
    if (pageFormat == NULL)
        return -50;
    struct __PMPageFormat *pf = (struct __PMPageFormat *)(uintptr_t)_CFRuntimeCreateInstance(
        kCFAllocatorDefault, pm_pageformat_type_id(),
        sizeof(struct __PMPageFormat) - sizeof(CFRuntimeBase), NULL);
    if (pf == NULL) {
        *pageFormat = NULL;
        return -108;
    }
    pf->paperRect = CGRectMake(0.0, 0.0, 612.0, 792.0);
    pf->pageRect = CGRectMake(0.0, 0.0, 612.0, 792.0);
    pf->orientation = 1; /* kPMPortrait */
    pf->scale = 100.0;
    *pageFormat = pf;
    return 0;
}

OSStatus PMCreatePrintSettings(PMPrintSettings *printSettings) {
    if (printSettings == NULL)
        return -50;
    struct __PMPrintSettings *ps = (struct __PMPrintSettings *)(uintptr_t)_CFRuntimeCreateInstance(
        kCFAllocatorDefault, pm_settings_type_id(),
        sizeof(struct __PMPrintSettings) - sizeof(CFRuntimeBase), NULL);
    if (ps == NULL) {
        *printSettings = NULL;
        return -108;
    }
    ps->firstPage = 1;
    ps->lastPage = 0xFFFFFFFFu;
    ps->copies = 1;
    ps->jobName = NULL;
    ps->destinationType = kPMDestinationPrinter;
    ps->destinationLocation = NULL;
    *printSettings = ps;
    return 0;
}

OSStatus PMRetain(void *object) {
    if (!pm_is_valid_object(object))
        return -50;
    CFRetain(object);
    return 0;
}

OSStatus PMRelease(void *object) {
    if (object == NULL)
        return 0;
    if (!pm_is_valid_object(object))
        return -50;
    CFRelease(object);
    return 0;
}

OSStatus PMSessionError(void *session) {
    if (session == NULL || CFGetTypeID(session) != pm_session_type_id())
        return -50;
    return ((const struct __PMPrintSession *)session)->lastError;
}

OSStatus PMSessionSetError(void *session, OSStatus printError) {
    if (session == NULL || CFGetTypeID(session) != pm_session_type_id())
        return -50;
    ((struct __PMPrintSession *)session)->lastError = printError;
    return 0;
}

OSStatus PMSessionDefaultPageFormat(void *session, void *pageFormat) {
    if (session == NULL || CFGetTypeID(session) != pm_session_type_id() ||
        pageFormat == NULL || CFGetTypeID(pageFormat) != pm_pageformat_type_id())
        return -50;
    struct __PMPageFormat *pf = (struct __PMPageFormat *)pageFormat;
    pf->paperRect = CGRectMake(0.0, 0.0, 612.0, 792.0);
    pf->pageRect = CGRectMake(0.0, 0.0, 612.0, 792.0);
    pf->orientation = 1;
    pf->scale = 100.0;
    return 0;
}

OSStatus PMSessionDefaultPrintSettings(void *session, void *printSettings) {
    if (session == NULL || CFGetTypeID(session) != pm_session_type_id() ||
        printSettings == NULL || CFGetTypeID(printSettings) != pm_settings_type_id())
        return -50;
    struct __PMPrintSettings *ps = (struct __PMPrintSettings *)printSettings;
    ps->firstPage = 1;
    ps->lastPage = 0xFFFFFFFFu;
    ps->copies = 1;
    if (ps->jobName) {
        CFRelease(ps->jobName);
        ps->jobName = NULL;
    }
    ps->destinationType = kPMDestinationPrinter;
    if (ps->destinationLocation) {
        CFRelease(ps->destinationLocation);
        ps->destinationLocation = NULL;
    }
    return 0;
}

OSStatus PMSessionValidatePageFormat(void *session, void *pageFormat, Boolean *changed) {
    if (session == NULL || CFGetTypeID(session) != pm_session_type_id() ||
        pageFormat == NULL || CFGetTypeID(pageFormat) != pm_pageformat_type_id())
        return -50;
    if (changed != NULL)
        *changed = false;
    return 0;
}

OSStatus PMSessionValidatePrintSettings(void *session, void *printSettings, Boolean *changed) {
    if (session == NULL || CFGetTypeID(session) != pm_session_type_id() ||
        printSettings == NULL || CFGetTypeID(printSettings) != pm_settings_type_id())
        return -50;
    if (changed != NULL)
        *changed = false;
    return 0;
}

OSStatus PMSessionBeginCGDocumentNoDialog(void *session, void *settings, void *pageFormat) {
    if (session == NULL || CFGetTypeID(session) != pm_session_type_id())
        return -50;
    if (settings != NULL && CFGetTypeID(settings) != pm_settings_type_id())
        return -50;
    if (pageFormat != NULL && CFGetTypeID(pageFormat) != pm_pageformat_type_id())
        return -50;

    struct __PMPrintSession *s = (struct __PMPrintSession *)session;
    if (s->inDocument) {
        s->lastError = -50;
        return -50;
    }

    pm_session_close_pdf(s);

    if (s->settings != NULL) CFRelease(s->settings);
    s->settings = settings ? (PMPrintSettings)(uintptr_t)CFRetain(settings) : NULL;
    if (s->pageFormat != NULL) CFRelease(s->pageFormat);
    s->pageFormat = pageFormat ? (PMPageFormat)(uintptr_t)CFRetain(pageFormat) : NULL;

    CGRect mediaBox = CGRectMake(0.0, 0.0, 612.0, 792.0);
    if (s->pageFormat != NULL)
        mediaBox = s->pageFormat->paperRect;
    s->currentMediaBox = mediaBox;

    CGDataConsumerRef consumer = NULL;
    CFMutableDataRef pdfData = NULL;
    if (s->settings != NULL && s->settings->destinationLocation != NULL) {
        consumer = CGDataConsumerCreateWithURL(s->settings->destinationLocation);
    }
    if (consumer == NULL) {
        pdfData = CFDataCreateMutable(kCFAllocatorDefault, 0);
        if (pdfData == NULL) {
            s->lastError = -108;
            return -108;
        }
        consumer = CGDataConsumerCreateWithCFData(pdfData);
        if (consumer == NULL) {
            CFRelease(pdfData);
            s->lastError = -108;
            return -108;
        }
    }

    CFDictionaryRef auxInfo = NULL;
    if (s->settings != NULL && s->settings->jobName != NULL) {
        const void *keys[1] = { kCGPDFContextTitle };
        const void *vals[1] = { s->settings->jobName };
        auxInfo = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 1,
            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    }

    CGContextRef ctx = CGPDFContextCreate(consumer, &mediaBox, auxInfo);
    if (auxInfo != NULL)
        CFRelease(auxInfo);
    if (ctx == NULL) {
        CGDataConsumerRelease(consumer);
        if (pdfData != NULL) CFRelease(pdfData);
        s->lastError = -50;
        return -50;
    }

    s->pdfData = pdfData;
    s->consumer = consumer;
    s->pdfContext = ctx;
    s->inDocument = true;
    s->inPage = false;
    s->lastError = 0;
    return 0;
}

OSStatus PMSessionEndDocumentNoDialog(void *session) {
    if (session == NULL || CFGetTypeID(session) != pm_session_type_id())
        return -50;
    struct __PMPrintSession *s = (struct __PMPrintSession *)session;
    if (!s->inDocument) {
        s->lastError = -50;
        return -50;
    }
    pm_session_close_pdf(s);
    s->lastError = 0;
    return 0;
}

OSStatus PMSessionBeginPageNoDialog(void *session, void *pageFormat, const void *pageFrame) {
    (void)pageFrame;
    if (session == NULL || CFGetTypeID(session) != pm_session_type_id())
        return -50;
    if (pageFormat != NULL && CFGetTypeID(pageFormat) != pm_pageformat_type_id())
        return -50;

    struct __PMPrintSession *s = (struct __PMPrintSession *)session;
    if (!s->inDocument || s->inPage || s->pdfContext == NULL) {
        s->lastError = -50;
        return -50;
    }

    CGRect mediaBox = s->currentMediaBox;
    if (pageFormat != NULL)
        mediaBox = ((const struct __PMPageFormat *)pageFormat)->paperRect;
    else if (s->pageFormat != NULL)
        mediaBox = s->pageFormat->paperRect;

    CGContextBeginPage(s->pdfContext, &mediaBox);
    s->inPage = true;
    s->lastError = 0;
    return 0;
}

OSStatus PMSessionEndPageNoDialog(void *session) {
    if (session == NULL || CFGetTypeID(session) != pm_session_type_id())
        return -50;
    struct __PMPrintSession *s = (struct __PMPrintSession *)session;
    if (!s->inDocument || !s->inPage || s->pdfContext == NULL) {
        s->lastError = -50;
        return -50;
    }
    CGContextEndPage(s->pdfContext);
    s->inPage = false;
    s->lastError = 0;
    return 0;
}

OSStatus PMSessionGetCGGraphicsContext(void *session, CGContextRef *context) {
    if (context != NULL)
        *context = NULL;
    if (session == NULL || context == NULL || CFGetTypeID(session) != pm_session_type_id())
        return -50;
    struct __PMPrintSession *s = (struct __PMPrintSession *)session;
    if (!s->inDocument || s->pdfContext == NULL) {
        s->lastError = -50;
        return -50;
    }
    *context = s->pdfContext;
    return 0;
}

OSStatus PMSessionGetDestinationType(void *session, void *settings,
    PMDestinationType *destinationType) {
    if (session == NULL || CFGetTypeID(session) != pm_session_type_id() ||
        destinationType == NULL)
        return -50;
    if (settings != NULL && CFGetTypeID(settings) != pm_settings_type_id())
        return -50;
    const struct __PMPrintSettings *ps = (const struct __PMPrintSettings *)settings;
    if (ps == NULL)
        ps = ((const struct __PMPrintSession *)session)->settings;
    *destinationType = (ps != NULL && ps->destinationType != kPMDestinationInvalid)
        ? ps->destinationType
        : kPMDestinationPrinter;
    return 0;
}

OSStatus PMSessionSetDestination(void *session, void *settings, PMDestinationType destType,
    CFStringRef destFormat, CFURLRef destLocation) {
    (void)destFormat;
    if (session == NULL || CFGetTypeID(session) != pm_session_type_id() ||
        settings == NULL || CFGetTypeID(settings) != pm_settings_type_id())
        return -50;
    struct __PMPrintSettings *ps = (struct __PMPrintSettings *)settings;
    ps->destinationType = destType;
    if (ps->destinationLocation != NULL) {
        CFRelease(ps->destinationLocation);
        ps->destinationLocation = NULL;
    }
    if (destLocation != NULL)
        ps->destinationLocation = (CFURLRef)(uintptr_t)CFRetain(destLocation);
    return 0;
}

OSStatus PMSetFirstPage(void *settings, UInt32 first, Boolean lock) {
    (void)lock;
    if (settings == NULL || CFGetTypeID(settings) != pm_settings_type_id())
        return -50;
    ((struct __PMPrintSettings *)settings)->firstPage = first;
    return 0;
}

OSStatus PMGetFirstPage(void *settings, UInt32 *first) {
    if (settings == NULL || first == NULL || CFGetTypeID(settings) != pm_settings_type_id())
        return -50;
    *first = ((const struct __PMPrintSettings *)settings)->firstPage;
    return 0;
}

OSStatus PMSetLastPage(void *settings, UInt32 last, Boolean lock) {
    (void)lock;
    if (settings == NULL || CFGetTypeID(settings) != pm_settings_type_id())
        return -50;
    ((struct __PMPrintSettings *)settings)->lastPage = last;
    return 0;
}

OSStatus PMGetLastPage(void *settings, UInt32 *last) {
    if (settings == NULL || last == NULL || CFGetTypeID(settings) != pm_settings_type_id())
        return -50;
    *last = ((const struct __PMPrintSettings *)settings)->lastPage;
    return 0;
}

OSStatus PMPrintSettingsSetJobName(void *settings, CFStringRef name) {
    if (settings == NULL || CFGetTypeID(settings) != pm_settings_type_id())
        return -50;
    struct __PMPrintSettings *ps = (struct __PMPrintSettings *)settings;
    if (ps->jobName != NULL) {
        CFRelease(ps->jobName);
        ps->jobName = NULL;
    }
    if (name != NULL)
        ps->jobName = CFStringCreateCopy(kCFAllocatorDefault, name);
    return 0;
}

OSStatus PMPrintSettingsGetJobName(void *settings, CFStringRef *name) {
    if (settings == NULL || name == NULL || CFGetTypeID(settings) != pm_settings_type_id())
        return -50;
    *name = ((const struct __PMPrintSettings *)settings)->jobName;
    return 0;
}

OSStatus PMGetAdjustedPaperRect(void *pageFormat, CGRect *paperRect) {
    if (paperRect != NULL)
        *paperRect = CGRectZero;
    if (pageFormat == NULL || paperRect == NULL ||
        CFGetTypeID(pageFormat) != pm_pageformat_type_id())
        return -50;
    *paperRect = ((const struct __PMPageFormat *)pageFormat)->paperRect;
    return 0;
}

OSStatus PMGetAdjustedPageRect(void *pageFormat, CGRect *pageRect) {
    if (pageRect != NULL)
        *pageRect = CGRectZero;
    if (pageFormat == NULL || pageRect == NULL ||
        CFGetTypeID(pageFormat) != pm_pageformat_type_id())
        return -50;
    *pageRect = ((const struct __PMPageFormat *)pageFormat)->pageRect;
    return 0;
}

/* ------------------------------------------------------------------ */
/* Carbon Pasteboard (CFRuntime-backed + pasteboardd Mach RPC)         */
/* ------------------------------------------------------------------ */

#define PB_SVC_NAME       "com.ravynos.pasteboardd"
#define PB_SVC_NAME_APPLE "com.apple.pboard"
#define PB_INLINE_MAX     (64 * 1024)

enum {
    PB_OP_DECLARE_TYPES    = 1,
    PB_OP_ADD_TYPES        = 2,
    PB_OP_SET_DATA         = 3,
    PB_OP_GET_DATA         = 4,
    PB_OP_GET_TYPES        = 5,
    PB_OP_GET_CHANGE_COUNT = 6,
    PB_OP_CLEAR            = 7
};

#define PB_F_INLINE     0x00000001u
#define PB_F_SHM_UPLOAD 0x00000002u

/* Wire-compatible with CoreServices/pasteboardd/pasteboard_ipc.h PBoardMessage */
typedef struct {
    mach_msg_header_t header;
    uint32_t op;
    uint32_t flags;
    int32_t  changeCount;
    uint32_t dataLen;
    uint32_t totalLen;
    uint32_t count;
    char     board[64];
    char     type[128];
    char     shmName[96];
    char     data[PB_INLINE_MAX];
} PBWireMessage;

enum {
    kPasteboardModified      = (1u << 0),
    kPasteboardClientIsOwner = (1u << 1)
};

enum {
    kBadPasteboardSyncErr          = -25130,
    kBadPasteboardIndexErr         = -25131,
    kBadPasteboardItemErr          = -25132,
    kBadPasteboardFlavorErr        = -25133,
    kDuplicatePasteboardFlavorErr  = -25134,
    kNotPasteboardOwnerErr         = -25135
};

typedef struct {
    CFStringRef flavorType;
    CFDataRef data;
    PasteboardFlavorFlags flags;
} PBFlavorEntry;

typedef struct {
    PasteboardItemID itemID;
    PBFlavorEntry *flavors;
    size_t nFlavors;
    size_t capFlavors;
} PBItemEntry;

typedef struct PBBoardStore {
    char name[64];
    Boolean localOnly;
    int32_t generation;
    PBItemEntry *items;
    size_t nItems;
    size_t capItems;
    CFURLRef pasteLocation;
    struct PBBoardStore *next;
} PBBoardStore;

struct __Pasteboard {
    CFRuntimeBase _base;
    PBBoardStore *store;
    int32_t syncedChangeCount;
    Boolean isOwner;
    Boolean ownsUniqueStore;
};

static CFTypeID __kPasteboardTypeID = _kCFRuntimeNotATypeID;
static pthread_mutex_t g_pbLock = PTHREAD_MUTEX_INITIALIZER;
static PBBoardStore *g_pbStores = NULL;
static uint64_t g_pbUniqueSeq = 0;

static void pb_clear_store_items(PBBoardStore *st) {
    for (size_t i = 0; i < st->nItems; i++) {
        PBItemEntry *it = &st->items[i];
        for (size_t j = 0; j < it->nFlavors; j++) {
            if (it->flavors[j].flavorType) CFRelease(it->flavors[j].flavorType);
            if (it->flavors[j].data) CFRelease(it->flavors[j].data);
        }
        free(it->flavors);
    }
    free(st->items);
    st->items = NULL;
    st->nItems = 0;
    st->capItems = 0;
}

static void __PasteboardFinalize(CFTypeRef cf) {
    struct __Pasteboard *pb = (struct __Pasteboard *)(uintptr_t)cf;
    if (pb->ownsUniqueStore && pb->store != NULL) {
        pb_clear_store_items(pb->store);
        if (pb->store->pasteLocation != NULL)
            CFRelease(pb->store->pasteLocation);
        free(pb->store);
    }
    pb->store = NULL;
}

static const CFRuntimeClass __PasteboardClass = {
    0,
    "Pasteboard",
    NULL,
    NULL,
    __PasteboardFinalize,
    NULL,
    NULL,
    NULL,
    NULL
};

CFTypeID PasteboardGetTypeID(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        __kPasteboardTypeID = _CFRuntimeRegisterClass(&__PasteboardClass);
    });
    return __kPasteboardTypeID;
}

static void pb_canonical_board_name(CFStringRef name, char *outBuf, size_t outSize, Boolean *outLocalOnly) {
    *outLocalOnly = false;
    if (name == NULL) {
        *outLocalOnly = true;
        snprintf(outBuf, outSize, "unique_%llu", (unsigned long long)++g_pbUniqueSeq);
        return;
    }
    char raw[128];
    if (!CFStringGetCString(name, raw, sizeof(raw), kCFStringEncodingUTF8)) {
        *outLocalOnly = true;
        snprintf(outBuf, outSize, "unique_%llu", (unsigned long long)++g_pbUniqueSeq);
        return;
    }
    if (strcmp(raw, "com.apple.pasteboard.unique") == 0) {
        *outLocalOnly = true;
        snprintf(outBuf, outSize, "unique_%llu", (unsigned long long)++g_pbUniqueSeq);
        return;
    }
    if (strcmp(raw, "com.apple.pasteboard.clipboard") == 0 ||
        strcmp(raw, "Apple CFPasteboard general") == 0 ||
        strcmp(raw, "NSGeneralPboard") == 0) {
        snprintf(outBuf, outSize, "NSGeneralPboard");
        return;
    }
    if (strcmp(raw, "com.apple.pasteboard.find") == 0 ||
        strcmp(raw, "NSFindPboard") == 0) {
        snprintf(outBuf, outSize, "NSFindPboard");
        return;
    }
    if (strcmp(raw, "com.apple.pasteboard.drag") == 0 ||
        strcmp(raw, "NSDragPboard") == 0) {
        snprintf(outBuf, outSize, "NSDragPboard");
        return;
    }
    if (strcmp(raw, "com.apple.pasteboard.font") == 0 ||
        strcmp(raw, "NSFontPboard") == 0) {
        snprintf(outBuf, outSize, "NSFontPboard");
        return;
    }
    if (strcmp(raw, "com.apple.pasteboard.ruler") == 0 ||
        strcmp(raw, "NSRulerPboard") == 0) {
        snprintf(outBuf, outSize, "NSRulerPboard");
        return;
    }
    snprintf(outBuf, outSize, "%s", raw);
}

static const char *pb_canonical_type_cstr(const char *type, char *buf, size_t sz) {
    if (strcmp(type, "NSStringPboardType") == 0 ||
        strcmp(type, "public.plain-text") == 0 ||
        strcmp(type, "com.apple.traditional-mac-plain-text") == 0)
        return "public.utf8-plain-text";
    if (strcmp(type, "NSRTFPboardType") == 0) return "public.rtf";
    if (strcmp(type, "NSTIFFPboardType") == 0) return "public.tiff";
    if (strcmp(type, "NSPDFPboardType") == 0) return "com.adobe.pdf";
    if (strcmp(type, "NSURLPboardType") == 0) return "public.file-url";
    snprintf(buf, sz, "%s", type);
    return buf;
}

static mach_port_t pb_lookup_server(void) {
    mach_port_t port = MACH_PORT_NULL;
    if (bootstrap_port == MACH_PORT_NULL)
        bootstrap_init();
    if (bootstrap_look_up(bootstrap_port, PB_SVC_NAME, &port) != KERN_SUCCESS) {
        if (bootstrap_look_up(bootstrap_port, PB_SVC_NAME_APPLE, &port) != KERN_SUCCESS)
            return MACH_PORT_NULL;
    }
    return port;
}

static Boolean pb_rpc(const PBWireMessage *req, PBWireMessage *reply) {
    mach_port_t port = pb_lookup_server();
    if (port == MACH_PORT_NULL)
        return false;

    mach_port_t replyPort = MACH_PORT_NULL;
    if (mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &replyPort) != KERN_SUCCESS) {
        mach_port_deallocate(mach_task_self(), port);
        return false;
    }
    if (mach_port_insert_right(mach_task_self(), replyPort, replyPort, MACH_MSG_TYPE_MAKE_SEND) != KERN_SUCCESS) {
        mach_port_deallocate(mach_task_self(), replyPort);
        mach_port_deallocate(mach_task_self(), port);
        return false;
    }

    PBWireMessage *sendBuf = (PBWireMessage *)malloc(sizeof(PBWireMessage));
    if (sendBuf == NULL) {
        mach_port_deallocate(mach_task_self(), replyPort);
        mach_port_deallocate(mach_task_self(), port);
        return false;
    }
    memcpy(sendBuf, req, sizeof(PBWireMessage));
    sendBuf->header.msgh_remote_port = port;
    sendBuf->header.msgh_local_port = replyPort;
    sendBuf->header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    sendBuf->header.msgh_size = sizeof(PBWireMessage);

    kern_return_t kr = mach_msg((mach_msg_header_t *)sendBuf,
        MACH_SEND_MSG | MACH_SEND_TIMEOUT, sizeof(PBWireMessage), 0,
        MACH_PORT_NULL, 500, MACH_PORT_NULL);
    free(sendBuf);
    if (kr != MACH_MSG_SUCCESS) {
        mach_port_deallocate(mach_task_self(), replyPort);
        mach_port_deallocate(mach_task_self(), port);
        return false;
    }

    memset(reply, 0, sizeof(PBWireMessage));
    kr = mach_msg((mach_msg_header_t *)reply, MACH_RCV_MSG | MACH_RCV_TIMEOUT,
        0, sizeof(PBWireMessage), replyPort, 500, MACH_PORT_NULL);
    mach_port_deallocate(mach_task_self(), replyPort);
    mach_port_deallocate(mach_task_self(), port);
    return kr == MACH_MSG_SUCCESS ? true : false;
}

static CFDataRef pb_read_shm(const char *shmName, uint32_t length) {
    if (shmName == NULL || shmName[0] == '\0' || length == 0)
        return NULL;
    int fd = shm_open(shmName, O_RDONLY, 0600);
    if (fd < 0)
        return NULL;
    void *map = mmap(NULL, length, PROT_READ, MAP_SHARED, fd, 0);
    close(fd);
    if (map == MAP_FAILED)
        return NULL;
    CFDataRef data = CFDataCreate(kCFAllocatorDefault, (const UInt8 *)map, (CFIndex)length);
    munmap(map, length);
    return data;
}

static PBItemEntry *pb_find_or_create_item(PBBoardStore *st, PasteboardItemID itemID, Boolean create) {
    for (size_t i = 0; i < st->nItems; i++) {
        if (st->items[i].itemID == itemID)
            return &st->items[i];
    }
    if (!create)
        return NULL;
    if (st->nItems == st->capItems) {
        size_t newCap = st->capItems ? st->capItems * 2 : 4;
        PBItemEntry *grown = (PBItemEntry *)realloc(st->items, newCap * sizeof(PBItemEntry));
        if (grown == NULL)
            return NULL;
        st->items = grown;
        st->capItems = newCap;
    }
    PBItemEntry *it = &st->items[st->nItems++];
    memset(it, 0, sizeof(*it));
    it->itemID = itemID;
    return it;
}

static OSStatus pb_store_put_flavor(PBBoardStore *st, PasteboardItemID itemID,
    CFStringRef flavorType, CFDataRef data, PasteboardFlavorFlags flags) {
    PBItemEntry *it = pb_find_or_create_item(st, itemID, true);
    if (it == NULL)
        return -108;

    for (size_t i = 0; i < it->nFlavors; i++) {
        if (CFStringCompare(it->flavors[i].flavorType, flavorType, 0) == kCFCompareEqualTo) {
            if (it->flavors[i].data) CFRelease(it->flavors[i].data);
            it->flavors[i].data = data ? CFDataCreateCopy(kCFAllocatorDefault, data) : CFDataCreate(kCFAllocatorDefault, NULL, 0);
            it->flavors[i].flags = flags;
            return 0;
        }
    }

    if (it->nFlavors == it->capFlavors) {
        size_t newCap = it->capFlavors ? it->capFlavors * 2 : 4;
        PBFlavorEntry *grown = (PBFlavorEntry *)realloc(it->flavors, newCap * sizeof(PBFlavorEntry));
        if (grown == NULL)
            return -108;
        it->flavors = grown;
        it->capFlavors = newCap;
    }
    PBFlavorEntry *fl = &it->flavors[it->nFlavors++];
    fl->flavorType = CFStringCreateCopy(kCFAllocatorDefault, flavorType);
    fl->data = data ? CFDataCreateCopy(kCFAllocatorDefault, data) : CFDataCreate(kCFAllocatorDefault, NULL, 0);
    fl->flags = flags;
    return 0;
}

static void pb_pull_remote_board(PBBoardStore *st, int32_t *outChangeCount) {
    if (st->localOnly)
        return;
    PBWireMessage *req = (PBWireMessage *)calloc(1, sizeof(PBWireMessage));
    PBWireMessage *reply = (PBWireMessage *)calloc(1, sizeof(PBWireMessage));
    if (req == NULL || reply == NULL) {
        free(req); free(reply);
        return;
    }

    req->op = PB_OP_GET_TYPES;
    snprintf(req->board, sizeof(req->board), "%s", st->name);
    if (!pb_rpc(req, reply)) {
        free(req); free(reply);
        return;
    }

    if (outChangeCount != NULL)
        *outChangeCount = reply->changeCount;

    pb_clear_store_items(st);
    st->generation = reply->changeCount;

    uint32_t off = 0;
    while (off < reply->dataLen && reply->data[off] != '\0') {
        size_t slen = strnlen(reply->data + off, reply->dataLen - off);
        if (slen == 0)
            break;
        char tname[128];
        size_t copyLen = slen < sizeof(tname) - 1 ? slen : sizeof(tname) - 1;
        memcpy(tname, reply->data + off, copyLen);
        tname[copyLen] = '\0';

        PBWireMessage *dreq = (PBWireMessage *)calloc(1, sizeof(PBWireMessage));
        PBWireMessage *drep = (PBWireMessage *)calloc(1, sizeof(PBWireMessage));
        if (dreq && drep) {
            dreq->op = PB_OP_GET_DATA;
            snprintf(dreq->board, sizeof(dreq->board), "%s", st->name);
            snprintf(dreq->type, sizeof(dreq->type), "%s", tname);
            CFDataRef payload = NULL;
            if (pb_rpc(dreq, drep)) {
                if (drep->flags & PB_F_INLINE) {
                    payload = CFDataCreate(kCFAllocatorDefault,
                        (const UInt8 *)drep->data, (CFIndex)drep->dataLen);
                } else if (drep->totalLen > 0 && drep->shmName[0] != '\0') {
                    payload = pb_read_shm(drep->shmName, drep->totalLen);
                }
            }
            CFStringRef cfType = CFStringCreateWithCString(kCFAllocatorDefault, tname, kCFStringEncodingUTF8);
            if (cfType != NULL) {
                pb_store_put_flavor(st, (PasteboardItemID)(uintptr_t)1, cfType, payload, 0);
                CFRelease(cfType);
            }
            if (payload != NULL)
                CFRelease(payload);
        }
        free(dreq);
        free(drep);
        off += (uint32_t)slen + 1;
    }

    free(req);
    free(reply);
}

OSStatus PasteboardCreate(CFStringRef name, PasteboardRef *pasteboard) {
    if (pasteboard == NULL)
        return -50;
    *pasteboard = NULL;

    pthread_mutex_lock(&g_pbLock);
    char boardName[64];
    Boolean localOnly = false;
    pb_canonical_board_name(name, boardName, sizeof(boardName), &localOnly);

    PBBoardStore *store = NULL;
    if (!localOnly) {
        for (PBBoardStore *cur = g_pbStores; cur != NULL; cur = cur->next) {
            if (strcmp(cur->name, boardName) == 0) {
                store = cur;
                break;
            }
        }
    }
    if (store == NULL) {
        store = (PBBoardStore *)calloc(1, sizeof(PBBoardStore));
        if (store == NULL) {
            pthread_mutex_unlock(&g_pbLock);
            return -108;
        }
        snprintf(store->name, sizeof(store->name), "%s", boardName);
        store->localOnly = localOnly;
        if (!localOnly) {
            store->next = g_pbStores;
            g_pbStores = store;
        }
    }

    struct __Pasteboard *pb = (struct __Pasteboard *)(uintptr_t)_CFRuntimeCreateInstance(
        kCFAllocatorDefault, PasteboardGetTypeID(),
        sizeof(struct __Pasteboard) - sizeof(CFRuntimeBase), NULL);
    if (pb == NULL) {
        if (localOnly) free(store);
        pthread_mutex_unlock(&g_pbLock);
        return -108;
    }
    pb->store = store;
    pb->syncedChangeCount = store->generation;
    pb->isOwner = false;
    pb->ownsUniqueStore = localOnly;

    if (!localOnly)
        pb_pull_remote_board(store, &pb->syncedChangeCount);

    pthread_mutex_unlock(&g_pbLock);
    *pasteboard = pb;
    return 0;
}

PasteboardSyncFlags PasteboardSynchronize(PasteboardRef pasteboard) {
    if (pasteboard == NULL || CFGetTypeID(pasteboard) != PasteboardGetTypeID())
        return 0;

    pthread_mutex_lock(&g_pbLock);
    PBBoardStore *st = pasteboard->store;
    PasteboardSyncFlags flags = 0;

    if (!st->localOnly) {
        PBWireMessage *req = (PBWireMessage *)calloc(1, sizeof(PBWireMessage));
        PBWireMessage *rep = (PBWireMessage *)calloc(1, sizeof(PBWireMessage));
        if (req && rep) {
            req->op = PB_OP_GET_CHANGE_COUNT;
            snprintf(req->board, sizeof(req->board), "%s", st->name);
            if (pb_rpc(req, rep) && rep->changeCount != pasteboard->syncedChangeCount) {
                pb_pull_remote_board(st, &pasteboard->syncedChangeCount);
                pasteboard->isOwner = false;
                flags |= kPasteboardModified;
            }
        }
        free(req);
        free(rep);
    }

    if (st->generation != pasteboard->syncedChangeCount) {
        pasteboard->syncedChangeCount = st->generation;
        flags |= kPasteboardModified;
    }
    if (pasteboard->isOwner)
        flags |= kPasteboardClientIsOwner;

    pthread_mutex_unlock(&g_pbLock);
    return flags;
}

OSStatus PasteboardClear(PasteboardRef pasteboard) {
    if (pasteboard == NULL || CFGetTypeID(pasteboard) != PasteboardGetTypeID())
        return -50;

    pthread_mutex_lock(&g_pbLock);
    PBBoardStore *st = pasteboard->store;
    pb_clear_store_items(st);
    st->generation++;
    pasteboard->isOwner = true;

    if (!st->localOnly) {
        PBWireMessage *req = (PBWireMessage *)calloc(1, sizeof(PBWireMessage));
        PBWireMessage *rep = (PBWireMessage *)calloc(1, sizeof(PBWireMessage));
        if (req && rep) {
            req->op = PB_OP_CLEAR;
            snprintf(req->board, sizeof(req->board), "%s", st->name);
            if (pb_rpc(req, rep)) {
                st->generation = rep->changeCount;
            }
        }
        free(req);
        free(rep);
    }
    pasteboard->syncedChangeCount = st->generation;
    pthread_mutex_unlock(&g_pbLock);
    return 0;
}

OSStatus PasteboardGetItemCount(PasteboardRef pasteboard, ItemCount *outItemCount) {
    if (pasteboard == NULL || outItemCount == NULL ||
        CFGetTypeID(pasteboard) != PasteboardGetTypeID())
        return -50;

    pthread_mutex_lock(&g_pbLock);
    *outItemCount = (ItemCount)pasteboard->store->nItems;
    pthread_mutex_unlock(&g_pbLock);
    return 0;
}

OSStatus PasteboardGetItemIdentifier(PasteboardRef pasteboard, CFIndex inIndex, PasteboardItemID *outItem) {
    if (pasteboard == NULL || outItem == NULL ||
        CFGetTypeID(pasteboard) != PasteboardGetTypeID())
        return -50;
    *outItem = NULL;

    pthread_mutex_lock(&g_pbLock);
    PBBoardStore *st = pasteboard->store;
    if (inIndex < 1 || (size_t)inIndex > st->nItems) {
        pthread_mutex_unlock(&g_pbLock);
        return kBadPasteboardIndexErr;
    }
    *outItem = st->items[inIndex - 1].itemID;
    pthread_mutex_unlock(&g_pbLock);
    return 0;
}

OSStatus PasteboardCopyItemFlavors(PasteboardRef pasteboard, PasteboardItemID inItem, CFArrayRef *outFlavorTypes) {
    if (pasteboard == NULL || outFlavorTypes == NULL ||
        CFGetTypeID(pasteboard) != PasteboardGetTypeID())
        return -50;
    *outFlavorTypes = NULL;

    pthread_mutex_lock(&g_pbLock);
    PBItemEntry *it = pb_find_or_create_item(pasteboard->store, inItem, false);
    if (it == NULL) {
        pthread_mutex_unlock(&g_pbLock);
        return kBadPasteboardItemErr;
    }
    CFMutableArrayRef arr = CFArrayCreateMutable(kCFAllocatorDefault,
        (CFIndex)it->nFlavors, &kCFTypeArrayCallBacks);
    for (size_t i = 0; i < it->nFlavors; i++)
        CFArrayAppendValue(arr, it->flavors[i].flavorType);
    pthread_mutex_unlock(&g_pbLock);

    *outFlavorTypes = arr;
    return 0;
}

OSStatus PasteboardGetItemFlavorFlags(PasteboardRef pasteboard, PasteboardItemID inItem,
    CFStringRef inFlavorType, PasteboardFlavorFlags *outFlags) {
    if (pasteboard == NULL || inFlavorType == NULL || outFlags == NULL ||
        CFGetTypeID(pasteboard) != PasteboardGetTypeID())
        return -50;
    *outFlags = 0;

    pthread_mutex_lock(&g_pbLock);
    PBItemEntry *it = pb_find_or_create_item(pasteboard->store, inItem, false);
    if (it == NULL) {
        pthread_mutex_unlock(&g_pbLock);
        return kBadPasteboardItemErr;
    }
    for (size_t i = 0; i < it->nFlavors; i++) {
        if (CFStringCompare(it->flavors[i].flavorType, inFlavorType, 0) == kCFCompareEqualTo) {
            *outFlags = it->flavors[i].flags;
            pthread_mutex_unlock(&g_pbLock);
            return 0;
        }
    }
    pthread_mutex_unlock(&g_pbLock);
    return kBadPasteboardFlavorErr;
}

OSStatus PasteboardCopyItemFlavorData(PasteboardRef pasteboard, PasteboardItemID inItem,
    CFStringRef inFlavorType, CFDataRef *outData) {
    if (pasteboard == NULL || inFlavorType == NULL || outData == NULL ||
        CFGetTypeID(pasteboard) != PasteboardGetTypeID())
        return -50;
    *outData = NULL;

    char reqTypeRaw[128];
    char canonBuf[128];
    if (!CFStringGetCString(inFlavorType, reqTypeRaw, sizeof(reqTypeRaw), kCFStringEncodingUTF8))
        return -50;
    const char *canonType = pb_canonical_type_cstr(reqTypeRaw, canonBuf, sizeof(canonBuf));
    CFStringRef cfCanon = CFStringCreateWithCString(kCFAllocatorDefault, canonType, kCFStringEncodingUTF8);

    pthread_mutex_lock(&g_pbLock);
    PBBoardStore *st = pasteboard->store;
    PBItemEntry *it = pb_find_or_create_item(st, inItem, false);
    if (it == NULL) {
        pthread_mutex_unlock(&g_pbLock);
        if (cfCanon) CFRelease(cfCanon);
        return kBadPasteboardItemErr;
    }

    CFDataRef found = NULL;
    for (size_t i = 0; i < it->nFlavors; i++) {
        if (CFStringCompare(it->flavors[i].flavorType, inFlavorType, 0) == kCFCompareEqualTo ||
            (cfCanon && CFStringCompare(it->flavors[i].flavorType, cfCanon, 0) == kCFCompareEqualTo)) {
            found = it->flavors[i].data ? CFDataCreateCopy(kCFAllocatorDefault, it->flavors[i].data) : NULL;
            break;
        }
        char storedRaw[128];
        char storedCanonBuf[128];
        if (CFStringGetCString(it->flavors[i].flavorType, storedRaw, sizeof(storedRaw), kCFStringEncodingUTF8)) {
            const char *storedCanon = pb_canonical_type_cstr(storedRaw, storedCanonBuf, sizeof(storedCanonBuf));
            if (strcmp(storedCanon, canonType) == 0) {
                found = it->flavors[i].data ? CFDataCreateCopy(kCFAllocatorDefault, it->flavors[i].data) : NULL;
                break;
            }
        }
    }
    pthread_mutex_unlock(&g_pbLock);
    if (cfCanon) CFRelease(cfCanon);

    if (found == NULL)
        return kBadPasteboardFlavorErr;
    *outData = found;
    return 0;
}

OSStatus PasteboardPutItemFlavor(PasteboardRef pasteboard, PasteboardItemID inItem,
    CFStringRef inFlavorType, CFDataRef inData, PasteboardFlavorFlags inFlags) {
    if (pasteboard == NULL || inFlavorType == NULL ||
        CFGetTypeID(pasteboard) != PasteboardGetTypeID())
        return -50;

    char typeRaw[128];
    char canonBuf[128];
    if (!CFStringGetCString(inFlavorType, typeRaw, sizeof(typeRaw), kCFStringEncodingUTF8))
        return -50;
    const char *canonType = pb_canonical_type_cstr(typeRaw, canonBuf, sizeof(canonBuf));

    pthread_mutex_lock(&g_pbLock);
    PBBoardStore *st = pasteboard->store;
    OSStatus err = pb_store_put_flavor(st, inItem, inFlavorType, inData, inFlags);
    if (err != 0) {
        pthread_mutex_unlock(&g_pbLock);
        return err;
    }
    st->generation++;
    pasteboard->isOwner = true;

    if (!st->localOnly) {
        PBWireMessage *req = (PBWireMessage *)calloc(1, sizeof(PBWireMessage));
        PBWireMessage *rep = (PBWireMessage *)calloc(1, sizeof(PBWireMessage));
        if (req && rep) {
            static unsigned int uploadSeq = 0;
            size_t len = inData ? (size_t)CFDataGetLength(inData) : 0;
            const UInt8 *bytes = inData ? CFDataGetBytePtr(inData) : NULL;
            req->op = PB_OP_SET_DATA;
            snprintf(req->board, sizeof(req->board), "%s", st->name);
            snprintf(req->type, sizeof(req->type), "%s", canonType);
            req->totalLen = (uint32_t)len;

            Boolean okToSend = true;
            if (len > PB_INLINE_MAX) {
                snprintf(req->shmName, sizeof(req->shmName), "/pb_carbon_%d_%u",
                         (int)getpid(), ++uploadSeq);
                shm_unlink(req->shmName);
                int fd = shm_open(req->shmName, O_CREAT | O_EXCL | O_RDWR, 0600);
                if (fd < 0 || ftruncate(fd, (off_t)len) != 0) {
                    if (fd >= 0) close(fd);
                    shm_unlink(req->shmName);
                    okToSend = false;
                } else {
                    void *map = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
                    if (map == MAP_FAILED) {
                        close(fd);
                        shm_unlink(req->shmName);
                        okToSend = false;
                    } else {
                        memcpy(map, bytes, len);
                        munmap(map, len);
                        close(fd);
                        req->flags = PB_F_SHM_UPLOAD;
                        req->dataLen = 0;
                    }
                }
            } else {
                req->dataLen = (uint32_t)len;
                if (len > 0 && bytes != NULL)
                    memcpy(req->data, bytes, len);
            }

            if (okToSend && pb_rpc(req, rep))
                st->generation = rep->changeCount;
        }
        free(req);
        free(rep);
    }
    pasteboard->syncedChangeCount = st->generation;
    pthread_mutex_unlock(&g_pbLock);
    return 0;
}

OSStatus PasteboardSetPasteLocation(PasteboardRef pasteboard, CFURLRef location) {
    if (pasteboard == NULL || CFGetTypeID(pasteboard) != PasteboardGetTypeID())
        return -50;
    pthread_mutex_lock(&g_pbLock);
    PBBoardStore *st = pasteboard->store;
    if (st->pasteLocation != NULL) {
        CFRelease(st->pasteLocation);
        st->pasteLocation = NULL;
    }
    if (location != NULL)
        st->pasteLocation = (CFURLRef)(uintptr_t)CFRetain(location);
    st->generation++;
    pthread_mutex_unlock(&g_pbLock);
    return 0;
}

OSStatus PasteboardCopyPasteLocation(PasteboardRef pasteboard, CFURLRef *location) {
    if (location != NULL)
        *location = NULL;
    if (pasteboard == NULL || location == NULL ||
        CFGetTypeID(pasteboard) != PasteboardGetTypeID())
        return -50;
    pthread_mutex_lock(&g_pbLock);
    CFURLRef loc = pasteboard->store->pasteLocation;
    if (loc != NULL)
        *location = (CFURLRef)(uintptr_t)CFRetain(loc);
    pthread_mutex_unlock(&g_pbLock);
    return (loc != NULL) ? 0 : kBadPasteboardFlavorErr;
}

Boolean UAZoomEnabled(void) {
    return false;   /* zoom is a WindowServer feature that does not exist */
}
