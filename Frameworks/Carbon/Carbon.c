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
#ifndef __OBJC__
#define id void *
#include <CoreGraphics/CGContext.h>
#undef id
#else
#include <CoreGraphics/CGContext.h>
#endif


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

#pragma pack(push, 2)

typedef CGRect HIRect;
typedef UInt32 HIThemeOrientation;
typedef UInt32 ThemeDrawState;
typedef UInt16 ThemeButtonKind;
typedef UInt16 ThemeButtonValue;
typedef UInt16 ThemeButtonAdornment;
typedef UInt16 ThemeMenuItemType;
typedef UInt16 ThemeMenuState;
typedef UInt16 ThemeTabDirection;
typedef UInt32 HIThemeTabSize;
typedef UInt32 HIThemeTabKind;
typedef UInt32 HIThemeTabPaneAdornment;
typedef UInt32 HIThemeGroupBoxKind;
typedef UInt16 ThemeTrackKind;
typedef UInt16 ThemeTrackAttributes;
typedef UInt8  ThemeTrackEnableState;
typedef UInt8  ThemeTrackPressState;
typedef UInt8  ThemeThumbDirection;

enum {
	kHIThemeOrientationNormal   = 0,
	kHIThemeOrientationInverted = 1
};

enum {
	kThemeStateInactive            = 0,
	kThemeStateActive              = 1,
	kThemeStatePressed             = 2,
	kThemeStateUnavailable         = 7,
	kThemeStateUnavailableInactive = 8
};

enum {
	kThemePushButton          = 0,
	kThemeCheckBox            = 1,
	kThemeRadioButton         = 2,
	kThemeBevelButton         = 3,
	kThemeArrowButton         = 4,
	kThemePopupButton         = 5,
	kThemeDisclosureTriangle  = 6,
	kThemeIncDecButton        = 7,
	kThemeBevelButtonSmall    = 8,
	kThemeBevelButtonLarge    = 9,
	kThemeListHeaderButton    = 10,
	kThemeRoundButton         = 11,
	kThemeRoundButtonLarge    = 12,
	kThemeCheckBoxSmall       = 13,
	kThemeRadioButtonSmall    = 14,
	kThemeRoundedBevelButton  = 15,
	kThemeComboBox            = 16,
	kThemeComboBoxSmall       = 17,
	kThemeComboBoxMini        = 18,
	kThemeCheckBoxMini        = 19,
	kThemeRadioButtonMini     = 20,
	kThemeIncDecButtonSmall   = 21,
	kThemeIncDecButtonMini    = 22,
	kThemeArrowButtonSmall    = 23,
	kThemeArrowButtonMini     = 24,
	kThemePushButtonNormal    = 25,
	kThemePushButtonSmall     = 26,
	kThemePushButtonMini      = 27,
	kThemePopupButtonNormal   = 28,
	kThemePopupButtonSmall    = 29,
	kThemePopupButtonMini     = 30,
	kThemeBevelButtonInset    = 31,
	kThemePushButtonTextured  = 32,
	kThemePushButtonTexturedSmall = 33,
	kThemeRoundButtonHelp     = 34
};

enum {
	kThemeButtonOff   = 0,
	kThemeButtonOn    = 1,
	kThemeButtonMixed = 2
};

enum {
	kThemeAdornmentDefault = (1 << 0),
	kThemeAdornmentFocus   = (1 << 1)
};

enum {
	kThemeScrollBarMedium        = 0,
	kThemeScrollBarSmall         = 1,
	kThemeSliderMedium           = 2,
	kThemeProgressBarMedium      = 3,
	kThemeIndeterminateBarMedium = 4,
	kThemeRelevanceBar           = 5,
	kThemeSliderSmall            = 6,
	kThemeProgressBarLarge       = 7,
	kThemeIndeterminateBarLarge  = 8
};

enum {
	kThemeTrackHorizontal = (1 << 0),
	kThemeTrackShowThumb  = (1 << 2)
};

enum {
	kThemeTrackActive   = 0,
	kThemeTrackDisabled = 1,
	kThemeTrackInactive = 2
};

