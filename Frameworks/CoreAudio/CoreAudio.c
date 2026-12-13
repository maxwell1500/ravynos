/*
 * CoreAudio -- host timing and HAL audio device/property runtime for ravynOS.
 */

#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define CA_FOURCC(a, b, c, d) \
	(((UInt32)(uint8_t)(a) << 24) | ((UInt32)(uint8_t)(b) << 16) | \
	 ((UInt32)(uint8_t)(c) << 8) | (UInt32)(uint8_t)(d))

/* ------------------------------------------------------------------ */
/* CoreAudio ABI Types and Constants                                   */
/* ------------------------------------------------------------------ */

typedef UInt32 AudioObjectID;
typedef UInt32 AudioDeviceID;
typedef UInt32 AudioStreamID;
typedef UInt32 AudioObjectPropertySelector;
typedef UInt32 AudioObjectPropertyScope;
typedef UInt32 AudioObjectPropertyElement;
typedef UInt32 AudioFormatID;
typedef UInt32 AudioFormatFlags;

typedef struct AudioObjectPropertyAddress {
	AudioObjectPropertySelector mSelector;
	AudioObjectPropertyScope mScope;
	AudioObjectPropertyElement mElement;
} AudioObjectPropertyAddress;

typedef struct AudioValueRange {
	Float64 mMinimum;
	Float64 mMaximum;
} AudioValueRange;

typedef struct AudioBuffer {
	UInt32 mNumberChannels;
	UInt32 mDataByteSize;
	void *mData;
} AudioBuffer;

typedef struct AudioBufferList {
	UInt32 mNumberBuffers;
	AudioBuffer mBuffers[1];
} AudioBufferList;

typedef struct AudioStreamBasicDescription {
	Float64 mSampleRate;
	AudioFormatID mFormatID;
	AudioFormatFlags mFormatFlags;
	UInt32 mBytesPerPacket;
	UInt32 mFramesPerPacket;
	UInt32 mBytesPerFrame;
	UInt32 mChannelsPerFrame;
	UInt32 mBitsPerChannel;
	UInt32 mReserved;
} AudioStreamBasicDescription;

typedef OSStatus (*AudioObjectPropertyListenerProc)(
	AudioObjectID inObjectID,
	UInt32 inNumberAddresses,
	const AudioObjectPropertyAddress *inAddresses,
	void *inClientData);

enum {
	kAudioObjectUnknown = 0,
	kAudioObjectSystemObject = 1,
	kRavynDefaultOutputDeviceID = 2,
	kRavynDefaultOutputStreamID = 3
};

enum {
	kAudioObjectPropertyScopeGlobal = CA_FOURCC('g', 'l', 'o', 'b'),
	kAudioObjectPropertyScopeInput = CA_FOURCC('i', 'n', 'p', 't'),
	kAudioObjectPropertyScopeOutput = CA_FOURCC('o', 'u', 't', 'p'),
	kAudioObjectPropertyScopePlayThrough = CA_FOURCC('p', 't', 'r', 'u'),
	kAudioObjectPropertyElementMain = 0,
	kAudioObjectPropertySelectorWildcard = CA_FOURCC('*', '*', '*', '*'),
	kAudioObjectPropertyScopeWildcard = CA_FOURCC('*', '*', '*', '*'),
	kAudioObjectPropertyElementWildcard = 0xFFFFFFFFu
};

enum {
	kAudioHardwareNoError = 0,
	kAudioHardwareUnspecifiedError = CA_FOURCC('w', 'h', 'a', 't'),
	kAudioHardwareUnknownPropertyError = CA_FOURCC('w', 'h', 'o', '?'),
	kAudioHardwareBadPropertySizeError = CA_FOURCC('!', 's', 'i', 'z'),
	kAudioHardwareIllegalOperationError = CA_FOURCC('n', 'o', 'p', 'e'),
	kAudioHardwareBadObjectError = CA_FOURCC('!', 'o', 'b', 'j'),
	kAudioHardwareBadDeviceError = CA_FOURCC('!', 'd', 'e', 'v'),
	kAudioHardwareUnsupportedOperationError = CA_FOURCC('u', 'n', 'o', 'p')
};

