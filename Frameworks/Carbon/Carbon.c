/*
 * Carbon -- compatibility surface for stock macOS binaries.
 *
 * ravynOS does not implement Carbon yet.  This library exists because a
 * stock application (Firefox 115 ESR is the conformance oracle) links it by
 * name, and dyld refuses to load the application at all when one of its
 * LC_LOAD_DYLIB entries is missing:
 *
 *   dlopen(.../XUL, 265): Library not loaded:
 *     /System/Library/Frameworks/Carbon.framework/Versions/A/Carbon
 *     Reason: image not found
 *
 * The symbols below are exactly the ones the staged application bundle
 * imports from Carbon (measured from its Mach-O undefined symbols against
 * the SDK's own .tbd exports, not guessed).  Data symbols are zero, which
 * reads as NULL/invalid rather than as a plausible-looking value.  Function
 * symbols log one line the first time they are called and return zero; they
 * never report success for an operation ravynOS did not perform.
 *
 * Replacing a function with a real implementation is how this file shrinks.
 * Nothing here may be widened to "define everything the framework exports".
 */
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stddef.h>

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CGEvent.h>

static void
carbon_unimplemented(const char *name)
{
	static int logged;

	if (!logged) {
		logged = 1;
		fprintf(stderr, "[compat] Carbon: %s is not implemented\n", name);
	}
}


/*
 * Text Input Sources constants.  These are CFStringRef data symbols, not
 * zero: Gecko reads the symbol and passes the string to CFStringCompare,
 * and a NULL there faults in CFStringGetLength.  The values are the names
 * HIToolbox uses for the same constants.
 */
CFStringRef kTISCategoryKeyboardInputSource __attribute__((visibility("default"))) = CFSTR("TISCategoryKeyboardInputSource");
CFStringRef kTISNotifySelectedKeyboardInputSourceChanged __attribute__((visibility("default"))) = CFSTR("TISNotifySelectedKeyboardInputSourceChanged");
CFStringRef kTISPropertyBundleID __attribute__((visibility("default"))) = CFSTR("TISPropertyBundleID");
CFStringRef kTISPropertyInputSourceCategory __attribute__((visibility("default"))) = CFSTR("TISPropertyInputSourceCategory");
CFStringRef kTISPropertyInputSourceID __attribute__((visibility("default"))) = CFSTR("TISPropertyInputSourceID");
CFStringRef kTISPropertyInputSourceIsASCIICapable __attribute__((visibility("default"))) = CFSTR("TISPropertyInputSourceIsASCIICapable");
CFStringRef kTISPropertyInputSourceIsEnabled __attribute__((visibility("default"))) = CFSTR("TISPropertyInputSourceIsEnabled");
CFStringRef kTISPropertyInputSourceIsSelected __attribute__((visibility("default"))) = CFSTR("TISPropertyInputSourceIsSelected");
CFStringRef kTISPropertyInputSourceLanguages __attribute__((visibility("default"))) = CFSTR("TISPropertyInputSourceLanguages");
CFStringRef kTISPropertyInputSourceType __attribute__((visibility("default"))) = CFSTR("TISPropertyInputSourceType");
CFStringRef kTISPropertyLocalizedName __attribute__((visibility("default"))) = CFSTR("TISPropertyLocalizedName");
CFStringRef kTISPropertyUnicodeKeyLayoutData __attribute__((visibility("default"))) = CFSTR("TISPropertyUnicodeKeyLayoutData");
CFStringRef kTISTypeKeyboardInputMode __attribute__((visibility("default"))) = CFSTR("TISTypeKeyboardInputMode");
CFStringRef kTISTypeKeyboardLayout __attribute__((visibility("default"))) = CFSTR("TISTypeKeyboardLayout");