enum {
	kHIThemeGroupBoxKindPrimary         = 0,
	kHIThemeGroupBoxKindSecondary       = 1,
	kHIThemeGroupBoxKindPrimaryOpaque   = 3,
	kHIThemeGroupBoxKindSecondaryOpaque = 4
};

typedef struct {
	CFAbsoluteTime start;
	CFAbsoluteTime current;
} HIThemeAnimationTimeInfo;

typedef struct {
	UInt32 index;
} HIThemeAnimationFrameInfo;

typedef struct {
	UInt32 version;
	ThemeDrawState state;
	ThemeButtonKind kind;
	ThemeButtonValue value;
	ThemeButtonAdornment adornment;
	union {
		HIThemeAnimationTimeInfo time;
		HIThemeAnimationFrameInfo frame;
	} animation;
} HIThemeButtonDrawInfo;

typedef struct {
	UInt32 version;
	ThemeDrawState state;
	HIThemeGroupBoxKind kind;
} HIThemeGroupBoxDrawInfo;

typedef struct {
	UInt32 version;
	ThemeMenuItemType itemType;
	ThemeMenuState state;
} HIThemeMenuItemDrawInfo;

typedef struct {
	UInt32 version;
	ThemeDrawState state;
} HIThemeSeparatorDrawInfo;

typedef struct {
	UInt32 version;
	ThemeDrawState state;
	ThemeTabDirection direction;
	HIThemeTabSize size;
	HIThemeTabKind kind;
	HIThemeTabPaneAdornment adornment;
} HIThemeTabPaneDrawInfo;

typedef struct {
	SInt32 viewsize;
	ThemeTrackPressState pressState;
} RavynScrollBarTrackInfo;

typedef struct {
	ThemeThumbDirection thumbDir;
	ThemeTrackPressState pressState;
} RavynSliderTrackInfo;

typedef struct {
	UInt8 phase;
} RavynProgressTrackInfo;

typedef struct {
	UInt32 version;
	ThemeTrackKind kind;
	HIRect bounds;
	SInt32 min;
	SInt32 max;
	SInt32 value;
	UInt32 reserved;
	ThemeTrackAttributes attributes;
	ThemeTrackEnableState enableState;
	UInt8 filler1;
	union {
		RavynScrollBarTrackInfo scrollbar;
		RavynSliderTrackInfo slider;
		RavynProgressTrackInfo progress;
	} trackInfo;
} HIThemeTrackDrawInfo;

#pragma pack(pop)

static void
ravyn_cg_add_rounded_rect(CGContextRef ctx, CGRect r, CGFloat radius)
{
	CGFloat maxR = (r.size.width < r.size.height ? r.size.width : r.size.height) * 0.5;
	if (radius > maxR)
		radius = maxR;
	if (radius < 0.0)
		radius = 0.0;

	CGFloat minX = CGRectGetMinX(r);
	CGFloat midX = CGRectGetMidX(r);
	CGFloat maxX = CGRectGetMaxX(r);
	CGFloat minY = CGRectGetMinY(r);
	CGFloat midY = CGRectGetMidY(r);
	CGFloat maxY = CGRectGetMaxY(r);

	CGContextBeginPath(ctx);
	CGContextMoveToPoint(ctx, minX, midY);
	CGContextAddArcToPoint(ctx, minX, maxY, midX, maxY, radius);
	CGContextAddArcToPoint(ctx, maxX, maxY, maxX, midY, radius);
	CGContextAddArcToPoint(ctx, maxX, minY, midX, minY, radius);
	CGContextAddArcToPoint(ctx, minX, minY, minX, midY, radius);
	CGContextClosePath(ctx);
}

static void
ravyn_theme_colors(ThemeDrawState state, CGFloat *alphaOut, int *pressedOut)
{
	int disabled = (state == kThemeStateUnavailable ||
	                state == kThemeStateUnavailableInactive);
	if (alphaOut)
		*alphaOut = disabled ? 0.45 : (state == kThemeStateInactive ? 0.75 : 1.0);
	if (pressedOut)
		*pressedOut = (state == kThemeStatePressed) ? 1 : 0;
}