enum {
	kAudioObjectPropertyName = CA_FOURCC('l', 'n', 'a', 'm'),
	kAudioObjectPropertyModelName = CA_FOURCC('l', 'm', 'o', 'd'),
	kAudioObjectPropertyManufacturer = CA_FOURCC('l', 'm', 'a', 'k'),
	kAudioHardwarePropertyDevices = CA_FOURCC('d', 'e', 'v', '#'),
	kAudioHardwarePropertyDefaultInputDevice = CA_FOURCC('d', 'I', 'n', ' '),
	kAudioHardwarePropertyDefaultOutputDevice = CA_FOURCC('d', 'O', 'u', 't'),
	kAudioHardwarePropertyDefaultSystemOutputDevice = CA_FOURCC('s', 'O', 'u', 't'),

	kAudioDevicePropertyDeviceNameCFString = kAudioObjectPropertyName,
	kAudioDevicePropertyDeviceUID = CA_FOURCC('u', 'i', 'd', ' '),
	kAudioDevicePropertyTransportType = CA_FOURCC('t', 'r', 'a', 'n'),
	kAudioDevicePropertyDeviceIsAlive = CA_FOURCC('l', 'i', 'v', 'n'),
	kAudioDevicePropertyDeviceIsRunning = CA_FOURCC('g', 'o', 'i', 'n'),
	kAudioDevicePropertyDeviceIsRunningSomewhere = CA_FOURCC('g', 'o', 'n', 'e'),
	kAudioDevicePropertyHogMode = CA_FOURCC('o', 'i', 'n', 'k'),
	kAudioDevicePropertyLatency = CA_FOURCC('l', 't', 'n', 'c'),
	kAudioDevicePropertyStreams = CA_FOURCC('s', 't', 'm', '#'),
	kAudioDevicePropertySafetyOffset = CA_FOURCC('s', 'a', 'f', 't'),
	kAudioDevicePropertyNominalSampleRate = CA_FOURCC('n', 's', 'r', 't'),
	kAudioDevicePropertyAvailableNominalSampleRates = CA_FOURCC('n', 's', 'r', '#'),
	kAudioDevicePropertyBufferFrameSize = CA_FOURCC('f', 's', 'i', 'z'),
	kAudioDevicePropertyBufferFrameSizeRange = CA_FOURCC('f', 's', 'z', '#'),
	kAudioDevicePropertyStreamConfiguration = CA_FOURCC('s', 'l', 'a', 'y'),
	kAudioDevicePropertyStreamFormat = CA_FOURCC('s', 'f', 'm', 't'),

	kAudioDeviceTransportTypeVirtual = CA_FOURCC('v', 'i', 'r', 't'),
	kAudioFormatLinearPCM = CA_FOURCC('l', 'p', 'c', 'm'),
	kAudioFormatFlagIsFloat = (1u << 0),
	kAudioFormatFlagIsPacked = (1u << 3)
};

/* ------------------------------------------------------------------ */
/* Monotonic Host Time                                                 */
/* ------------------------------------------------------------------ */

static mach_timebase_info_data_t g_ca_timebase = { 0, 0 };
static pthread_once_t g_ca_timebase_once = PTHREAD_ONCE_INIT;

static void
ca_init_timebase(void)
{
	if (mach_timebase_info(&g_ca_timebase) != KERN_SUCCESS ||
	    g_ca_timebase.numer == 0 || g_ca_timebase.denom == 0) {
		g_ca_timebase.numer = 1;
		g_ca_timebase.denom = 1;
	}
}

UInt64
AudioGetCurrentHostTime(void)
{
	return (UInt64)mach_absolute_time();
}

UInt64
AudioConvertHostTimeToNanos(UInt64 inHostTime)
{
	pthread_once(&g_ca_timebase_once, ca_init_timebase);
	return (UInt64)(((__uint128_t)inHostTime * g_ca_timebase.numer) /
	    g_ca_timebase.denom);
}

UInt64
AudioConvertNanosToHostTime(UInt64 inNanos)
{
	pthread_once(&g_ca_timebase_once, ca_init_timebase);
	return (UInt64)(((__uint128_t)inNanos * g_ca_timebase.denom) /
	    g_ca_timebase.numer);
}

/* ------------------------------------------------------------------ */
/* HAL Device & Property State                                         */
/* ------------------------------------------------------------------ */

typedef struct CAListenerEntry {
	AudioObjectID objectID;
	AudioObjectPropertyAddress address;
	AudioObjectPropertyListenerProc proc;
	void *clientData;
} CAListenerEntry;

static pthread_mutex_t g_hal_lock = PTHREAD_MUTEX_INITIALIZER;
static AudioDeviceID g_default_output_device = kRavynDefaultOutputDeviceID;
static Float64 g_nominal_sample_rate = 48000.0;
static UInt32 g_buffer_frame_size = 512;
static UInt32 g_device_channels = 2;

