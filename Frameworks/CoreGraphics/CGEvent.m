/*
 * Quartz Event Services
 * Copyright (C) 2024-2026 Zoe Knox <zoe@ravynsoft.com>
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
 * THE SOFTWARE.
 */

#import <CoreFoundation/CFRuntime.h>
#import <CoreFoundation/CFMachPort.h>
#import <CoreGraphics/CGGeometry.h>
#import <CoreGraphics/CGDirectDisplay.h>
#import <CoreGraphics/CGEvent.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define CGEVENT_MAX_UNICHARS 32
#define CGEVENT_DATA_MAGIC   0x43474556u /* 'CGEV' */
#define CGEVENT_DATA_VERSION 1u

struct __CGEventSource {
    CFRuntimeBase _base;
    CGEventSourceStateID stateID;
    CGEventSourceKeyboardType keyboardType;
    int64_t userData;
    double pixelsPerLine;
    CFTimeInterval suppressionInterval;
    CGEventFilterMask filterMask[kCGNumberOfEventSuppressionStates];
};

typedef struct __CGEventPayload {
    uint32_t magic;
    uint32_t version;
    CGEventType type;
    CGPoint location;
    CGEventTimestamp timestamp;
    CGEventFlags flags;
    CGMouseButton mouseButton;
    CGKeyCode virtualKey;
    uint8_t keyAutorepeat;
    uint8_t _pad[1];
    UniCharCount unicodeLength;
    UniChar unicodeString[CGEVENT_MAX_UNICHARS];
    CGScrollEventUnit scrollUnits;
    int64_t mouseNumber;
    int64_t clickState;
    double mousePressure;
    int64_t deltaX;
    int64_t deltaY;
    int64_t mouseSubtype;
    int64_t scrollDeltaAxis1;
    int64_t scrollDeltaAxis2;
    int64_t scrollDeltaAxis3;
    double scrollFixedDeltaAxis1;
    double scrollFixedDeltaAxis2;
    double scrollFixedDeltaAxis3;
    int64_t scrollPointDeltaAxis1;
    int64_t scrollPointDeltaAxis2;
    int64_t scrollPointDeltaAxis3;
    int64_t scrollIsContinuous;
    int64_t scrollPhase;
    int64_t scrollMomentumPhase;
    int64_t targetPid;
    int64_t sourcePid;
    int64_t sourceUid;
    int64_t sourceGid;
    int64_t sourceUserData;
    CGEventSourceKeyboardType keyboardType;
} CGEventPayload;

struct __CGEvent {
    CFRuntimeBase _base;
    CGEventSourceRef source;
    CGEventPayload p;
};

static CFTypeID __kCGEventTypeID = _kCFRuntimeNotATypeID;
static CFTypeID __kCGEventSourceTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t __CGEventTypeOnce = PTHREAD_ONCE_INIT;
static pthread_once_t __CGEventSourceTypeOnce = PTHREAD_ONCE_INIT;

static void __CGEventFinalize(CFTypeRef cf) {
    struct __CGEvent *ev = (struct __CGEvent *)cf;
    if (ev->source != NULL) {
        CFRelease(ev->source);
        ev->source = NULL;
    }
}

static const CFRuntimeClass __CGEventClass = {
    0,
    "CGEvent",
    NULL,
    NULL,
    __CGEventFinalize,
    NULL,
    NULL,
    NULL,
    NULL
};

static const CFRuntimeClass __CGEventSourceClass = {
    0,
    "CGEventSource",
    NULL,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL
};

static void __CGEventRegisterType(void) {
    __kCGEventTypeID = _CFRuntimeRegisterClass(&__CGEventClass);
}

static void __CGEventSourceRegisterType(void) {
    __kCGEventSourceTypeID = _CFRuntimeRegisterClass(&__CGEventSourceClass);
}

static CGEventTimestamp __CGEventNowTimestamp(void) {
    return (CGEventTimestamp)mach_absolute_time();
}

static CGEventFlags CGEventSourceCurrentFlags = 0;

CFTypeID CGEventGetTypeID(void) {
    pthread_once(&__CGEventTypeOnce, __CGEventRegisterType);
    return __kCGEventTypeID;
}

CGEventRef CGEventCreate(CGEventSourceRef source) {
    CFTypeID typeID = CGEventGetTypeID();
    CFIndex extra = (CFIndex)(sizeof(struct __CGEvent) - sizeof(CFRuntimeBase));
    struct __CGEvent *ev = (struct __CGEvent *)_CFRuntimeCreateInstance(
        kCFAllocatorDefault, typeID, extra, NULL);
    if (ev == NULL)
        return NULL;
    memset(&ev->source, 0, (size_t)extra);
    ev->p.magic = CGEVENT_DATA_MAGIC;
    ev->p.version = CGEVENT_DATA_VERSION;
    ev->p.timestamp = __CGEventNowTimestamp();
    ev->p.flags = CGEventSourceCurrentFlags;
    ev->p.sourcePid = (int64_t)getpid();
    ev->p.sourceUid = (int64_t)getuid();
    ev->p.sourceGid = (int64_t)getgid();
    if (source != NULL) {
        ev->source = (CGEventSourceRef)CFRetain(source);
        ev->p.sourceUserData = source->userData;
        ev->p.keyboardType = source->keyboardType;
    }
    return ev;
}

CFDataRef CGEventCreateData(CFAllocatorRef allocator, CGEventRef event) {
    if (event == NULL)
        return NULL;
    return CFDataCreate(allocator, (const UInt8 *)&event->p, (CFIndex)sizeof(CGEventPayload));
}