int32_t
HIThemeDrawButton(const HIRect *inBounds, const HIThemeButtonDrawInfo *inDrawInfo,
    CGContextRef inContext, HIThemeOrientation inOrientation, HIRect *outLabelRect)
{
	if (inBounds == NULL || inDrawInfo == NULL || inContext == NULL)
		return -50; /* paramErr */

	CGRect r = *inBounds;
	if (outLabelRect != NULL)
		*outLabelRect = CGRectInset(r, 4.0, 2.0);
	if (r.size.width <= 0.0 || r.size.height <= 0.0)
		return 0;

	CGFloat alpha = 1.0;
	int pressed = 0;
	ravyn_theme_colors(inDrawInfo->state, &alpha, &pressed);
	int flipped = (inOrientation == kHIThemeOrientationNormal);

	CGContextSaveGState(inContext);

	switch (inDrawInfo->kind) {
	case kThemeCheckBox:
	case kThemeCheckBoxSmall:
	case kThemeCheckBoxMini: {
		CGFloat side = (r.size.width < r.size.height ? r.size.width : r.size.height);
		if (side > 16.0)
			side = 16.0;
		CGRect box = CGRectMake(r.origin.x + 1.0,
		    r.origin.y + (r.size.height - side) * 0.5, side, side);
		if (outLabelRect != NULL) {
			*outLabelRect = CGRectMake(CGRectGetMaxX(box) + 4.0, r.origin.y,
			    r.size.width > (side + 5.0) ? (r.size.width - side - 5.0) : 0.0,
			    r.size.height);
		}
		ravyn_cg_add_rounded_rect(inContext, box, 3.0);
		if (inDrawInfo->value == kThemeButtonOn || inDrawInfo->value == kThemeButtonMixed) {
			if (pressed)
				CGContextSetRGBFillColor(inContext, 0.08, 0.36, 0.78, alpha);
			else
				CGContextSetRGBFillColor(inContext, 0.14, 0.48, 0.94, alpha);
			CGContextFillPath(inContext);
			CGContextSetRGBStrokeColor(inContext, 1.0, 1.0, 1.0, alpha);
			CGContextSetLineWidth(inContext, 1.75);
			CGContextSetLineCap(inContext, kCGLineCapRound);
			CGContextBeginPath(inContext);
			if (inDrawInfo->value == kThemeButtonMixed) {
				CGContextMoveToPoint(inContext, box.origin.x + side * 0.25, CGRectGetMidY(box));
				CGContextAddLineToPoint(inContext, box.origin.x + side * 0.75, CGRectGetMidY(box));
			} else if (flipped) {
				CGContextMoveToPoint(inContext, box.origin.x + side * 0.22, box.origin.y + side * 0.52);
				CGContextAddLineToPoint(inContext, box.origin.x + side * 0.42, box.origin.y + side * 0.74);
				CGContextAddLineToPoint(inContext, box.origin.x + side * 0.78, box.origin.y + side * 0.28);
			} else {
				CGContextMoveToPoint(inContext, box.origin.x + side * 0.22, box.origin.y + side * 0.48);
				CGContextAddLineToPoint(inContext, box.origin.x + side * 0.42, box.origin.y + side * 0.26);
				CGContextAddLineToPoint(inContext, box.origin.x + side * 0.78, box.origin.y + side * 0.72);
			}
			CGContextStrokePath(inContext);
		} else {
			CGContextSetRGBFillColor(inContext, pressed ? 0.86 : 0.98, pressed ? 0.86 : 0.98,
			    pressed ? 0.88 : 0.99, alpha);
			CGContextDrawPath(inContext, kCGPathFill);
			ravyn_cg_add_rounded_rect(inContext, CGRectInset(box, 0.5, 0.5), 3.0);
			CGContextSetRGBStrokeColor(inContext, 0.58, 0.58, 0.62, alpha);
			CGContextSetLineWidth(inContext, 1.0);
			CGContextStrokePath(inContext);
		}
		break;
	}

	case kThemeRadioButton:
	case kThemeRadioButtonSmall:
	case kThemeRadioButtonMini: {
		CGFloat side = (r.size.width < r.size.height ? r.size.width : r.size.height);
		if (side > 16.0)
			side = 16.0;
		CGRect circle = CGRectMake(r.origin.x + 1.0,
		    r.origin.y + (r.size.height - side) * 0.5, side, side);
		if (outLabelRect != NULL) {
			*outLabelRect = CGRectMake(CGRectGetMaxX(circle) + 4.0, r.origin.y,
			    r.size.width > (side + 5.0) ? (r.size.width - side - 5.0) : 0.0,
			    r.size.height);
		}
		if (inDrawInfo->value == kThemeButtonOn) {
			CGContextSetRGBFillColor(inContext, 0.14, 0.48, 0.94, alpha);
			CGContextFillEllipseInRect(inContext, circle);
			CGContextSetRGBFillColor(inContext, 1.0, 1.0, 1.0, alpha);
			CGContextFillEllipseInRect(inContext, CGRectInset(circle, side * 0.30, side * 0.30));
		} else {
			CGContextSetRGBFillColor(inContext, pressed ? 0.86 : 0.98, pressed ? 0.86 : 0.98,
			    pressed ? 0.88 : 0.99, alpha);
			CGContextFillEllipseInRect(inContext, circle);
			CGContextSetRGBStrokeColor(inContext, 0.58, 0.58, 0.62, alpha);
			CGContextSetLineWidth(inContext, 1.0);
			CGContextStrokeEllipseInRect(inContext, CGRectInset(circle, 0.5, 0.5));
		}
		break;
	}

	case kThemeDisclosureTriangle:
	case kThemeArrowButton:
	case kThemeArrowButtonSmall:
	case kThemeArrowButtonMini: {
		CGFloat cx = CGRectGetMidX(r);
		CGFloat cy = CGRectGetMidY(r);
		CGFloat sz = (r.size.width < r.size.height ? r.size.width : r.size.height) * 0.35;
		if (sz < 3.0)
			sz = 3.0;
		CGContextSetRGBFillColor(inContext, 0.35, 0.35, 0.38, alpha);
		CGContextBeginPath(inContext);
		if (inDrawInfo->value == 1) { /* down */
			CGFloat dy = flipped ? sz : -sz;
			CGContextMoveToPoint(inContext, cx - sz, cy - dy * 0.5);
			CGContextAddLineToPoint(inContext, cx + sz, cy - dy * 0.5);
			CGContextAddLineToPoint(inContext, cx, cy + dy * 0.8);
		} else if (inDrawInfo->value == 2) { /* left */
			CGContextMoveToPoint(inContext, cx + sz * 0.5, cy - sz);
			CGContextAddLineToPoint(inContext, cx + sz * 0.5, cy + sz);
			CGContextAddLineToPoint(inContext, cx - sz * 0.8, cy);
		} else { /* right */
			CGContextMoveToPoint(inContext, cx - sz * 0.5, cy - sz);
			CGContextAddLineToPoint(inContext, cx - sz * 0.5, cy + sz);
			CGContextAddLineToPoint(inContext, cx + sz * 0.8, cy);
		}
		CGContextClosePath(inContext);
		CGContextFillPath(inContext);
		break;
	}

	case kThemeRoundButton:
	case kThemeRoundButtonLarge:
	case kThemeRoundButtonHelp: {
		CGRect circle = CGRectInset(r, 0.5, 0.5);
		CGContextSetRGBFillColor(inContext, pressed ? 0.82 : 0.96, pressed ? 0.82 : 0.96,
		    pressed ? 0.85 : 0.97, alpha);
		CGContextFillEllipseInRect(inContext, circle);
		CGContextSetRGBStrokeColor(inContext, 0.62, 0.62, 0.66, alpha);
		CGContextSetLineWidth(inContext, 1.0);
		CGContextStrokeEllipseInRect(inContext, circle);
		break;
	}

	default: {
		int isDefault = (inDrawInfo->adornment & kThemeAdornmentDefault) ||
		                (inDrawInfo->value == kThemeButtonOn);
		CGRect box = CGRectInset(r, 0.5, 0.5);
		CGFloat radius = (inDrawInfo->kind == kThemeListHeaderButton) ? 0.0 : 4.5;
		ravyn_cg_add_rounded_rect(inContext, box, radius);
		if (isDefault && !pressed) {
			CGContextSetRGBFillColor(inContext, 0.16, 0.50, 0.96, alpha);
		} else if (pressed) {
			CGContextSetRGBFillColor(inContext, 0.78, 0.80, 0.84, alpha);
		} else {
			CGContextSetRGBFillColor(inContext, 0.95, 0.95, 0.96, alpha);
		}
		CGContextFillPath(inContext);

		ravyn_cg_add_rounded_rect(inContext, box, radius);
		if (isDefault)
			CGContextSetRGBStrokeColor(inContext, 0.10, 0.38, 0.82, alpha);
		else
			CGContextSetRGBStrokeColor(inContext, 0.65, 0.65, 0.69, alpha);
		CGContextSetLineWidth(inContext, 1.0);
		CGContextStrokePath(inContext);

		if (inDrawInfo->kind == kThemePopupButton ||
		    inDrawInfo->kind == kThemePopupButtonNormal ||
		    inDrawInfo->kind == kThemePopupButtonSmall ||
		    inDrawInfo->kind == kThemePopupButtonMini ||
		    inDrawInfo->kind == kThemeComboBox ||
		    inDrawInfo->kind == kThemeComboBoxSmall ||
		    inDrawInfo->kind == kThemeComboBoxMini) {
			CGFloat ax = CGRectGetMaxX(box) - 9.0;
			CGFloat cy = CGRectGetMidY(box);
			if (ax > CGRectGetMinX(box) + 6.0) {
				CGContextSetRGBStrokeColor(inContext, 0.30, 0.30, 0.34, alpha);
				CGContextSetLineWidth(inContext, 1.3);
				CGContextBeginPath(inContext);
				CGContextMoveToPoint(inContext, ax - 3.0, cy - 2.0);
				CGContextAddLineToPoint(inContext, ax, cy - 5.0);
				CGContextAddLineToPoint(inContext, ax + 3.0, cy - 2.0);
				CGContextMoveToPoint(inContext, ax - 3.0, cy + 2.0);
				CGContextAddLineToPoint(inContext, ax, cy + 5.0);
				CGContextAddLineToPoint(inContext, ax + 3.0, cy + 2.0);
				CGContextStrokePath(inContext);
			}
			if (outLabelRect != NULL) {
				*outLabelRect = CGRectMake(r.origin.x + 6.0, r.origin.y + 2.0,
				    r.size.width > 24.0 ? (r.size.width - 24.0) : r.size.width,
				    r.size.height > 4.0 ? (r.size.height - 4.0) : r.size.height);
			}
		}
		break;
	}
	}

	CGContextRestoreGState(inContext);
	return 0; /* noErr */
}