static CAListenerEntry *g_listeners = NULL;
static size_t g_listener_count = 0;
static size_t g_listener_cap = 0;

static const AudioValueRange g_supported_sample_rates[] = {
	{ 44100.0, 44100.0 },
	{ 48000.0, 48000.0 },
	{ 96000.0, 96000.0 }
};

static bool
ca_address_matches(const AudioObjectPropertyAddress *registered,
    const AudioObjectPropertyAddress *changed)
{
	if (registered->mSelector != kAudioObjectPropertySelectorWildcard &&
	    registered->mSelector != changed->mSelector)
		return false;
	if (registered->mScope != kAudioObjectPropertyScopeWildcard &&
	    registered->mScope != changed->mScope)
		return false;
	if (registered->mElement != kAudioObjectPropertyElementWildcard &&
	    registered->mElement != changed->mElement)
		return false;
	return true;
}

static void
ca_notify_listeners(AudioObjectID inObjectID, AudioObjectPropertyAddress addr)
{
	CAListenerEntry *snapshot = NULL;
	size_t n = 0;

	pthread_mutex_lock(&g_hal_lock);
	if (g_listener_count > 0) {
		snapshot = (CAListenerEntry *)malloc(g_listener_count * sizeof(CAListenerEntry));
		if (snapshot != NULL) {
			for (size_t i = 0; i < g_listener_count; i++) {
				if (g_listeners[i].objectID == inObjectID &&
				    ca_address_matches(&g_listeners[i].address, &addr)) {
					snapshot[n++] = g_listeners[i];
				}
			}
		}
	}
	pthread_mutex_unlock(&g_hal_lock);

	for (size_t i = 0; i < n; i++) {
		if (snapshot[i].proc != NULL)
			snapshot[i].proc(inObjectID, 1, &addr, snapshot[i].clientData);
	}
	free(snapshot);
}

static bool
ca_is_valid_object(AudioObjectID inObjectID)
{
	return inObjectID == kAudioObjectSystemObject ||
	    inObjectID == kRavynDefaultOutputDeviceID ||
	    inObjectID == kRavynDefaultOutputStreamID;
}

static bool
ca_scope_is_output_or_global(AudioObjectPropertyScope scope)
{
	return scope == kAudioObjectPropertyScopeOutput ||
	    scope == kAudioObjectPropertyScopeGlobal ||
	    scope == kAudioObjectPropertyScopeWildcard;
}

static CFStringRef
ca_copy_cfstring_literal(const char *str)
{
	return CFStringCreateWithCString(kCFAllocatorDefault, str, kCFStringEncodingUTF8);
}

Boolean
AudioObjectHasProperty(AudioObjectID inObjectID,
    const AudioObjectPropertyAddress *inAddress)
{
	if (inAddress == NULL || !ca_is_valid_object(inObjectID))
		return false;

	if (inObjectID == kAudioObjectSystemObject) {
		switch (inAddress->mSelector) {
		case kAudioHardwarePropertyDevices:
		case kAudioHardwarePropertyDefaultOutputDevice:
		case kAudioHardwarePropertyDefaultSystemOutputDevice:
		case kAudioHardwarePropertyDefaultInputDevice:
		case kAudioObjectPropertyName:
			return true;
		default:
			return false;
		}
	}

	if (inObjectID == kRavynDefaultOutputStreamID) {
		switch (inAddress->mSelector) {
		case kAudioDevicePropertyStreamFormat:
		case kAudioDevicePropertyLatency:
			return true;
		default:
			return false;
		}
	}

	/* kRavynDefaultOutputDeviceID */
	switch (inAddress->mSelector) {
	case kAudioDevicePropertyDeviceNameCFString:
	case kAudioObjectPropertyModelName:
	case kAudioObjectPropertyManufacturer:
	case kAudioDevicePropertyDeviceUID:
	case kAudioDevicePropertyTransportType:
	case kAudioDevicePropertyDeviceIsAlive:
	case kAudioDevicePropertyDeviceIsRunning:
	case kAudioDevicePropertyDeviceIsRunningSomewhere:
	case kAudioDevicePropertyHogMode:
	case kAudioDevicePropertyLatency:
	case kAudioDevicePropertySafetyOffset:
	case kAudioDevicePropertyNominalSampleRate:
	case kAudioDevicePropertyAvailableNominalSampleRates:
	case kAudioDevicePropertyBufferFrameSize:
	case kAudioDevicePropertyBufferFrameSizeRange:
	case kAudioDevicePropertyStreamConfiguration:
	case kAudioDevicePropertyStreams:
	case kAudioDevicePropertyStreamFormat:
		return true;
	default:
		return false;
	}
}