CGEventRef CGEventCreateFromData(CFAllocatorRef allocator, CFDataRef data) {
    (void)allocator;
    if (data == NULL || CFDataGetLength(data) < (CFIndex)sizeof(CGEventPayload))
        return NULL;
    const CGEventPayload *src = (const CGEventPayload *)CFDataGetBytePtr(data);
    if (src == NULL || src->magic != CGEVENT_DATA_MAGIC || src->version != CGEVENT_DATA_VERSION)
        return NULL;
    CGEventRef ev = CGEventCreate(NULL);
    if (ev == NULL)
        return NULL;
    ev->p = *src;
    if (ev->p.unicodeLength > CGEVENT_MAX_UNICHARS)
        ev->p.unicodeLength = CGEVENT_MAX_UNICHARS;
    return ev;
}

CGEventRef CGEventCreateMouseEvent(CGEventSourceRef source, CGEventType mouseType,
    CGPoint mouseCursorPosition, CGMouseButton mouseButton) {
    CGEventRef ev = CGEventCreate(source);
    if (ev == NULL)
        return NULL;
    ev->p.type = mouseType;
    ev->p.location = mouseCursorPosition;
    ev->p.mouseButton = mouseButton;
    if (mouseType == kCGEventLeftMouseDown || mouseType == kCGEventRightMouseDown ||
        mouseType == kCGEventOtherMouseDown) {
        ev->p.clickState = 1;
        ev->p.mousePressure = 1.0;
    }
    return ev;
}

CGEventRef CGEventCreateKeyboardEvent(CGEventSourceRef source, CGKeyCode virtualKey, bool keyDown) {
    CGEventRef ev = CGEventCreate(source);
    if (ev == NULL)
        return NULL;
    ev->p.type = keyDown ? kCGEventKeyDown : kCGEventKeyUp;
    ev->p.virtualKey = virtualKey;
    return ev;
}

CGEventRef CGEventCreateScrollWheelEvent(CGEventSourceRef source, CGScrollEventUnit units,
    uint32_t wheelCount, int32_t wheel1, ...) {
    CGEventRef ev = CGEventCreate(source);
    if (ev == NULL)
        return NULL;
    ev->p.type = kCGEventScrollWheel;
    ev->p.scrollUnits = units;
    ev->p.scrollIsContinuous = (units == kCGScrollEventUnitPixel) ? 1 : 0;

    int32_t w1 = (wheelCount >= 1) ? wheel1 : 0;
    int32_t w2 = 0;
    int32_t w3 = 0;
    if (wheelCount >= 2) {
        va_list ap;
        va_start(ap, wheel1);
        w2 = va_arg(ap, int32_t);
        if (wheelCount >= 3)
            w3 = va_arg(ap, int32_t);
        va_end(ap);
    }

    double ppl = (source != NULL && source->pixelsPerLine > 0.0) ? source->pixelsPerLine : 10.0;
    if (units == kCGScrollEventUnitPixel) {
        ev->p.scrollPointDeltaAxis1 = w1;
        ev->p.scrollPointDeltaAxis2 = w2;
        ev->p.scrollPointDeltaAxis3 = w3;
        ev->p.scrollDeltaAxis1 = (int64_t)(w1 / ppl);
        ev->p.scrollDeltaAxis2 = (int64_t)(w2 / ppl);
        ev->p.scrollDeltaAxis3 = (int64_t)(w3 / ppl);
        ev->p.scrollFixedDeltaAxis1 = (double)w1 / ppl;
        ev->p.scrollFixedDeltaAxis2 = (double)w2 / ppl;
        ev->p.scrollFixedDeltaAxis3 = (double)w3 / ppl;
    } else {
        ev->p.scrollDeltaAxis1 = w1;
        ev->p.scrollDeltaAxis2 = w2;
        ev->p.scrollDeltaAxis3 = w3;
        ev->p.scrollFixedDeltaAxis1 = (double)w1;
        ev->p.scrollFixedDeltaAxis2 = (double)w2;
        ev->p.scrollFixedDeltaAxis3 = (double)w3;
        ev->p.scrollPointDeltaAxis1 = (int64_t)(w1 * ppl);
        ev->p.scrollPointDeltaAxis2 = (int64_t)(w2 * ppl);
        ev->p.scrollPointDeltaAxis3 = (int64_t)(w3 * ppl);
    }
    return ev;
}

CGEventRef CGEventCreateCopy(CGEventRef event) {
    if (event == NULL)
        return NULL;
    CGEventRef copy = CGEventCreate(event->source);
    if (copy == NULL)
        return NULL;
    copy->p = event->p;
    return copy;
}

CGEventSourceRef CGEventCreateSourceFromEvent(CGEventRef event) {
    if (event == NULL)
        return NULL;
    if (event->source != NULL)
        return (CGEventSourceRef)CFRetain(event->source);
    return CGEventSourceCreate(kCGEventSourceStatePrivate);
}

void CGEventSetSource(CGEventRef event, CGEventSourceRef source) {
    if (event == NULL)
        return;
    if (source != NULL)
        CFRetain(source);
    if (event->source != NULL)
        CFRelease(event->source);
    event->source = source;
    if (source != NULL) {
        event->p.sourceUserData = source->userData;
        event->p.keyboardType = source->keyboardType;
    }
}

CGEventType CGEventGetType(CGEventRef event) {
    return (event != NULL) ? event->p.type : kCGEventNull;
}

void CGEventSetType(CGEventRef event, CGEventType type) {
    if (event != NULL)
        event->p.type = type;
}

CGEventTimestamp CGEventGetTimestamp(CGEventRef event) {
    return (event != NULL) ? event->p.timestamp : 0;
}

void CGEventSetTimestamp(CGEventRef event, CGEventTimestamp timestamp) {
    if (event != NULL)
        event->p.timestamp = timestamp;
}

CGPoint CGEventGetLocation(CGEventRef event) {
    return (event != NULL) ? event->p.location : CGPointZero;
}

CGPoint CGEventGetUnflippedLocation(CGEventRef event) {
    if (event == NULL)
        return CGPointZero;
    CGPoint pt = event->p.location;
    size_t h = CGDisplayPixelsHigh(CGMainDisplayID());
    if (h > 0)
        pt.y = (CGFloat)h - pt.y;
    return pt;
}