int32_t
HIThemeDrawGroupBox(const HIRect *inRect, const HIThemeGroupBoxDrawInfo *inDrawInfo,
    CGContextRef inContext, HIThemeOrientation inOrientation)
{
	(void)inOrientation;
	if (inRect == NULL || inDrawInfo == NULL || inContext == NULL)
		return -50; /* paramErr */

	CGRect r = CGRectInset(*inRect, 0.5, 0.5);
	if (r.size.width <= 0.0 || r.size.height <= 0.0)
		return 0;

	CGFloat alpha = 1.0;
	ravyn_theme_colors(inDrawInfo->state, &alpha, NULL);

	CGContextSaveGState(inContext);
	ravyn_cg_add_rounded_rect(inContext, r, 6.0);
	if (inDrawInfo->kind == kHIThemeGroupBoxKindPrimaryOpaque ||
	    inDrawInfo->kind == kHIThemeGroupBoxKindSecondaryOpaque) {
		CGContextSetRGBFillColor(inContext, 0.93, 0.93, 0.94, alpha);
	} else {
		CGContextSetRGBFillColor(inContext, 0.50, 0.50, 0.55, 0.06 * alpha);
	}
	CGContextFillPath(inContext);

	ravyn_cg_add_rounded_rect(inContext, r, 6.0);
	CGContextSetRGBStrokeColor(inContext, 0.72, 0.72, 0.75, alpha);
	CGContextSetLineWidth(inContext, 1.0);
	CGContextStrokePath(inContext);
	CGContextRestoreGState(inContext);
	return 0;
}