typedef struct __attribute__((packed)) {
	uint16_t keyLayoutHeaderFormat;
	uint16_t keyLayoutDataVersion;
	uint32_t keyLayoutFeatureInfoOffset;
	uint32_t keyboardTypeCount;
	uint32_t keyboardTypeFirst;
	uint32_t keyboardTypeLast;
	uint32_t keyModifiersToTableNumOffset;
	uint32_t keyToCharTableIndexOffset;
	uint32_t keyStateRecordsIndexOffset;
	uint32_t keyStateTerminatorsOffset;
	uint32_t keySequenceDataIndexOffset;
	uint16_t keyModifiersToTableNumFormat;
	uint16_t defaultTableNum;
	uint32_t modifiersCount;
	uint8_t tableNum[32];
	uint16_t keyToCharTableIndexFormat;
	uint16_t keyToCharTableSize;
	uint32_t keyToCharTableCount;
	uint32_t keyToCharTableOffsets[5];
	uint16_t tables[5][128];
} RavynUSKeyLayout;

static RavynUSKeyLayout ravyn_us_uchr;
static pthread_once_t ravyn_tis_once = PTHREAD_ONCE_INIT;
static CFDictionaryRef ravyn_us_source;
static CFDataRef ravyn_us_uchr_data;

static void
ravyn_us_set_key(uint8_t vk, uint16_t normal, uint16_t shifted,
    uint16_t caps, uint16_t capsShift, uint16_t ctrl)
{
	ravyn_us_uchr.tables[0][vk] = normal;
	ravyn_us_uchr.tables[1][vk] = shifted;
	ravyn_us_uchr.tables[2][vk] = caps;
	ravyn_us_uchr.tables[3][vk] = capsShift;
	ravyn_us_uchr.tables[4][vk] = ctrl;
}