void CGEventSetLocation(CGEventRef event, CGPoint location) {
    if (event != NULL)
        event->p.location = location;
}

CGEventFlags CGEventGetFlags(CGEventRef event) {
    return (event != NULL) ? event->p.flags : 0;
}

void CGEventSetFlags(CGEventRef event, CGEventFlags flags) {
    if (event != NULL)
        event->p.flags = flags;
}

void CGEventKeyboardGetUnicodeString(CGEventRef event, UniCharCount maxStringLength,
    UniCharCount *actualStringLength, UniChar *unicodeString) {
    if (event == NULL) {
        if (actualStringLength != NULL)
            *actualStringLength = 0;
        return;
    }
    UniCharCount n = event->p.unicodeLength;
    if (actualStringLength != NULL)
        *actualStringLength = n;
    if (unicodeString != NULL && maxStringLength > 0) {
        UniCharCount toCopy = (n < maxStringLength) ? n : maxStringLength;
        if (toCopy > 0)
            memcpy(unicodeString, event->p.unicodeString, (size_t)toCopy * sizeof(UniChar));
    }
}

void CGEventKeyboardSetUnicodeString(CGEventRef event, UniCharCount stringLength,
    const UniChar *unicodeString) {
    if (event == NULL)
        return;
    if (unicodeString == NULL || stringLength == 0) {
        event->p.unicodeLength = 0;
        return;
    }
    UniCharCount toCopy = (stringLength > CGEVENT_MAX_UNICHARS) ? CGEVENT_MAX_UNICHARS : stringLength;
    memcpy(event->p.unicodeString, unicodeString, (size_t)toCopy * sizeof(UniChar));
    event->p.unicodeLength = toCopy;
}

int64_t CGEventGetIntegerValueField(CGEventRef event, CGEventField field) {
    if (event == NULL)
        return 0;
    switch (field) {
    case kCGMouseEventNumber:
        return event->p.mouseNumber;
    case kCGMouseEventClickState:
        return event->p.clickState;
    case kCGMouseEventPressure:
        return (int64_t)(event->p.mousePressure * 255.0);
    case kCGMouseEventButtonNumber:
        return (int64_t)event->p.mouseButton;
    case kCGMouseEventDeltaX:
    case kCGEventUnacceleratedPointerMovementX:
        return event->p.deltaX;
    case kCGMouseEventDeltaY:
    case kCGEventUnacceleratedPointerMovementY:
        return event->p.deltaY;
    case kCGMouseEventSubtype:
        return event->p.mouseSubtype;
    case kCGKeyboardEventAutorepeat:
        return event->p.keyAutorepeat ? 1 : 0;
    case kCGKeyboardEventKeycode:
        return (int64_t)event->p.virtualKey;
    case kCGKeyboardEventKeyboardType:
        return (int64_t)event->p.keyboardType;
    case kCGScrollWheelEventDeltaAxis1:
    case kCGScrollWheelEventRawDeltaAxis1:
    case kCGScrollWheelEventAcceleratedDeltaAxis1:
        return event->p.scrollDeltaAxis1;
    case kCGScrollWheelEventDeltaAxis2:
    case kCGScrollWheelEventRawDeltaAxis2:
    case kCGScrollWheelEventAcceleratedDeltaAxis2:
        return event->p.scrollDeltaAxis2;
    case kCGScrollWheelEventDeltaAxis3:
        return event->p.scrollDeltaAxis3;
    case kCGScrollWheelEventFixedPtDeltaAxis1:
        return (int64_t)(event->p.scrollFixedDeltaAxis1 * 65536.0);
    case kCGScrollWheelEventFixedPtDeltaAxis2:
        return (int64_t)(event->p.scrollFixedDeltaAxis2 * 65536.0);
    case kCGScrollWheelEventFixedPtDeltaAxis3:
        return (int64_t)(event->p.scrollFixedDeltaAxis3 * 65536.0);
    case kCGScrollWheelEventPointDeltaAxis1:
        return event->p.scrollPointDeltaAxis1;
    case kCGScrollWheelEventPointDeltaAxis2:
        return event->p.scrollPointDeltaAxis2;
    case kCGScrollWheelEventPointDeltaAxis3:
        return event->p.scrollPointDeltaAxis3;
    case kCGScrollWheelEventIsContinuous:
        return event->p.scrollIsContinuous;
    case kCGScrollWheelEventScrollPhase:
        return event->p.scrollPhase;
    case kCGScrollWheelEventMomentumPhase:
        return event->p.scrollMomentumPhase;
    case kCGEventTargetUnixProcessID:
        return event->p.targetPid;
    case kCGEventSourceUnixProcessID:
        return event->p.sourcePid;
    case kCGEventSourceUserData:
        return event->p.sourceUserData;
    case kCGEventSourceUserID:
        return event->p.sourceUid;
    case kCGEventSourceGroupID:
        return event->p.sourceGid;
    case kCGEventSourceStateID:
        return (event->source != NULL) ? (int64_t)event->source->stateID : (int64_t)kCGEventSourceStatePrivate;
    default:
        return 0;
    }
}