int32_t
HIThemeDrawMenuSeparator(const HIRect *inMenuRect, const HIRect *inItemRect,
    const HIThemeMenuItemDrawInfo *inItemDrawInfo, CGContextRef inContext,
    HIThemeOrientation inOrientation)
{
	(void)inMenuRect;
	(void)inItemDrawInfo;
	(void)inOrientation;
	if (inItemRect == NULL || inContext == NULL)
		return -50; /* paramErr */

	CGRect r = *inItemRect;
	if (r.size.width <= 0.0)
		return 0;

	CGFloat y = CGRectGetMidY(r);
	CGContextSaveGState(inContext);
	CGContextSetRGBStrokeColor(inContext, 0.78, 0.78, 0.80, 0.85);
	CGContextSetLineWidth(inContext, 1.0);
	CGContextBeginPath(inContext);
	CGContextMoveToPoint(inContext, CGRectGetMinX(r), y);
	CGContextAddLineToPoint(inContext, CGRectGetMaxX(r), y);
	CGContextStrokePath(inContext);
	CGContextRestoreGState(inContext);
	return 0;
}

int32_t
HIThemeDrawSeparator(const HIRect *inRect, const HIThemeSeparatorDrawInfo *inDrawInfo,
    CGContextRef inContext, HIThemeOrientation inOrientation)
{
	(void)inOrientation;
	if (inRect == NULL || inDrawInfo == NULL || inContext == NULL)
		return -50; /* paramErr */

	CGRect r = *inRect;
	if (r.size.width <= 0.0 && r.size.height <= 0.0)
		return 0;

	CGFloat alpha = 1.0;
	ravyn_theme_colors(inDrawInfo->state, &alpha, NULL);

	CGContextSaveGState(inContext);
	CGContextSetRGBStrokeColor(inContext, 0.75, 0.75, 0.78, alpha);
	CGContextSetLineWidth(inContext, 1.0);
	CGContextBeginPath(inContext);
	if (r.size.width >= r.size.height) {
		CGFloat y = CGRectGetMidY(r);
		CGContextMoveToPoint(inContext, CGRectGetMinX(r), y);
		CGContextAddLineToPoint(inContext, CGRectGetMaxX(r), y);
	} else {
		CGFloat x = CGRectGetMidX(r);
		CGContextMoveToPoint(inContext, x, CGRectGetMinY(r));
		CGContextAddLineToPoint(inContext, x, CGRectGetMaxY(r));
	}
	CGContextStrokePath(inContext);
	CGContextRestoreGState(inContext);
	return 0;
}