OSStatus
AudioObjectGetPropertyDataSize(AudioObjectID inObjectID,
    const AudioObjectPropertyAddress *inAddress,
    UInt32 inQualifierDataSize,
    const void *inQualifierData,
    UInt32 *outDataSize)
{
	(void)inQualifierDataSize;
	(void)inQualifierData;

	if (inAddress == NULL || outDataSize == NULL)
		return kAudioHardwareBadPropertySizeError;
	if (!ca_is_valid_object(inObjectID))
		return kAudioHardwareBadObjectError;

	if (inObjectID == kAudioObjectSystemObject) {
		switch (inAddress->mSelector) {
		case kAudioHardwarePropertyDevices:
			*outDataSize = (UInt32)sizeof(AudioDeviceID);
			return kAudioHardwareNoError;
		case kAudioHardwarePropertyDefaultOutputDevice:
		case kAudioHardwarePropertyDefaultSystemOutputDevice:
		case kAudioHardwarePropertyDefaultInputDevice:
			*outDataSize = (UInt32)sizeof(AudioDeviceID);
			return kAudioHardwareNoError;
		case kAudioObjectPropertyName:
			*outDataSize = (UInt32)sizeof(CFStringRef);
			return kAudioHardwareNoError;
		default:
			return kAudioHardwareUnknownPropertyError;
		}
	}

	if (inObjectID == kRavynDefaultOutputStreamID) {
		switch (inAddress->mSelector) {
		case kAudioDevicePropertyStreamFormat:
			*outDataSize = (UInt32)sizeof(AudioStreamBasicDescription);
			return kAudioHardwareNoError;
		case kAudioDevicePropertyLatency:
			*outDataSize = (UInt32)sizeof(UInt32);
			return kAudioHardwareNoError;
		default:
			return kAudioHardwareUnknownPropertyError;
		}
	}

	/* kRavynDefaultOutputDeviceID */
	switch (inAddress->mSelector) {
	case kAudioDevicePropertyDeviceNameCFString:
	case kAudioObjectPropertyModelName:
	case kAudioObjectPropertyManufacturer:
	case kAudioDevicePropertyDeviceUID:
		*outDataSize = (UInt32)sizeof(CFStringRef);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyStreamConfiguration:
		if (inAddress->mScope == kAudioObjectPropertyScopeInput)
			*outDataSize = (UInt32)offsetof(AudioBufferList, mBuffers);
		else
			*outDataSize = (UInt32)sizeof(AudioBufferList);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyStreams:
		if (inAddress->mScope == kAudioObjectPropertyScopeInput)
			*outDataSize = 0;
		else
			*outDataSize = (UInt32)sizeof(AudioStreamID);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyNominalSampleRate:
		*outDataSize = (UInt32)sizeof(Float64);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyAvailableNominalSampleRates:
		*outDataSize = (UInt32)sizeof(g_supported_sample_rates);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyBufferFrameSizeRange:
		*outDataSize = (UInt32)sizeof(AudioValueRange);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyLatency:
	case kAudioDevicePropertySafetyOffset:
	case kAudioDevicePropertyBufferFrameSize:
	case kAudioDevicePropertyTransportType:
	case kAudioDevicePropertyDeviceIsAlive:
	case kAudioDevicePropertyDeviceIsRunning:
	case kAudioDevicePropertyDeviceIsRunningSomewhere:
		*outDataSize = (UInt32)sizeof(UInt32);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyHogMode:
		*outDataSize = (UInt32)sizeof(pid_t);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyStreamFormat:
		*outDataSize = (UInt32)sizeof(AudioStreamBasicDescription);
		return kAudioHardwareNoError;
	default:
		return kAudioHardwareUnknownPropertyError;
	}
}