void CGEventSetIntegerValueField(CGEventRef event, CGEventField field, int64_t value) {
    if (event == NULL)
        return;
    switch (field) {
    case kCGMouseEventNumber:
        event->p.mouseNumber = value;
        break;
    case kCGMouseEventClickState:
        event->p.clickState = value;
        break;
    case kCGMouseEventPressure:
        event->p.mousePressure = (double)value / 255.0;
        break;
    case kCGMouseEventButtonNumber:
        event->p.mouseButton = (CGMouseButton)value;
        break;
    case kCGMouseEventDeltaX:
    case kCGEventUnacceleratedPointerMovementX:
        event->p.deltaX = value;
        break;
    case kCGMouseEventDeltaY:
    case kCGEventUnacceleratedPointerMovementY:
        event->p.deltaY = value;
        break;
    case kCGMouseEventSubtype:
        event->p.mouseSubtype = value;
        break;
    case kCGKeyboardEventAutorepeat:
        event->p.keyAutorepeat = (value != 0) ? 1 : 0;
        break;
    case kCGKeyboardEventKeycode:
        event->p.virtualKey = (CGKeyCode)value;
        break;
    case kCGKeyboardEventKeyboardType:
        event->p.keyboardType = (CGEventSourceKeyboardType)value;
        break;
    case kCGScrollWheelEventDeltaAxis1:
    case kCGScrollWheelEventRawDeltaAxis1:
    case kCGScrollWheelEventAcceleratedDeltaAxis1:
        event->p.scrollDeltaAxis1 = value;
        break;
    case kCGScrollWheelEventDeltaAxis2:
    case kCGScrollWheelEventRawDeltaAxis2:
    case kCGScrollWheelEventAcceleratedDeltaAxis2:
        event->p.scrollDeltaAxis2 = value;
        break;
    case kCGScrollWheelEventDeltaAxis3:
        event->p.scrollDeltaAxis3 = value;
        break;
    case kCGScrollWheelEventFixedPtDeltaAxis1:
        event->p.scrollFixedDeltaAxis1 = (double)value / 65536.0;
        break;
    case kCGScrollWheelEventFixedPtDeltaAxis2:
        event->p.scrollFixedDeltaAxis2 = (double)value / 65536.0;
        break;
    case kCGScrollWheelEventFixedPtDeltaAxis3:
        event->p.scrollFixedDeltaAxis3 = (double)value / 65536.0;
        break;
    case kCGScrollWheelEventPointDeltaAxis1:
        event->p.scrollPointDeltaAxis1 = value;
        break;
    case kCGScrollWheelEventPointDeltaAxis2:
        event->p.scrollPointDeltaAxis2 = value;
        break;
    case kCGScrollWheelEventPointDeltaAxis3:
        event->p.scrollPointDeltaAxis3 = value;
        break;
    case kCGScrollWheelEventIsContinuous:
        event->p.scrollIsContinuous = (value != 0) ? 1 : 0;
        break;
    case kCGScrollWheelEventScrollPhase:
        event->p.scrollPhase = value;
        break;
    case kCGScrollWheelEventMomentumPhase:
        event->p.scrollMomentumPhase = value;
        break;
    case kCGEventTargetUnixProcessID:
        event->p.targetPid = value;
        break;
    case kCGEventSourceUnixProcessID:
        event->p.sourcePid = value;
        break;
    case kCGEventSourceUserData:
        event->p.sourceUserData = value;
        break;
    case kCGEventSourceUserID:
        event->p.sourceUid = value;
        break;
    case kCGEventSourceGroupID:
        event->p.sourceGid = value;
        break;
    default:
        break;
    }
}

double CGEventGetDoubleValueField(CGEventRef event, CGEventField field) {
    if (event == NULL)
        return 0.0;
    switch (field) {
    case kCGMouseEventPressure:
        return event->p.mousePressure;
    case kCGScrollWheelEventFixedPtDeltaAxis1:
        return event->p.scrollFixedDeltaAxis1;
    case kCGScrollWheelEventFixedPtDeltaAxis2:
        return event->p.scrollFixedDeltaAxis2;
    case kCGScrollWheelEventFixedPtDeltaAxis3:
        return event->p.scrollFixedDeltaAxis3;
    default:
        return (double)CGEventGetIntegerValueField(event, field);
    }
}

void CGEventSetDoubleValueField(CGEventRef event, CGEventField field, double value) {
    if (event == NULL)
        return;
    switch (field) {
    case kCGMouseEventPressure:
        event->p.mousePressure = value;
        break;
    case kCGScrollWheelEventFixedPtDeltaAxis1:
        event->p.scrollFixedDeltaAxis1 = value;
        break;
    case kCGScrollWheelEventFixedPtDeltaAxis2:
        event->p.scrollFixedDeltaAxis2 = value;
        break;
    case kCGScrollWheelEventFixedPtDeltaAxis3:
        event->p.scrollFixedDeltaAxis3 = value;
        break;
    default:
        CGEventSetIntegerValueField(event, field, (int64_t)value);
        break;
    }
}

/* ------------------------------------------------------------------ */
/* Event Source State & Tap Registry                                   */
/* ------------------------------------------------------------------ */

#define CGEVENT_MAX_TRACKED_TYPES 32
#define CGEVENT_MAX_TRACKED_KEYS  256

typedef struct __CGEventSourceState {
    uint32_t buttonMask;
    uint8_t keyDown[CGEVENT_MAX_TRACKED_KEYS];
    CGEventFlags flags;
    uint32_t eventCount[CGEVENT_MAX_TRACKED_TYPES];
    uint64_t lastEventHost[CGEVENT_MAX_TRACKED_TYPES];
    uint32_t anyEventCount;
    uint64_t anyLastEventHost;
} CGEventSourceStateData;

static pthread_mutex_t g_state_lock = PTHREAD_MUTEX_INITIALIZER;
static CGEventSourceStateData g_hid_state;
static CGEventSourceStateData g_combined_state;
static CGEventSourceStateData g_private_state;

static mach_timebase_info_data_t g_cg_timebase = { 0, 0 };
static uint64_t g_cg_start_host = 0;
static pthread_once_t g_cg_time_once = PTHREAD_ONCE_INIT;

static void __CGEventTimeInit(void) {
    if (mach_timebase_info(&g_cg_timebase) != KERN_SUCCESS ||
        g_cg_timebase.numer == 0 || g_cg_timebase.denom == 0) {
        g_cg_timebase.numer = 1;
        g_cg_timebase.denom = 1;
    }
    g_cg_start_host = mach_absolute_time();
}