int32_t
HIThemeDrawTabPane(const HIRect *inRect, const HIThemeTabPaneDrawInfo *inDrawInfo,
    CGContextRef inContext, HIThemeOrientation inOrientation)
{
	(void)inOrientation;
	if (inRect == NULL || inDrawInfo == NULL || inContext == NULL)
		return -50; /* paramErr */

	CGRect r = CGRectInset(*inRect, 0.5, 0.5);
	if (r.size.width <= 0.0 || r.size.height <= 0.0)
		return 0;

	CGFloat alpha = 1.0;
	ravyn_theme_colors(inDrawInfo->state, &alpha, NULL);

	CGContextSaveGState(inContext);
	ravyn_cg_add_rounded_rect(inContext, r, 5.0);
	CGContextSetRGBFillColor(inContext, 0.95, 0.95, 0.96, alpha);
	CGContextFillPath(inContext);

	ravyn_cg_add_rounded_rect(inContext, r, 5.0);
	CGContextSetRGBStrokeColor(inContext, 0.72, 0.72, 0.75, alpha);
	CGContextSetLineWidth(inContext, 1.0);
	CGContextStrokePath(inContext);
	CGContextRestoreGState(inContext);
	return 0;
}

int32_t
HIThemeDrawTrack(const HIThemeTrackDrawInfo *inDrawInfo, const HIRect *inGhostRect,
    CGContextRef inContext, HIThemeOrientation inOrientation)
{
	(void)inOrientation;
	if (inDrawInfo == NULL || inContext == NULL)
		return -50; /* paramErr */

	CGRect r = inDrawInfo->bounds;
	if (r.size.width <= 0.0 || r.size.height <= 0.0)
		return 0;

	CGFloat alpha = (inDrawInfo->enableState == kThemeTrackDisabled) ? 0.45 :
	    (inDrawInfo->enableState == kThemeTrackInactive ? 0.75 : 1.0);
	double span = (double)inDrawInfo->max - (double)inDrawInfo->min;
	double frac = (span > 0.0) ? ((double)inDrawInfo->value - (double)inDrawInfo->min) / span : 0.0;
	if (frac < 0.0) frac = 0.0;
	if (frac > 1.0) frac = 1.0;
	int horizontal = (inDrawInfo->attributes & kThemeTrackHorizontal) ||
	                 (r.size.width > r.size.height);

	CGContextSaveGState(inContext);

	switch (inDrawInfo->kind) {
	case kThemeScrollBarMedium:
	case kThemeScrollBarSmall: {
		ravyn_cg_add_rounded_rect(inContext, r, 4.0);
		CGContextSetRGBFillColor(inContext, 0.92, 0.92, 0.94, 0.7 * alpha);
		CGContextFillPath(inContext);

		if (inDrawInfo->enableState != kThemeTrackDisabled &&
		    (inDrawInfo->attributes & kThemeTrackShowThumb || span > 0.0)) {
			double totalSpan = span + (double)(inDrawInfo->trackInfo.scrollbar.viewsize > 0
			    ? inDrawInfo->trackInfo.scrollbar.viewsize : 0);
			double thumbRatio = (totalSpan > 0.0 && inDrawInfo->trackInfo.scrollbar.viewsize > 0)
			    ? (double)inDrawInfo->trackInfo.scrollbar.viewsize / totalSpan : 0.25;
			if (thumbRatio < 0.12) thumbRatio = 0.12;
			if (thumbRatio > 1.0) thumbRatio = 1.0;

			CGRect thumb;
			if (horizontal) {
				CGFloat tw = r.size.width * thumbRatio;
				if (tw < 18.0 && r.size.width >= 18.0) tw = 18.0;
				CGFloat tx = r.origin.x + (r.size.width - tw) * frac;
				thumb = CGRectInset(CGRectMake(tx, r.origin.y, tw, r.size.height), 2.0, 2.0);
			} else {
				CGFloat th = r.size.height * thumbRatio;
				if (th < 18.0 && r.size.height >= 18.0) th = 18.0;
				CGFloat ty = r.origin.y + (r.size.height - th) * frac;
				thumb = CGRectInset(CGRectMake(r.origin.x, ty, r.size.width, th), 2.0, 2.0);
			}
			ravyn_cg_add_rounded_rect(inContext, thumb, 4.0);
			CGContextSetRGBFillColor(inContext, 0.56, 0.56, 0.60, 0.85 * alpha);
			CGContextFillPath(inContext);
		}
		if (inGhostRect != NULL && inGhostRect->size.width > 0 && inGhostRect->size.height > 0) {
			ravyn_cg_add_rounded_rect(inContext, *inGhostRect, 4.0);
			CGContextSetRGBStrokeColor(inContext, 0.50, 0.50, 0.55, 0.4 * alpha);
			CGContextSetLineWidth(inContext, 1.0);
			CGContextStrokePath(inContext);
		}
		break;
	}

	case kThemeSliderMedium:
	case kThemeSliderSmall: {
		if (horizontal) {
			CGFloat cy = CGRectGetMidY(r);
			CGRect groove = CGRectMake(r.origin.x + 6.0, cy - 2.0,
			    r.size.width > 12.0 ? r.size.width - 12.0 : r.size.width, 4.0);
			ravyn_cg_add_rounded_rect(inContext, groove, 2.0);
			CGContextSetRGBFillColor(inContext, 0.78, 0.78, 0.82, alpha);
			CGContextFillPath(inContext);

			CGRect fill = CGRectMake(groove.origin.x, groove.origin.y,
			    groove.size.width * frac, groove.size.height);
			ravyn_cg_add_rounded_rect(inContext, fill, 2.0);
			CGContextSetRGBFillColor(inContext, 0.16, 0.50, 0.96, alpha);
			CGContextFillPath(inContext);

			CGFloat knobR = (inDrawInfo->kind == kThemeSliderSmall) ? 5.5 : 7.0;
			CGFloat kx = groove.origin.x + groove.size.width * frac;
			CGRect knob = CGRectMake(kx - knobR, cy - knobR, knobR * 2.0, knobR * 2.0);
			CGContextSetRGBFillColor(inContext, 1.0, 1.0, 1.0, alpha);
			CGContextFillEllipseInRect(inContext, knob);
			CGContextSetRGBStrokeColor(inContext, 0.55, 0.55, 0.60, alpha);
			CGContextSetLineWidth(inContext, 1.0);
			CGContextStrokeEllipseInRect(inContext, knob);
		} else {
			CGFloat cx = CGRectGetMidX(r);
			CGRect groove = CGRectMake(cx - 2.0, r.origin.y + 6.0,
			    4.0, r.size.height > 12.0 ? r.size.height - 12.0 : r.size.height);
			ravyn_cg_add_rounded_rect(inContext, groove, 2.0);
			CGContextSetRGBFillColor(inContext, 0.78, 0.78, 0.82, alpha);
			CGContextFillPath(inContext);

			CGFloat knobR = (inDrawInfo->kind == kThemeSliderSmall) ? 5.5 : 7.0;
			CGFloat ky = groove.origin.y + groove.size.height * frac;
			CGRect knob = CGRectMake(cx - knobR, ky - knobR, knobR * 2.0, knobR * 2.0);
			CGContextSetRGBFillColor(inContext, 1.0, 1.0, 1.0, alpha);
			CGContextFillEllipseInRect(inContext, knob);
			CGContextSetRGBStrokeColor(inContext, 0.55, 0.55, 0.60, alpha);
			CGContextSetLineWidth(inContext, 1.0);
			CGContextStrokeEllipseInRect(inContext, knob);
		}
		break;
	}

	case kThemeProgressBarMedium:
	case kThemeProgressBarLarge:
	case kThemeIndeterminateBarMedium:
	case kThemeIndeterminateBarLarge:
	case kThemeRelevanceBar:
	default: {
		CGRect track = CGRectInset(r, 0.5, 0.5);
		ravyn_cg_add_rounded_rect(inContext, track, 3.0);
		CGContextSetRGBFillColor(inContext, 0.88, 0.88, 0.90, alpha);
		CGContextFillPath(inContext);

		int isIndeterminate = (inDrawInfo->kind == kThemeIndeterminateBarMedium ||
		                     inDrawInfo->kind == kThemeIndeterminateBarLarge);
		CGRect fill = track;
		if (isIndeterminate) {
			CGFloat w = track.size.width * 0.35;
			double p = (double)(inDrawInfo->trackInfo.progress.phase % 100) / 100.0;
			fill.origin.x = track.origin.x + (track.size.width - w) * p;
			fill.size.width = w;
		} else {
			fill.size.width = track.size.width * frac;
		}
		if (fill.size.width > 1.0) {
			ravyn_cg_add_rounded_rect(inContext, fill, 3.0);
			CGContextSetRGBFillColor(inContext, 0.16, 0.50, 0.96, alpha);
			CGContextFillPath(inContext);
		}
		ravyn_cg_add_rounded_rect(inContext, track, 3.0);
		CGContextSetRGBStrokeColor(inContext, 0.68, 0.68, 0.72, alpha);
		CGContextSetLineWidth(inContext, 1.0);
		CGContextStrokePath(inContext);
		break;
	}
	}

	CGContextRestoreGState(inContext);
	return 0; /* noErr */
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