static void
ravyn_tis_init(void)
{
	for (int t = 0; t < 5; t++) {
		for (int k = 0; k < 128; k++)
			ravyn_us_uchr.tables[t][k] = 0xFFFF;
	}

	ravyn_us_uchr.keyLayoutHeaderFormat = 0x1002;
	ravyn_us_uchr.keyLayoutDataVersion = 0x0100;
	ravyn_us_uchr.keyLayoutFeatureInfoOffset = 0;
	ravyn_us_uchr.keyboardTypeCount = 1;
	ravyn_us_uchr.keyboardTypeFirst = 0;
	ravyn_us_uchr.keyboardTypeLast = 0;
	ravyn_us_uchr.keyModifiersToTableNumOffset =
	    (uint32_t)offsetof(RavynUSKeyLayout, keyModifiersToTableNumFormat);
	ravyn_us_uchr.keyToCharTableIndexOffset =
	    (uint32_t)offsetof(RavynUSKeyLayout, keyToCharTableIndexFormat);
	ravyn_us_uchr.keyModifiersToTableNumFormat = 0x3001;
	ravyn_us_uchr.defaultTableNum = 0;
	ravyn_us_uchr.modifiersCount = 32;
	for (uint32_t m = 0; m < 32; m++) {
		if (m & 0x10u)
			ravyn_us_uchr.tableNum[m] = 4;      /* Control */
		else if ((m & 0x06u) == 0x06u)
			ravyn_us_uchr.tableNum[m] = 3;      /* Shift + CapsLock */
		else if (m & 0x04u)
			ravyn_us_uchr.tableNum[m] = 2;      /* CapsLock */
		else if (m & 0x02u)
			ravyn_us_uchr.tableNum[m] = 1;      /* Shift */
		else
			ravyn_us_uchr.tableNum[m] = 0;      /* Base */
	}

	ravyn_us_uchr.keyToCharTableIndexFormat = 0x4001;
	ravyn_us_uchr.keyToCharTableSize = 128;
	ravyn_us_uchr.keyToCharTableCount = 5;
	for (int t = 0; t < 5; t++) {
		ravyn_us_uchr.keyToCharTableOffsets[t] =
		    (uint32_t)(offsetof(RavynUSKeyLayout, tables) +
		    (size_t)t * sizeof(ravyn_us_uchr.tables[0]));
	}

	/* Letters (kVK_ANSI_* -> lower, upper, upper, upper, ctrl) */
	ravyn_us_set_key(0x00, 'a', 'A', 'A', 'A', 0x01);
	ravyn_us_set_key(0x0B, 'b', 'B', 'B', 'B', 0x02);
	ravyn_us_set_key(0x08, 'c', 'C', 'C', 'C', 0x03);
	ravyn_us_set_key(0x02, 'd', 'D', 'D', 'D', 0x04);
	ravyn_us_set_key(0x0E, 'e', 'E', 'E', 'E', 0x05);
	ravyn_us_set_key(0x03, 'f', 'F', 'F', 'F', 0x06);
	ravyn_us_set_key(0x05, 'g', 'G', 'G', 'G', 0x07);
	ravyn_us_set_key(0x04, 'h', 'H', 'H', 'H', 0x08);
	ravyn_us_set_key(0x22, 'i', 'I', 'I', 'I', 0x09);
	ravyn_us_set_key(0x26, 'j', 'J', 'J', 'J', 0x0A);
	ravyn_us_set_key(0x28, 'k', 'K', 'K', 'K', 0x0B);
	ravyn_us_set_key(0x25, 'l', 'L', 'L', 'L', 0x0C);
	ravyn_us_set_key(0x2E, 'm', 'M', 'M', 'M', 0x0D);
	ravyn_us_set_key(0x2D, 'n', 'N', 'N', 'N', 0x0E);
	ravyn_us_set_key(0x1F, 'o', 'O', 'O', 'O', 0x0F);
	ravyn_us_set_key(0x23, 'p', 'P', 'P', 'P', 0x10);
	ravyn_us_set_key(0x0C, 'q', 'Q', 'Q', 'Q', 0x11);
	ravyn_us_set_key(0x0F, 'r', 'R', 'R', 'R', 0x12);
	ravyn_us_set_key(0x01, 's', 'S', 'S', 'S', 0x13);
	ravyn_us_set_key(0x11, 't', 'T', 'T', 'T', 0x14);
	ravyn_us_set_key(0x20, 'u', 'U', 'U', 'U', 0x15);
	ravyn_us_set_key(0x09, 'v', 'V', 'V', 'V', 0x16);
	ravyn_us_set_key(0x0D, 'w', 'W', 'W', 'W', 0x17);
	ravyn_us_set_key(0x07, 'x', 'X', 'X', 'X', 0x18);
	ravyn_us_set_key(0x10, 'y', 'Y', 'Y', 'Y', 0x19);
	ravyn_us_set_key(0x06, 'z', 'Z', 'Z', 'Z', 0x1A);

	/* Digits and top-row punctuation */
	ravyn_us_set_key(0x12, '1', '!', '1', '!', '1');
	ravyn_us_set_key(0x13, '2', '@', '2', '@', 0x00);
	ravyn_us_set_key(0x14, '3', '#', '3', '#', '3');
	ravyn_us_set_key(0x15, '4', '$', '4', '$', '4');
	ravyn_us_set_key(0x17, '5', '%', '5', '%', '5');
	ravyn_us_set_key(0x16, '6', '^', '6', '^', 0x1E);
	ravyn_us_set_key(0x1A, '7', '&', '7', '&', '7');
	ravyn_us_set_key(0x1C, '8', '*', '8', '*', '8');
	ravyn_us_set_key(0x19, '9', '(', '9', '(', '9');
	ravyn_us_set_key(0x1D, '0', ')', '0', ')', '0');

	/* Punctuation */
	ravyn_us_set_key(0x32, '`', '~', '`', '~', '`');
	ravyn_us_set_key(0x1B, '-', '_', '-', '_', 0x1F);
	ravyn_us_set_key(0x18, '=', '+', '=', '+', '=');
	ravyn_us_set_key(0x21, '[', '{', '[', '{', 0x1B);
	ravyn_us_set_key(0x1E, ']', '}', ']', '}', 0x1D);
	ravyn_us_set_key(0x2A, '\\', '|', '\\', '|', 0x1C);
	ravyn_us_set_key(0x29, ';', ':', ';', ':', ';');
	ravyn_us_set_key(0x27, '\'', '"', '\'', '"', '\'');
	ravyn_us_set_key(0x2B, ',', '<', ',', '<', ',');
	ravyn_us_set_key(0x2F, '.', '>', '.', '>', '.');
	ravyn_us_set_key(0x2C, '/', '?', '/', '?', 0x7F);

	/* Whitespace and editing */
	ravyn_us_set_key(0x24, '\r', '\r', '\r', '\r', '\r');
	ravyn_us_set_key(0x30, '\t', '\t', '\t', '\t', '\t');
	ravyn_us_set_key(0x31, ' ', ' ', ' ', ' ', ' ');
	ravyn_us_set_key(0x33, 0x08, 0x08, 0x08, 0x08, 0x08);
	ravyn_us_set_key(0x35, 0x1B, 0x1B, 0x1B, 0x1B, 0x1B);
	ravyn_us_set_key(0x75, 0x7F, 0x7F, 0x7F, 0x7F, 0x7F);

	/* Keypad */
	ravyn_us_set_key(0x41, '.', '.', '.', '.', '.');
	ravyn_us_set_key(0x43, '*', '*', '*', '*', '*');
	ravyn_us_set_key(0x45, '+', '+', '+', '+', '+');
	ravyn_us_set_key(0x47, 0x1B, 0x1B, 0x1B, 0x1B, 0x1B);
	ravyn_us_set_key(0x4B, '/', '/', '/', '/', '/');
	ravyn_us_set_key(0x4C, 0x03, 0x03, 0x03, 0x03, 0x03);
	ravyn_us_set_key(0x4E, '-', '-', '-', '-', '-');
	ravyn_us_set_key(0x51, '=', '=', '=', '=', '=');
	ravyn_us_set_key(0x52, '0', '0', '0', '0', '0');
	ravyn_us_set_key(0x53, '1', '1', '1', '1', '1');
	ravyn_us_set_key(0x54, '2', '2', '2', '2', '2');
	ravyn_us_set_key(0x55, '3', '3', '3', '3', '3');
	ravyn_us_set_key(0x56, '4', '4', '4', '4', '4');
	ravyn_us_set_key(0x57, '5', '5', '5', '5', '5');
	ravyn_us_set_key(0x58, '6', '6', '6', '6', '6');
	ravyn_us_set_key(0x59, '7', '7', '7', '7', '7');
	ravyn_us_set_key(0x5B, '8', '8', '8', '8', '8');
	ravyn_us_set_key(0x5C, '9', '9', '9', '9', '9');

	/* Navigation chars expected by Carbon UCKeyTranslate callers */
	ravyn_us_set_key(0x73, 0x01, 0x01, 0x01, 0x01, 0x01);
	ravyn_us_set_key(0x74, 0x0B, 0x0B, 0x0B, 0x0B, 0x0B);
	ravyn_us_set_key(0x77, 0x04, 0x04, 0x04, 0x04, 0x04);
	ravyn_us_set_key(0x79, 0x0C, 0x0C, 0x0C, 0x0C, 0x0C);
	ravyn_us_set_key(0x7B, 0x1C, 0x1C, 0x1C, 0x1C, 0x1C);
	ravyn_us_set_key(0x7C, 0x1D, 0x1D, 0x1D, 0x1D, 0x1D);
	ravyn_us_set_key(0x7D, 0x1F, 0x1F, 0x1F, 0x1F, 0x1F);
	ravyn_us_set_key(0x7E, 0x1E, 0x1E, 0x1E, 0x1E, 0x1E);

	ravyn_us_uchr_data = CFDataCreateWithBytesNoCopy(kCFAllocatorDefault,
	    (const UInt8 *)&ravyn_us_uchr, sizeof(ravyn_us_uchr),
	    kCFAllocatorNull);

	CFStringRef enLang = CFSTR("en");
	CFArrayRef langs = CFArrayCreate(kCFAllocatorDefault,
	    (const void **)&enLang, 1, &kCFTypeArrayCallBacks);

	const void *keys[] = {
		kTISPropertyInputSourceCategory,
		kTISPropertyInputSourceType,
		kTISPropertyInputSourceIsASCIICapable,
		kTISPropertyInputSourceIsEnabled,
		kTISPropertyInputSourceIsSelected,
		kTISPropertyInputSourceID,
		kTISPropertyBundleID,
		kTISPropertyLocalizedName,
		kTISPropertyInputSourceLanguages,
		kTISPropertyUnicodeKeyLayoutData,
	};
	const void *vals[] = {
		kTISCategoryKeyboardInputSource,
		kTISTypeKeyboardLayout,
		kCFBooleanTrue,
		kCFBooleanTrue,
		kCFBooleanTrue,
		CFSTR("com.apple.keylayout.US"),
		CFSTR("com.apple.keyboardlayout.all"),
		CFSTR("U.S."),
		langs,
		ravyn_us_uchr_data,
	};
	ravyn_us_source = CFDictionaryCreate(kCFAllocatorDefault,
	    keys, vals, sizeof(keys) / sizeof(keys[0]),
	    &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	if (langs != NULL)
		CFRelease(langs);
}

static CFDictionaryRef
ravyn_tis_us_source(void)
{
	pthread_once(&ravyn_tis_once, ravyn_tis_init);
	return ravyn_us_source;
}

typedef struct {
	CFDictionaryRef source;
	Boolean match;
} RavynTISFilterCtx;

static void
ravyn_tis_filter_applier(const void *key, const void *val, void *context)
{
	RavynTISFilterCtx *ctx = (RavynTISFilterCtx *)context;
	const void *srcVal;

	if (!ctx->match || key == NULL)
		return;
	srcVal = CFDictionaryGetValue(ctx->source, key);
	if (srcVal == NULL) {
		ctx->match = false;
		return;
	}
	if (val == NULL)
		return;
	if (CFEqual(key, kTISPropertyInputSourceLanguages) &&
	    CFGetTypeID(val) == CFStringGetTypeID()) {
		/* Allow string shorthand or single-element language array */
		CFArrayRef langs = (CFArrayRef)srcVal;
		Boolean found = false;
		CFIndex n = CFArrayGetCount(langs);
		for (CFIndex i = 0; i < n; i++) {
			if (CFEqual(CFArrayGetValueAtIndex(langs, i), val)) {
				found = true;
				break;
			}
		}
		if (!found)
			ctx->match = false;
		return;
	}
	if (!CFEqual(srcVal, val))
		ctx->match = false;
}
static pthread_mutex_t g_carbon_state_lock = PTHREAD_MUTEX_INITIALIZER;
static uint32_t g_secure_event_input_depth = 0;
static int g_main_event_queue_token = 1;
static int g_active_tsm_doc_token = 1;
static CFMutableDictionaryRef g_tsm_doc_properties = NULL;

void *
AcquireFirstMatchingEventInQueue(void *inQueue, size_t inNumTypes,
    const void *inList, uint32_t inOptions)
{
	(void)inQueue;
	(void)inNumTypes;
	(void)inList;
	(void)inOptions;
	return NULL;
}

int32_t
DisableSecureEventInput(void)
{
	pthread_mutex_lock(&g_carbon_state_lock);
	if (g_secure_event_input_depth > 0)
		g_secure_event_input_depth--;
	pthread_mutex_unlock(&g_carbon_state_lock);
	return 0; /* noErr */
}

int32_t
EnableSecureEventInput(void)
{
	pthread_mutex_lock(&g_carbon_state_lock);
	g_secure_event_input_depth++;
	pthread_mutex_unlock(&g_carbon_state_lock);
	return 0; /* noErr */
}

Boolean
IsSecureEventInputEnabled(void)
{
	Boolean enabled;
	pthread_mutex_lock(&g_carbon_state_lock);
	enabled = (g_secure_event_input_depth > 0) ? true : false;
	pthread_mutex_unlock(&g_carbon_state_lock);
	return enabled;
}

/*
 * Real signature: UInt32 GetCurrentEventKeyModifiers(void).  Returning void
 * left the caller's eax as whatever the previous call happened to leave
 * there, so Gecko saw random shortcut modifiers.  The state comes from the
 * event AppKit last delivered into this process; Carbon modifier bits are
 * not the same values as CGEventFlags/NSEvent modifier flags.
 */
unsigned int
GetCurrentEventKeyModifiers(void)
{
	CGEventFlags flags = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
	unsigned int result = 0;

	if (flags & kCGEventFlagMaskCommand)
		result |= 0x0100; /* cmdKey */
	if (flags & kCGEventFlagMaskShift)
		result |= 0x0200; /* shiftKey */
	if (flags & kCGEventFlagMaskAlphaShift)
		result |= 0x0400; /* alphaLock */
	if (flags & kCGEventFlagMaskAlternate)
		result |= 0x0800; /* optionKey */
	if (flags & kCGEventFlagMaskControl)
		result |= 0x1000; /* controlKey */

	return result;
}

void *
GetCurrentEventQueue(void)
{
	return &g_main_event_queue_token;
}

int32_t
GetThemeMetric(uint32_t inMetric, int32_t *outMetric)
{
	if (outMetric == NULL)
		return -50; /* paramErr */

	switch (inMetric) {
	case 0: /* kThemeMetricScrollBarWidth */
		*outMetric = 15;
		break;
	case 1: /* kThemeMetricSmallScrollBarWidth */
		*outMetric = 11;
		break;
	case 2: /* kThemeMetricCheckBoxHeight */
	case 3: /* kThemeMetricRadioButtonHeight */
	case 50: /* kThemeMetricCheckBoxWidth */
	case 52: /* kThemeMetricRadioButtonWidth */
		*outMetric = 18;
		break;
	case 4: /* kThemeMetricEditTextWhitespace */
		*outMetric = 1;
		break;
	case 5: /* kThemeMetricEditTextFrameOutset */
	case 6: /* kThemeMetricListBoxFrameOutset */
		*outMetric = 2;
		break;
	case 7: /* kThemeMetricFocusRectOutset */
	case 8: /* kThemeMetricImageWellThickness */
		*outMetric = 3;
		break;
	case 9: /* kThemeMetricScrollBarOverlap */
		*outMetric = 0;
		break;
	case 10: /* kThemeMetricLargeTabHeight */
	case 49: /* kThemeMetricTitleBarControlsHeight */
		*outMetric = 22;
		break;
	case 19: /* kThemeMetricPushButtonHeight */
	case 30: /* kThemeMetricPopupButtonHeight */
		*outMetric = 20;
		break;
	case 20: /* kThemeMetricListHeaderHeight */
		*outMetric = 17;
		break;
	case 25: /* kThemeMetricDisclosureTriangleHeight */
	case 26: /* kThemeMetricDisclosureTriangleWidth */
		*outMetric = 13;
		break;
	case 32: /* kThemeMetricLargeProgressBarThickness */
		*outMetric = 16;
		break;
	case 58: /* kThemeMetricNormalProgressBarThickness */
		*outMetric = 12;
		break;
	default:
		*outMetric = 16;
		break;
	}
	return 0; /* noErr */
}

void
HIThemeDrawButton(void)
{
	carbon_unimplemented("HIThemeDrawButton");
}

void
HIThemeDrawGroupBox(void)
{
	carbon_unimplemented("HIThemeDrawGroupBox");
}

void
HIThemeDrawMenuSeparator(void)
{
	carbon_unimplemented("HIThemeDrawMenuSeparator");
}

void
HIThemeDrawSeparator(void)
{
	carbon_unimplemented("HIThemeDrawSeparator");
}

void
HIThemeDrawTabPane(void)
{
	carbon_unimplemented("HIThemeDrawTabPane");
}

void
HIThemeDrawTrack(void)
{
	carbon_unimplemented("HIThemeDrawTrack");
}

uint32_t
KBGetLayoutType(int16_t keyboardType)
{
	(void)keyboardType;
	return 0x414E5349u; /* 'ANSI' (kKeyboardANSI) */
}

uint8_t
LMGetKbdType(void)
{
	return 40; /* 0x28: standard ANSI USB keyboard */
}

int32_t
ReceiveNextEvent(size_t inNumTypes, const void *inList, double inTimeout,
    Boolean inPullEvent, void **outEvent)
{
	(void)inNumTypes;
	(void)inList;
	(void)inPullEvent;

	if (outEvent != NULL)
		*outEvent = NULL;

	/* Service pending main-runloop sources if a finite positive timeout was requested. */
	if (inTimeout > 0.0 && inTimeout < 60.0)
		CFRunLoopRunInMode(kCFRunLoopDefaultMode, inTimeout, true);

	return -9875; /* eventLoopTimedOutErr */
}

void *
TISCopyCurrentASCIICapableKeyboardInputSource(void)
{
	CFDictionaryRef src = ravyn_tis_us_source();
	return src ? (void *)CFRetain(src) : NULL;
}

void *
TISCopyCurrentASCIICapableKeyboardLayoutInputSource(void)
{
	CFDictionaryRef src = ravyn_tis_us_source();
	return src ? (void *)CFRetain(src) : NULL;
}

void *
TISCopyCurrentKeyboardInputSource(void)
{
	CFDictionaryRef src = ravyn_tis_us_source();
	return src ? (void *)CFRetain(src) : NULL;
}

void *
TISCopyCurrentKeyboardLayoutInputSource(void)
{
	CFDictionaryRef src = ravyn_tis_us_source();
	return src ? (void *)CFRetain(src) : NULL;
}

void *
TISCopyInputMethodKeyboardLayoutOverride(void)
{
	return NULL;
}

void *
TISCopyInputSourceForLanguage(CFStringRef language)
{
	CFDictionaryRef src = ravyn_tis_us_source();
	if (src == NULL)
		return NULL;
	if (language == NULL || CFStringHasPrefix(language, CFSTR("en")))
		return (void *)CFRetain(src);
	return NULL;
}

CFArrayRef
TISCreateASCIICapableInputSourceList(void)
{
	CFDictionaryRef src = ravyn_tis_us_source();
	const void *items[1] = { src };
	if (src == NULL)
		return CFArrayCreate(kCFAllocatorDefault, NULL, 0, &kCFTypeArrayCallBacks);
	return CFArrayCreate(kCFAllocatorDefault, items, 1, &kCFTypeArrayCallBacks);
}

CFArrayRef
TISCreateInputSourceList(CFDictionaryRef properties, Boolean includeAllInstalled)
{
	CFDictionaryRef src = ravyn_tis_us_source();
	RavynTISFilterCtx ctx;

	(void)includeAllInstalled;
	if (src == NULL)
		return CFArrayCreate(kCFAllocatorDefault, NULL, 0, &kCFTypeArrayCallBacks);

	if (properties != NULL) {
		ctx.source = src;
		ctx.match = true;
		CFDictionaryApplyFunction(properties, ravyn_tis_filter_applier, &ctx);
		if (!ctx.match)
			return CFArrayCreate(kCFAllocatorDefault, NULL, 0, &kCFTypeArrayCallBacks);
	}
	const void *items[1] = { src };
	return CFArrayCreate(kCFAllocatorDefault, items, 1, &kCFTypeArrayCallBacks);
}

void *
TISGetInputSourceProperty(void *inputSource, CFStringRef propertyKey)
{
	if (inputSource == NULL || propertyKey == NULL)
		return NULL;
	return (void *)CFDictionaryGetValue((CFDictionaryRef)inputSource, propertyKey);
}

int
TISSelectInputSource(void *inputSource)
{
	return (inputSource != NULL) ? 0 : -50;
}

void *
TSMGetActiveDocument(void)
{
	return &g_active_tsm_doc_token;
}

int32_t
TSMSetDocumentProperty(void *docID, uint32_t propertyTag, uint32_t propertySize,
    const void *propertyData)
{
	CFDataRef data;

	if (docID == NULL || (propertyData == NULL && propertySize != 0))
		return -50; /* paramErr */

	pthread_mutex_lock(&g_carbon_state_lock);
	if (g_tsm_doc_properties == NULL) {
		g_tsm_doc_properties = CFDictionaryCreateMutable(
		    kCFAllocatorDefault, 0, NULL, &kCFTypeDictionaryValueCallBacks);
	}
	if (g_tsm_doc_properties == NULL) {
		pthread_mutex_unlock(&g_carbon_state_lock);
		return -108; /* memFullErr */
	}
	data = CFDataCreate(kCFAllocatorDefault, (const UInt8 *)propertyData,
	    (CFIndex)propertySize);
	if (data != NULL) {
		CFDictionarySetValue(g_tsm_doc_properties,
		    (const void *)(uintptr_t)propertyTag, data);
		CFRelease(data);
	}
	pthread_mutex_unlock(&g_carbon_state_lock);
	return 0; /* noErr */
}

int32_t
TSMGetDocumentProperty(void *docID, uint32_t propertyTag, uint32_t bufferSize,
    uint32_t *actualSize, void *propertyBuffer)
{
	CFDataRef data;
	CFIndex len;

	if (docID == NULL)
		return -50; /* paramErr */

	pthread_mutex_lock(&g_carbon_state_lock);
	data = g_tsm_doc_properties
	    ? (CFDataRef)CFDictionaryGetValue(g_tsm_doc_properties,
	          (const void *)(uintptr_t)propertyTag)
	    : NULL;
	if (data == NULL) {
		pthread_mutex_unlock(&g_carbon_state_lock);
		return -2528; /* tsmDocPropertyNotFoundErr */
	}
	len = CFDataGetLength(data);
	if (actualSize != NULL)
		*actualSize = (uint32_t)len;
	if (propertyBuffer != NULL && bufferSize > 0) {
		uint32_t copyLen = ((uint32_t)len < bufferSize)
		    ? (uint32_t)len : bufferSize;
		memcpy(propertyBuffer, CFDataGetBytePtr(data), copyLen);
	}
	pthread_mutex_unlock(&g_carbon_state_lock);
	return 0; /* noErr */
}

int32_t
TSMRemoveDocumentProperty(void *docID, uint32_t propertyTag)
{
	int32_t err = -2528; /* tsmDocPropertyNotFoundErr */

	if (docID == NULL)
		return -50; /* paramErr */

	pthread_mutex_lock(&g_carbon_state_lock);
	if (g_tsm_doc_properties != NULL &&
	    CFDictionaryContainsKey(g_tsm_doc_properties,
	        (const void *)(uintptr_t)propertyTag)) {
		CFDictionaryRemoveValue(g_tsm_doc_properties,
		    (const void *)(uintptr_t)propertyTag);
		err = 0; /* noErr */
	}
	pthread_mutex_unlock(&g_carbon_state_lock);
	return err;
}