static uint64_t __CGEventHostToNanos(uint64_t deltaHost) {
    pthread_once(&g_cg_time_once, __CGEventTimeInit);
    return (uint64_t)(((__uint128_t)deltaHost * g_cg_timebase.numer) /
        g_cg_timebase.denom);
}

static CGEventSourceStateData *__CGEventStateForIDLocked(CGEventSourceStateID stateID) {
    switch (stateID) {
    case kCGEventSourceStateHIDSystemState:
        return &g_hid_state;
    case kCGEventSourceStatePrivate:
        return &g_private_state;
    case kCGEventSourceStateCombinedSessionState:
    default:
        return &g_combined_state;
    }
}

static void __CGEventUpdateSingleStateLocked(CGEventSourceStateData *st, CGEventRef event, uint64_t nowHost) {
    CGEventType type = event->p.type;
    if ((uint32_t)type < CGEVENT_MAX_TRACKED_TYPES) {
        st->eventCount[type]++;
        st->lastEventHost[type] = nowHost;
    }
    st->anyEventCount++;
    st->anyLastEventHost = nowHost;

    switch (type) {
    case kCGEventLeftMouseDown:
        st->buttonMask |= (1u << kCGMouseButtonLeft);
        break;
    case kCGEventLeftMouseUp:
        st->buttonMask &= ~(1u << kCGMouseButtonLeft);
        break;
    case kCGEventRightMouseDown:
        st->buttonMask |= (1u << kCGMouseButtonRight);
        break;
    case kCGEventRightMouseUp:
        st->buttonMask &= ~(1u << kCGMouseButtonRight);
        break;
    case kCGEventOtherMouseDown:
        if (event->p.mouseButton < 32)
            st->buttonMask |= (1u << event->p.mouseButton);
        break;
    case kCGEventOtherMouseUp:
        if (event->p.mouseButton < 32)
            st->buttonMask &= ~(1u << event->p.mouseButton);
        break;
    case kCGEventKeyDown:
        if (event->p.virtualKey < CGEVENT_MAX_TRACKED_KEYS)
            st->keyDown[event->p.virtualKey] = 1;
        break;
    case kCGEventKeyUp:
        if (event->p.virtualKey < CGEVENT_MAX_TRACKED_KEYS)
            st->keyDown[event->p.virtualKey] = 0;
        break;
    case kCGEventFlagsChanged:
        st->flags = event->p.flags;
        break;
    default:
        break;
    }
}

static void __CGEventRecordPostedEvent(CGEventRef event) {
    if (event == NULL)
        return;
    pthread_once(&g_cg_time_once, __CGEventTimeInit);
    uint64_t nowHost = mach_absolute_time();

    pthread_mutex_lock(&g_state_lock);
    if (event->source != NULL) {
        CGEventSourceStateID sid = event->source->stateID;
        __CGEventUpdateSingleStateLocked(__CGEventStateForIDLocked(sid), event, nowHost);
        if (sid != kCGEventSourceStateCombinedSessionState)
            __CGEventUpdateSingleStateLocked(&g_combined_state, event, nowHost);
    } else {
        __CGEventUpdateSingleStateLocked(&g_hid_state, event, nowHost);
        __CGEventUpdateSingleStateLocked(&g_combined_state, event, nowHost);
    }
    if (event->p.type == kCGEventFlagsChanged)
        CGEventSourceCurrentFlags = event->p.flags;
    pthread_mutex_unlock(&g_state_lock);
}

struct __CGEventTapProxy {
    uint32_t afterTapID;
    CGEventTapLocation tapPoint;
};

typedef struct __CGEventTapEntry {
    uint32_t refCount;
    uint32_t tapID;
    CGEventTapLocation tapPoint;
    CGEventTapPlacement placement;
    CGEventTapOptions options;
    CGEventMask eventsOfInterest;
    CGEventTapCallBack callback;
    void *userInfo;
    pid_t processBeingTapped;
    pid_t tappingProcess;
    bool enabled;
    bool alive;
    bool inList;
    CFMachPortRef machPort;
    uint64_t callCount;
    uint64_t totalNanos;
    uint64_t minNanos;
    uint64_t maxNanos;
} CGEventTapEntry;

static pthread_mutex_t g_tap_lock = PTHREAD_MUTEX_INITIALIZER;
static CGEventTapEntry **g_taps = NULL;
static size_t g_tap_count = 0;
static size_t g_tap_cap = 0;
static uint32_t g_next_tap_id = 1;

static void __CGEventTapReleaseEntryLocked(CGEventTapEntry *entry) {
    if (entry->refCount > 0)
        entry->refCount--;
    if (entry->refCount == 0)
        free(entry);
}

static const void *__CGEventTapContextRetain(const void *info) {
    CGEventTapEntry *entry = (CGEventTapEntry *)info;
    if (entry != NULL) {
        pthread_mutex_lock(&g_tap_lock);
        entry->refCount++;
        pthread_mutex_unlock(&g_tap_lock);
    }
    return info;
}

static void __CGEventTapContextRelease(const void *info) {
    CGEventTapEntry *entry = (CGEventTapEntry *)info;
    if (entry == NULL)
        return;

    pthread_mutex_lock(&g_tap_lock);
    entry->alive = false;
    entry->enabled = false;
    entry->machPort = NULL;
    if (entry->inList) {
        entry->inList = false;
        for (size_t i = 0; i < g_tap_count; i++) {
            if (g_taps[i] == entry) {
                memmove(&g_taps[i], &g_taps[i + 1],
                    (g_tap_count - i - 1) * sizeof(CGEventTapEntry *));
                g_tap_count--;
                break;
            }
        }
        /* Drop the list's reference */
        if (entry->refCount > 1)
            entry->refCount--;
    }
    __CGEventTapReleaseEntryLocked(entry);
    pthread_mutex_unlock(&g_tap_lock);
}