OSStatus
AudioObjectGetPropertyData(AudioObjectID inObjectID,
    const AudioObjectPropertyAddress *inAddress,
    UInt32 inQualifierDataSize,
    const void *inQualifierData,
    UInt32 *ioDataSize,
    void *outData)
{
	(void)inQualifierDataSize;
	(void)inQualifierData;

	if (inAddress == NULL || ioDataSize == NULL || outData == NULL)
		return kAudioHardwareBadPropertySizeError;
	if (!ca_is_valid_object(inObjectID))
		return kAudioHardwareBadObjectError;

	if (inObjectID == kAudioObjectSystemObject) {
		switch (inAddress->mSelector) {
		case kAudioHardwarePropertyDevices:
			if (*ioDataSize < sizeof(AudioDeviceID))
				return kAudioHardwareBadPropertySizeError;
			pthread_mutex_lock(&g_hal_lock);
			*(AudioDeviceID *)outData = g_default_output_device;
			pthread_mutex_unlock(&g_hal_lock);
			*ioDataSize = (UInt32)sizeof(AudioDeviceID);
			return kAudioHardwareNoError;
		case kAudioHardwarePropertyDefaultOutputDevice:
		case kAudioHardwarePropertyDefaultSystemOutputDevice:
			if (*ioDataSize < sizeof(AudioDeviceID))
				return kAudioHardwareBadPropertySizeError;
			pthread_mutex_lock(&g_hal_lock);
			*(AudioDeviceID *)outData = g_default_output_device;
			pthread_mutex_unlock(&g_hal_lock);
			*ioDataSize = (UInt32)sizeof(AudioDeviceID);
			return kAudioHardwareNoError;
		case kAudioHardwarePropertyDefaultInputDevice:
			if (*ioDataSize < sizeof(AudioDeviceID))
				return kAudioHardwareBadPropertySizeError;
			*(AudioDeviceID *)outData = kAudioObjectUnknown;
			*ioDataSize = (UInt32)sizeof(AudioDeviceID);
			return kAudioHardwareNoError;
		case kAudioObjectPropertyName:
			if (*ioDataSize < sizeof(CFStringRef))
				return kAudioHardwareBadPropertySizeError;
			*(CFStringRef *)outData = ca_copy_cfstring_literal("System Audio");
			*ioDataSize = (UInt32)sizeof(CFStringRef);
			return kAudioHardwareNoError;
		default:
			return kAudioHardwareUnknownPropertyError;
		}
	}

	if (inObjectID == kRavynDefaultOutputStreamID) {
		switch (inAddress->mSelector) {
		case kAudioDevicePropertyStreamFormat: {
			if (*ioDataSize < sizeof(AudioStreamBasicDescription))
				return kAudioHardwareBadPropertySizeError;
			AudioStreamBasicDescription *asbd = (AudioStreamBasicDescription *)outData;
			pthread_mutex_lock(&g_hal_lock);
			asbd->mSampleRate = g_nominal_sample_rate;
			asbd->mChannelsPerFrame = g_device_channels;
			pthread_mutex_unlock(&g_hal_lock);
			asbd->mFormatID = kAudioFormatLinearPCM;
			asbd->mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
			asbd->mBitsPerChannel = 32;
			asbd->mFramesPerPacket = 1;
			asbd->mBytesPerFrame = asbd->mChannelsPerFrame * sizeof(Float32);
			asbd->mBytesPerPacket = asbd->mBytesPerFrame;
			asbd->mReserved = 0;
			*ioDataSize = (UInt32)sizeof(AudioStreamBasicDescription);
			return kAudioHardwareNoError;
		}
		case kAudioDevicePropertyLatency:
			if (*ioDataSize < sizeof(UInt32))
				return kAudioHardwareBadPropertySizeError;
			*(UInt32 *)outData = 256;
			*ioDataSize = (UInt32)sizeof(UInt32);
			return kAudioHardwareNoError;
		default:
			return kAudioHardwareUnknownPropertyError;
		}
	}

	/* kRavynDefaultOutputDeviceID */
	switch (inAddress->mSelector) {
	case kAudioDevicePropertyDeviceNameCFString:
		if (*ioDataSize < sizeof(CFStringRef))
			return kAudioHardwareBadPropertySizeError;
		*(CFStringRef *)outData = ca_copy_cfstring_literal("ravynOS Default Audio Output");
		*ioDataSize = (UInt32)sizeof(CFStringRef);
		return kAudioHardwareNoError;
	case kAudioObjectPropertyModelName:
		if (*ioDataSize < sizeof(CFStringRef))
			return kAudioHardwareBadPropertySizeError;
		*(CFStringRef *)outData = ca_copy_cfstring_literal("ravynOS Virtual Audio Device");
		*ioDataSize = (UInt32)sizeof(CFStringRef);
		return kAudioHardwareNoError;
	case kAudioObjectPropertyManufacturer:
		if (*ioDataSize < sizeof(CFStringRef))
			return kAudioHardwareBadPropertySizeError;
		*(CFStringRef *)outData = ca_copy_cfstring_literal("ravynOS");
		*ioDataSize = (UInt32)sizeof(CFStringRef);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyDeviceUID:
		if (*ioDataSize < sizeof(CFStringRef))
			return kAudioHardwareBadPropertySizeError;
		*(CFStringRef *)outData = ca_copy_cfstring_literal("ravynos-default-output-0");
		*ioDataSize = (UInt32)sizeof(CFStringRef);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyStreamConfiguration: {
		AudioBufferList *abl = (AudioBufferList *)outData;
		if (inAddress->mScope == kAudioObjectPropertyScopeInput) {
			UInt32 need = (UInt32)offsetof(AudioBufferList, mBuffers);
			if (*ioDataSize < need)
				return kAudioHardwareBadPropertySizeError;
			abl->mNumberBuffers = 0;
			*ioDataSize = need;
			return kAudioHardwareNoError;
		}
		if (!ca_scope_is_output_or_global(inAddress->mScope))
			return kAudioHardwareUnknownPropertyError;
		if (*ioDataSize < sizeof(AudioBufferList))
			return kAudioHardwareBadPropertySizeError;
		pthread_mutex_lock(&g_hal_lock);
		UInt32 channels = g_device_channels;
		pthread_mutex_unlock(&g_hal_lock);
		abl->mNumberBuffers = 1;
		abl->mBuffers[0].mNumberChannels = channels;
		abl->mBuffers[0].mDataByteSize = 0;
		abl->mBuffers[0].mData = NULL;
		*ioDataSize = (UInt32)sizeof(AudioBufferList);
		return kAudioHardwareNoError;
	}
	case kAudioDevicePropertyStreams:
		if (inAddress->mScope == kAudioObjectPropertyScopeInput) {
			*ioDataSize = 0;
			return kAudioHardwareNoError;
		}
		if (*ioDataSize < sizeof(AudioStreamID))
			return kAudioHardwareBadPropertySizeError;
		*(AudioStreamID *)outData = kRavynDefaultOutputStreamID;
		*ioDataSize = (UInt32)sizeof(AudioStreamID);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyNominalSampleRate:
		if (*ioDataSize < sizeof(Float64))
			return kAudioHardwareBadPropertySizeError;
		pthread_mutex_lock(&g_hal_lock);
		*(Float64 *)outData = g_nominal_sample_rate;
		pthread_mutex_unlock(&g_hal_lock);
		*ioDataSize = (UInt32)sizeof(Float64);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyAvailableNominalSampleRates: {
		UInt32 avail = *ioDataSize;
		UInt32 total = (UInt32)sizeof(g_supported_sample_rates);
		if (avail < sizeof(AudioValueRange))
			return kAudioHardwareBadPropertySizeError;
		UInt32 copyBytes = (avail < total) ?
		    (avail - (avail % (UInt32)sizeof(AudioValueRange))) : total;
		memcpy(outData, g_supported_sample_rates, copyBytes);
		*ioDataSize = copyBytes;
		return kAudioHardwareNoError;
	}
	case kAudioDevicePropertyLatency:
		if (*ioDataSize < sizeof(UInt32))
			return kAudioHardwareBadPropertySizeError;
		*(UInt32 *)outData = 256;
		*ioDataSize = (UInt32)sizeof(UInt32);
		return kAudioHardwareNoError;
	case kAudioDevicePropertySafetyOffset:
		if (*ioDataSize < sizeof(UInt32))
			return kAudioHardwareBadPropertySizeError;
		*(UInt32 *)outData = 64;
		*ioDataSize = (UInt32)sizeof(UInt32);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyBufferFrameSize:
		if (*ioDataSize < sizeof(UInt32))
			return kAudioHardwareBadPropertySizeError;
		pthread_mutex_lock(&g_hal_lock);
		*(UInt32 *)outData = g_buffer_frame_size;
		pthread_mutex_unlock(&g_hal_lock);
		*ioDataSize = (UInt32)sizeof(UInt32);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyBufferFrameSizeRange: {
		if (*ioDataSize < sizeof(AudioValueRange))
			return kAudioHardwareBadPropertySizeError;
		AudioValueRange *range = (AudioValueRange *)outData;
		range->mMinimum = 64.0;
		range->mMaximum = 4096.0;
		*ioDataSize = (UInt32)sizeof(AudioValueRange);
		return kAudioHardwareNoError;
	}
	case kAudioDevicePropertyDeviceIsAlive:
		if (*ioDataSize < sizeof(UInt32))
			return kAudioHardwareBadPropertySizeError;
		*(UInt32 *)outData = 1;
		*ioDataSize = (UInt32)sizeof(UInt32);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyDeviceIsRunning:
	case kAudioDevicePropertyDeviceIsRunningSomewhere:
		if (*ioDataSize < sizeof(UInt32))
			return kAudioHardwareBadPropertySizeError;
		*(UInt32 *)outData = 0;
		*ioDataSize = (UInt32)sizeof(UInt32);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyTransportType:
		if (*ioDataSize < sizeof(UInt32))
			return kAudioHardwareBadPropertySizeError;
		*(UInt32 *)outData = kAudioDeviceTransportTypeVirtual;
		*ioDataSize = (UInt32)sizeof(UInt32);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyHogMode:
		if (*ioDataSize < sizeof(pid_t))
			return kAudioHardwareBadPropertySizeError;
		*(pid_t *)outData = -1;
		*ioDataSize = (UInt32)sizeof(pid_t);
		return kAudioHardwareNoError;
	case kAudioDevicePropertyStreamFormat: {
		if (*ioDataSize < sizeof(AudioStreamBasicDescription))
			return kAudioHardwareBadPropertySizeError;
		AudioStreamBasicDescription *asbd = (AudioStreamBasicDescription *)outData;
		pthread_mutex_lock(&g_hal_lock);
		asbd->mSampleRate = g_nominal_sample_rate;
		asbd->mChannelsPerFrame = g_device_channels;
		pthread_mutex_unlock(&g_hal_lock);
		asbd->mFormatID = kAudioFormatLinearPCM;
		asbd->mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
		asbd->mBitsPerChannel = 32;
		asbd->mFramesPerPacket = 1;
		asbd->mBytesPerFrame = asbd->mChannelsPerFrame * sizeof(Float32);
		asbd->mBytesPerPacket = asbd->mBytesPerFrame;
		asbd->mReserved = 0;
		*ioDataSize = (UInt32)sizeof(AudioStreamBasicDescription);
		return kAudioHardwareNoError;
	}
	default:
		return kAudioHardwareUnknownPropertyError;
	}
}