static void __CGEventTapMachPortCallout(CFMachPortRef port, void *msg, CFIndex size, void *info) {
    (void)port;
    (void)msg;
    (void)size;
    (void)info;
}

static CGEventTapEntry *__CGEventTapLookupLocked(CFMachPortRef tap) {
    if (tap == NULL)
        return NULL;
    for (size_t i = 0; i < g_tap_count; i++) {
        if (g_taps[i]->machPort == tap && g_taps[i]->alive)
            return g_taps[i];
    }
    return NULL;
}

static bool __CGEventTapMatchesType(CGEventMask mask, CGEventType type) {
    if (mask == kCGEventMaskForAllEvents)
        return true;
    uint32_t t = (uint32_t)type;
    if (t < 64)
        return (mask & ((CGEventMask)1 << t)) != 0;
    return false;
}

static CFMachPortRef __CGEventTapCreateInternal(CGEventTapLocation tap,
    CGEventTapPlacement place, CGEventTapOptions options,
    CGEventMask eventsOfInterest, CGEventTapCallBack callback,
    void *userInfo, pid_t processBeingTapped) {
    if (callback == NULL)
        return NULL;

    CGEventTapEntry *entry = (CGEventTapEntry *)calloc(1, sizeof(CGEventTapEntry));
    if (entry == NULL)
        return NULL;

    entry->refCount = 1; /* list reference */
    entry->tapPoint = tap;
    entry->placement = place;
    entry->options = options;
    entry->eventsOfInterest = eventsOfInterest;
    entry->callback = callback;
    entry->userInfo = userInfo;
    entry->processBeingTapped = processBeingTapped;
    entry->tappingProcess = getpid();
    entry->enabled = true;
    entry->alive = true;

    CFMachPortContext ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.version = 0;
    ctx.info = entry;
    ctx.retain = __CGEventTapContextRetain;
    ctx.release = __CGEventTapContextRelease;

    Boolean shouldFreeInfo = false;
    CFMachPortRef port = CFMachPortCreate(kCFAllocatorDefault,
        __CGEventTapMachPortCallout, &ctx, &shouldFreeInfo);
    if (port == NULL) {
        free(entry);
        return NULL;
    }

    pthread_mutex_lock(&g_tap_lock);
    if (g_tap_count == g_tap_cap) {
        size_t newCap = (g_tap_cap == 0) ? 8 : g_tap_cap * 2;
        CGEventTapEntry **next = (CGEventTapEntry **)realloc(g_taps,
            newCap * sizeof(CGEventTapEntry *));
        if (next == NULL) {
            pthread_mutex_unlock(&g_tap_lock);
            CFMachPortInvalidate(port);
            CFRelease(port);
            return NULL;
        }
        g_taps = next;
        g_tap_cap = newCap;
    }

    entry->tapID = g_next_tap_id++;
    entry->machPort = port;
    entry->inList = true;

    if (place == kCGHeadInsertEventTap && g_tap_count > 0) {
        size_t insertIdx = 0;
        while (insertIdx < g_tap_count && g_taps[insertIdx]->tapPoint < tap)
            insertIdx++;
        memmove(&g_taps[insertIdx + 1], &g_taps[insertIdx],
            (g_tap_count - insertIdx) * sizeof(CGEventTapEntry *));
        g_taps[insertIdx] = entry;
    } else {
        size_t insertIdx = g_tap_count;
        while (insertIdx > 0 && g_taps[insertIdx - 1]->tapPoint > tap)
            insertIdx--;
        if (insertIdx < g_tap_count) {
            memmove(&g_taps[insertIdx + 1], &g_taps[insertIdx],
                (g_tap_count - insertIdx) * sizeof(CGEventTapEntry *));
        }
        g_taps[insertIdx] = entry;
    }
    g_tap_count++;
    pthread_mutex_unlock(&g_tap_lock);

    return port;
}

static void __CGEventDispatchToTaps(CGEventTapLocation minTapPoint,
    uint32_t afterTapID, CGEventRef event) {
    if (event == NULL)
        return;

    CGEventTapEntry **snapshot = NULL;
    size_t snapCount = 0;
    bool pastAfterID = (afterTapID == 0);

    pthread_mutex_lock(&g_tap_lock);
    if (g_tap_count > 0) {
        snapshot = (CGEventTapEntry **)malloc(g_tap_count * sizeof(CGEventTapEntry *));
        if (snapshot != NULL) {
            for (size_t i = 0; i < g_tap_count; i++) {
                CGEventTapEntry *e = g_taps[i];
                if (!pastAfterID) {
                    if (e->tapID == afterTapID)
                        pastAfterID = true;
                    continue;
                }
                if (e->alive && e->enabled && e->tapPoint >= minTapPoint) {
                    e->refCount++;
                    snapshot[snapCount++] = e;
                }
            }
        }
    }
    pthread_mutex_unlock(&g_tap_lock);

    CGEventRef current = event;
    for (size_t i = 0; i < snapCount && current != NULL; i++) {
        CGEventTapEntry *e = snapshot[i];
        CGEventType type = CGEventGetType(current);
        bool runTap = false;

        pthread_mutex_lock(&g_tap_lock);
        runTap = (e->alive && e->enabled && __CGEventTapMatchesType(e->eventsOfInterest, type));
        pthread_mutex_unlock(&g_tap_lock);

        if (runTap && e->callback != NULL) {
            struct __CGEventTapProxy proxy;
            proxy.afterTapID = e->tapID;
            proxy.tapPoint = e->tapPoint;

            uint64_t t0 = mach_absolute_time();
            CGEventRef ret = e->callback(&proxy, type, current, e->userInfo);
            uint64_t dtNanos = __CGEventHostToNanos(mach_absolute_time() - t0);

            pthread_mutex_lock(&g_tap_lock);
            e->callCount++;
            e->totalNanos += dtNanos;
            if (e->callCount == 1 || dtNanos < e->minNanos)
                e->minNanos = dtNanos;
            if (dtNanos > e->maxNanos)
                e->maxNanos = dtNanos;
            pthread_mutex_unlock(&g_tap_lock);

            if (e->options == kCGEventTapOptionDefault) {
                if (ret == NULL) {
                    if (current != event)
                        CFRelease(current);
                    current = NULL;
                } else if (ret != current) {
                    if (current != event)
                        CFRelease(current);
                    current = ret;
                }
            }
        }
    }

    if (current != NULL && current != event)
        CFRelease(current);

    if (snapshot != NULL) {
        pthread_mutex_lock(&g_tap_lock);
        for (size_t i = 0; i < snapCount; i++)
            __CGEventTapReleaseEntryLocked(snapshot[i]);
        pthread_mutex_unlock(&g_tap_lock);
        free(snapshot);
    }
}

CFMachPortRef CGEventTapCreate(CGEventTapLocation tap, CGEventTapPlacement place,
    CGEventTapOptions options, CGEventMask eventsOfInterest,
    CGEventTapCallBack callback, void *userInfo) {
    return __CGEventTapCreateInternal(tap, place, options, eventsOfInterest,
        callback, userInfo, 0);
}

CFMachPortRef CGEventTapCreateForPSN(void *processSerialNumber, CGEventTapPlacement place,
    CGEventTapOptions options, CGEventMask eventsOfInterest,
    CGEventTapCallBack callback, void *userInfo) {
    (void)processSerialNumber;
    return __CGEventTapCreateInternal(kCGSessionEventTap, place, options,
        eventsOfInterest, callback, userInfo, getpid());
}

void CGEventTapEnable(CFMachPortRef tap, bool enable) {
    if (tap == NULL)
        return;
    pthread_mutex_lock(&g_tap_lock);
    CGEventTapEntry *entry = __CGEventTapLookupLocked(tap);
    if (entry != NULL)
        entry->enabled = enable;
    pthread_mutex_unlock(&g_tap_lock);
}

bool CGEventTapIsEnabled(CFMachPortRef tap) {
    if (tap == NULL)
        return false;
    pthread_mutex_lock(&g_tap_lock);
    CGEventTapEntry *entry = __CGEventTapLookupLocked(tap);
    bool enabled = (entry != NULL && entry->enabled);
    pthread_mutex_unlock(&g_tap_lock);
    return enabled;
}

void CGEventTapPostEvent(CGEventTapProxy proxy, CGEventRef event) {
    if (event == NULL)
        return;
    __CGEventRecordPostedEvent(event);
    if (proxy != NULL) {
        __CGEventDispatchToTaps(proxy->tapPoint, proxy->afterTapID, event);
    } else {
        __CGEventDispatchToTaps(kCGHIDEventTap, 0, event);
    }
}

void CGEventPost(CGEventTapLocation tap, CGEventRef event) {
    if (event == NULL)
        return;
    __CGEventRecordPostedEvent(event);
    __CGEventDispatchToTaps(tap, 0, event);
}

void CGEventPostToPSN(void *processSerialNumber, CGEventRef event) {
    (void)processSerialNumber;
    CGEventPost(kCGSessionEventTap, event);
}

CGError CGGetEventTapList(uint32_t maxNumberOfTaps, CGEventTapInformation *tapList,
    uint32_t *eventTapCount) {
    pthread_mutex_lock(&g_tap_lock);
    uint32_t total = (uint32_t)g_tap_count;
    if (tapList == NULL) {
        if (eventTapCount != NULL)
            *eventTapCount = total;
        pthread_mutex_unlock(&g_tap_lock);
        return kCGErrorSuccess;
    }

    uint32_t toCopy = (total < maxNumberOfTaps) ? total : maxNumberOfTaps;
    for (uint32_t i = 0; i < toCopy; i++) {
        CGEventTapEntry *e = g_taps[i];
        tapList[i].enabled = e->enabled;
        tapList[i].eventTapID = e->tapID;
        tapList[i].eventsOfInterest = e->eventsOfInterest;
        tapList[i].options = e->options;
        tapList[i].processBeingTapped = e->processBeingTapped;
        tapList[i].tapPoint = e->tapPoint;
        tapList[i].tappingProcess = e->tappingProcess;
        if (e->callCount > 0) {
            tapList[i].avgUsecLatency = (float)((double)e->totalNanos / (double)e->callCount / 1000.0);
            tapList[i].minUsecLatency = (float)((double)e->minNanos / 1000.0);
            tapList[i].maxUsecLatency = (float)((double)e->maxNanos / 1000.0);
        } else {
            tapList[i].avgUsecLatency = 0.0f;
            tapList[i].minUsecLatency = 0.0f;
            tapList[i].maxUsecLatency = 0.0f;
        }
    }
    if (eventTapCount != NULL)
        *eventTapCount = toCopy;
    pthread_mutex_unlock(&g_tap_lock);
    return kCGErrorSuccess;
}

CFTypeID CGEventSourceGetTypeID(void) {
    pthread_once(&__CGEventSourceTypeOnce, __CGEventSourceRegisterType);
    return __kCGEventSourceTypeID;
}

CGEventSourceRef CGEventSourceCreate(CGEventSourceStateID stateID) {
    CFTypeID typeID = CGEventSourceGetTypeID();
    CFIndex extra = (CFIndex)(sizeof(struct __CGEventSource) - sizeof(CFRuntimeBase));
    struct __CGEventSource *src = (struct __CGEventSource *)_CFRuntimeCreateInstance(
        kCFAllocatorDefault, typeID, extra, NULL);
    if (src == NULL)
        return NULL;
    memset(&src->stateID, 0, (size_t)extra);
    src->stateID = stateID;
    src->keyboardType = 40; /* ANSI keyboard */
    src->pixelsPerLine = 10.0;
    src->suppressionInterval = 0.25;
    for (uint32_t i = 0; i < kCGNumberOfEventSuppressionStates; i++) {
        src->filterMask[i] = kCGEventFilterMaskPermitLocalMouseEvents |
                             kCGEventFilterMaskPermitLocalKeyboardEvents |
                             kCGEventFilterMaskPermitSystemDefinedEvents;
    }
    return src;
}