OSStatus
AudioObjectSetPropertyData(AudioObjectID inObjectID,
    const AudioObjectPropertyAddress *inAddress,
    UInt32 inQualifierDataSize,
    const void *inQualifierData,
    UInt32 inDataSize,
    const void *inData)
{
	(void)inQualifierDataSize;
	(void)inQualifierData;

	if (inAddress == NULL || inData == NULL)
		return kAudioHardwareBadPropertySizeError;
	if (!ca_is_valid_object(inObjectID))
		return kAudioHardwareBadObjectError;

	if (inObjectID == kAudioObjectSystemObject) {
		if (inAddress->mSelector == kAudioHardwarePropertyDefaultOutputDevice ||
		    inAddress->mSelector == kAudioHardwarePropertyDefaultSystemOutputDevice) {
			if (inDataSize < sizeof(AudioDeviceID))
				return kAudioHardwareBadPropertySizeError;
			AudioDeviceID dev = *(const AudioDeviceID *)inData;
			if (dev != kRavynDefaultOutputDeviceID)
				return kAudioHardwareBadDeviceError;
			pthread_mutex_lock(&g_hal_lock);
			bool changed = (g_default_output_device != dev);
			g_default_output_device = dev;
			pthread_mutex_unlock(&g_hal_lock);
			if (changed)
				ca_notify_listeners(inObjectID, *inAddress);
			return kAudioHardwareNoError;
		}
		return kAudioHardwareUnsupportedOperationError;
	}

	if (inObjectID == kRavynDefaultOutputDeviceID || inObjectID == kRavynDefaultOutputStreamID) {
		if (inAddress->mSelector == kAudioDevicePropertyNominalSampleRate) {
			if (inDataSize < sizeof(Float64))
				return kAudioHardwareBadPropertySizeError;
			Float64 rate = *(const Float64 *)inData;
			if (rate < 8000.0 || rate > 192000.0)
				return kAudioHardwareIllegalOperationError;
			pthread_mutex_lock(&g_hal_lock);
			bool changed = (g_nominal_sample_rate != rate);
			g_nominal_sample_rate = rate;
			pthread_mutex_unlock(&g_hal_lock);
			if (changed)
				ca_notify_listeners(inObjectID, *inAddress);
			return kAudioHardwareNoError;
		}
		if (inAddress->mSelector == kAudioDevicePropertyBufferFrameSize) {
			if (inDataSize < sizeof(UInt32))
				return kAudioHardwareBadPropertySizeError;
			UInt32 frames = *(const UInt32 *)inData;
			if (frames < 64)
				frames = 64;
			if (frames > 4096)
				frames = 4096;
			pthread_mutex_lock(&g_hal_lock);
			bool changed = (g_buffer_frame_size != frames);
			g_buffer_frame_size = frames;
			pthread_mutex_unlock(&g_hal_lock);
			if (changed)
				ca_notify_listeners(inObjectID, *inAddress);
			return kAudioHardwareNoError;
		}
		if (inAddress->mSelector == kAudioDevicePropertyStreamFormat) {
			if (inDataSize < sizeof(AudioStreamBasicDescription))
				return kAudioHardwareBadPropertySizeError;
			const AudioStreamBasicDescription *asbd =
			    (const AudioStreamBasicDescription *)inData;
			if (asbd->mFormatID != kAudioFormatLinearPCM ||
			    asbd->mSampleRate < 8000.0 || asbd->mSampleRate > 192000.0)
				return kAudioHardwareIllegalOperationError;
			pthread_mutex_lock(&g_hal_lock);
			g_nominal_sample_rate = asbd->mSampleRate;
			if (asbd->mChannelsPerFrame >= 1 && asbd->mChannelsPerFrame <= 8)
				g_device_channels = asbd->mChannelsPerFrame;
			pthread_mutex_unlock(&g_hal_lock);
			ca_notify_listeners(inObjectID, *inAddress);
			return kAudioHardwareNoError;
		}
		if (inAddress->mSelector == kAudioDevicePropertyHogMode) {
			return kAudioHardwareNoError;
		}
	}

	return kAudioHardwareUnsupportedOperationError;
}