CGEventSourceKeyboardType CGEventSourceGetKeyboardType(CGEventSourceRef source) {
    return (source != NULL) ? source->keyboardType : 40;
}

void CGEventSourceSetKeyboardType(CGEventSourceRef source, CGEventSourceKeyboardType keyboardType) {
    if (source != NULL)
        source->keyboardType = keyboardType;
}

CGEventSourceStateID CGEventSourceGetSourceStateID(CGEventSourceRef source) {
    return (source != NULL) ? source->stateID : kCGEventSourceStatePrivate;
}

bool CGEventSourceButtonState(CGEventSourceStateID stateID, CGMouseButton button) {
    if ((uint32_t)button >= 32)
        return false;
    pthread_mutex_lock(&g_state_lock);
    CGEventSourceStateData *st = __CGEventStateForIDLocked(stateID);
    bool down = (st->buttonMask & (1u << (uint32_t)button)) != 0;
    pthread_mutex_unlock(&g_state_lock);
    return down;
}

bool CGEventSourceKeyState(CGEventSourceStateID stateID, CGKeyCode key) {
    if (key >= CGEVENT_MAX_TRACKED_KEYS)
        return false;
    pthread_mutex_lock(&g_state_lock);
    CGEventSourceStateData *st = __CGEventStateForIDLocked(stateID);
    bool down = (st->keyDown[key] != 0);
    pthread_mutex_unlock(&g_state_lock);
    return down;
}

void RavynCGEventSourceSetCurrentFlags(CGEventFlags flags) {
    pthread_mutex_lock(&g_state_lock);
    CGEventSourceCurrentFlags = flags;
    g_combined_state.flags = flags;
    g_hid_state.flags = flags;
    pthread_mutex_unlock(&g_state_lock);
}

CGEventFlags CGEventSourceFlagsState(CGEventSourceStateID stateID) {
    pthread_mutex_lock(&g_state_lock);
    CGEventFlags flags = __CGEventStateForIDLocked(stateID)->flags;
    if (flags == 0)
        flags = CGEventSourceCurrentFlags;
    pthread_mutex_unlock(&g_state_lock);
    return flags;
}

CFTimeInterval CGEventSourceSecondsSinceLastEventType(CGEventSourceStateID stateID, CGEventType eventType) {
    pthread_once(&g_cg_time_once, __CGEventTimeInit);
    uint64_t nowHost = mach_absolute_time();

    pthread_mutex_lock(&g_state_lock);
    CGEventSourceStateData *st = __CGEventStateForIDLocked(stateID);
    uint64_t lastHost = 0;
    if (eventType == kCGAnyInputEventType) {
        lastHost = st->anyLastEventHost;
    } else if ((uint32_t)eventType < CGEVENT_MAX_TRACKED_TYPES) {
        lastHost = st->lastEventHost[eventType];
    }
    pthread_mutex_unlock(&g_state_lock);

    uint64_t baseHost = (lastHost != 0) ? lastHost : g_cg_start_host;
    if (nowHost <= baseHost)
        return 0.0;
    return (CFTimeInterval)__CGEventHostToNanos(nowHost - baseHost) / 1000000000.0;
}

uint32_t CGEventSourceCounterForEventType(CGEventSourceStateID stateID, CGEventType eventType) {
    pthread_mutex_lock(&g_state_lock);
    CGEventSourceStateData *st = __CGEventStateForIDLocked(stateID);
    uint32_t count = 0;
    if (eventType == kCGAnyInputEventType) {
        count = st->anyEventCount;
    } else if ((uint32_t)eventType < CGEVENT_MAX_TRACKED_TYPES) {
        count = st->eventCount[eventType];
    }
    pthread_mutex_unlock(&g_state_lock);
    return count;
}

int64_t CGEventSourceGetUserData(CGEventSourceRef source) {
    return (source != NULL) ? source->userData : 0;
}

void CGEventSourceSetUserData(CGEventSourceRef source, int64_t userData) {
    if (source != NULL)
        source->userData = userData;
}

CGEventFilterMask CGEventSourceGetLocalEventsFilterDuringSuppressionState(
    CGEventSourceRef source, CGEventSuppressionState state) {
    if (source == NULL || state >= kCGNumberOfEventSuppressionStates)
        return 0;
    return source->filterMask[state];
}

void CGEventSourceSetLocalEventsFilterDuringSuppressionState(
    CGEventSourceRef source, CGEventFilterMask filter, CGEventSuppressionState state) {
    if (source != NULL && state < kCGNumberOfEventSuppressionStates)
        source->filterMask[state] = filter;
}

CFTimeInterval CGEventSourceGetLocalEventsSuppressionInterval(CGEventSourceRef source) {
    return (source != NULL) ? source->suppressionInterval : 0.25;
}

void CGEventSourceSetLocalEventsSuppressionInterval(CGEventSourceRef source, CFTimeInterval seconds) {
    if (source != NULL)
        source->suppressionInterval = seconds;
}

double CGEventSourceGetPixelsPerLine(CGEventSourceRef source) {
    return (source != NULL && source->pixelsPerLine > 0.0) ? source->pixelsPerLine : 10.0;
}

void CGEventSourceSetPixelsPerLine(CGEventSourceRef source, double pixelsPerLine) {
    if (source != NULL && pixelsPerLine > 0.0)
        source->pixelsPerLine = pixelsPerLine;
}