OSStatus
AudioObjectAddPropertyListener(AudioObjectID inObjectID,
    const AudioObjectPropertyAddress *inAddress,
    AudioObjectPropertyListenerProc inListener,
    void *inClientData)
{
	if (!ca_is_valid_object(inObjectID))
		return kAudioHardwareBadObjectError;
	if (inAddress == NULL || inListener == NULL)
		return kAudioHardwareIllegalOperationError;

	pthread_mutex_lock(&g_hal_lock);
	for (size_t i = 0; i < g_listener_count; i++) {
		if (g_listeners[i].objectID == inObjectID &&
		    g_listeners[i].proc == inListener &&
		    g_listeners[i].clientData == inClientData &&
		    g_listeners[i].address.mSelector == inAddress->mSelector &&
		    g_listeners[i].address.mScope == inAddress->mScope &&
		    g_listeners[i].address.mElement == inAddress->mElement) {
			pthread_mutex_unlock(&g_hal_lock);
			return kAudioHardwareNoError;
		}
	}

	if (g_listener_count == g_listener_cap) {
		size_t newCap = (g_listener_cap == 0) ? 8 : g_listener_cap * 2;
		CAListenerEntry *next = (CAListenerEntry *)realloc(g_listeners,
		    newCap * sizeof(CAListenerEntry));
		if (next == NULL) {
			pthread_mutex_unlock(&g_hal_lock);
			return kAudioHardwareUnspecifiedError;
		}
		g_listeners = next;
		g_listener_cap = newCap;
	}

	g_listeners[g_listener_count].objectID = inObjectID;
	g_listeners[g_listener_count].address = *inAddress;
	g_listeners[g_listener_count].proc = inListener;
	g_listeners[g_listener_count].clientData = inClientData;
	g_listener_count++;
	pthread_mutex_unlock(&g_hal_lock);
	return kAudioHardwareNoError;
}

OSStatus
AudioObjectRemovePropertyListener(AudioObjectID inObjectID,
    const AudioObjectPropertyAddress *inAddress,
    AudioObjectPropertyListenerProc inListener,
    void *inClientData)
{
	if (!ca_is_valid_object(inObjectID))
		return kAudioHardwareBadObjectError;
	if (inAddress == NULL || inListener == NULL)
		return kAudioHardwareIllegalOperationError;

	pthread_mutex_lock(&g_hal_lock);
	for (size_t i = 0; i < g_listener_count; i++) {
		if (g_listeners[i].objectID == inObjectID &&
		    g_listeners[i].proc == inListener &&
		    g_listeners[i].clientData == inClientData &&
		    g_listeners[i].address.mSelector == inAddress->mSelector &&
		    g_listeners[i].address.mScope == inAddress->mScope &&
		    g_listeners[i].address.mElement == inAddress->mElement) {
			g_listeners[i] = g_listeners[g_listener_count - 1];
			g_listener_count--;
			break;
		}
	}
	pthread_mutex_unlock(&g_hal_lock);
	return kAudioHardwareNoError;
}
