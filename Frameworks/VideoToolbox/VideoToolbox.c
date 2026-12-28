/*
 * VideoToolbox -- CFRuntime-backed compression/decompression session and
 * property runtime for ravynOS.
 */

#include <CoreFoundation/CoreFoundation.h>
#include "CFRuntime.h"
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#define VT_EXPORT __attribute__((visibility("default")))

/* ------------------------------------------------------------------ */
/* VideoToolbox / CoreMedia ABI Types                                  */
/* ------------------------------------------------------------------ */

typedef uint32_t CMVideoCodecType;
typedef CFTypeRef VTSessionRef;
typedef struct OpaqueVTCompressionSession *VTCompressionSessionRef;
typedef struct OpaqueVTDecompressionSession *VTDecompressionSessionRef;
typedef const struct opaqueCMFormatDescription *CMVideoFormatDescriptionRef;
typedef struct opaqueCMSampleBuffer *CMSampleBufferRef;
typedef struct __CVPixelBuffer *CVImageBufferRef;

typedef uint32_t VTEncodeInfoFlags;
typedef uint32_t VTDecodeFrameFlags;
typedef uint32_t VTDecodeInfoFlags;

#pragma pack(push, 4)

typedef struct {
	int64_t value;
	int32_t timescale;
	uint32_t flags;
	int64_t epoch;
} CMTime;

#pragma pack(pop)

enum {
	kVTPropertyNotSupportedErr = -12900,
	kVTPropertyReadOnlyErr = -12901,
	kVTParameterErr = -12902,
	kVTInvalidSessionErr = -12903,
	kVTAllocationFailedErr = -12904,
	kVTPixelTransferNotSupportedErr = -12905,
	kVTCouldNotFindVideoDecoderErr = -12906,
	kVTCouldNotCreateInstanceErr = -12907,
	kVTCouldNotFindVideoEncoderErr = -12908
};

typedef void (*VTCompressionOutputCallback)(
	void *outputCallbackRefCon,
	void *sourceFrameRefCon,
	OSStatus status,
	VTEncodeInfoFlags infoFlags,
	CMSampleBufferRef sampleBuffer);

typedef void (*VTDecompressionOutputCallback)(
	void *decompressionOutputRefCon,
	void *sourceFrameRefCon,
	OSStatus status,
	VTDecodeInfoFlags infoFlags,
	CVImageBufferRef imageBuffer,
	CMTime presentationTimeStamp,
	CMTime presentationDuration);

typedef struct VTDecompressionOutputCallbackRecord {
	VTDecompressionOutputCallback decompressionOutputCallback;
	void *decompressionOutputRefCon;
} VTDecompressionOutputCallbackRecord;

/* ------------------------------------------------------------------ */
/* Exported Property & Profile Constants                               */
/* ------------------------------------------------------------------ */

VT_EXPORT CFStringRef kVTCompressionPropertyKey_AllowFrameReordering = NULL;
VT_EXPORT CFStringRef kVTCompressionPropertyKey_AverageBitRate = NULL;
VT_EXPORT CFStringRef kVTCompressionPropertyKey_MaxKeyFrameInterval = NULL;
VT_EXPORT CFStringRef kVTCompressionPropertyKey_ProfileLevel = NULL;
VT_EXPORT CFStringRef kVTCompressionPropertyKey_RealTime = NULL;
VT_EXPORT CFStringRef kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder = NULL;
VT_EXPORT CFStringRef kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder = NULL;
VT_EXPORT CFStringRef kVTEncodeFrameOptionKey_ForceKeyFrame = NULL;
VT_EXPORT CFStringRef kVTProfileLevel_H264_Baseline_AutoLevel = NULL;
VT_EXPORT CFStringRef kVTProfileLevel_H264_Main_AutoLevel = NULL;
VT_EXPORT CFStringRef kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder = NULL;
VT_EXPORT CFStringRef kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder = NULL;

static pthread_once_t sVTInitKeysOnce = PTHREAD_ONCE_INIT;

static void
vt_init_keys(void)
{
	struct {
		CFStringRef *slot;
		const char *text;
	} table[] = {
		{ &kVTCompressionPropertyKey_AllowFrameReordering, "AllowFrameReordering" },
		{ &kVTCompressionPropertyKey_AverageBitRate, "AverageBitRate" },
		{ &kVTCompressionPropertyKey_MaxKeyFrameInterval, "MaxKeyFrameInterval" },
		{ &kVTCompressionPropertyKey_ProfileLevel, "ProfileLevel" },
		{ &kVTCompressionPropertyKey_RealTime, "RealTime" },
		{ &kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, "UsingHardwareAcceleratedVideoEncoder" },
		{ &kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, "UsingHardwareAcceleratedVideoDecoder" },
		{ &kVTEncodeFrameOptionKey_ForceKeyFrame, "ForceKeyFrame" },
		{ &kVTProfileLevel_H264_Baseline_AutoLevel, "H264_Baseline_AutoLevel" },
		{ &kVTProfileLevel_H264_Main_AutoLevel, "H264_Main_AutoLevel" },
		{ &kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder, "EnableHardwareAcceleratedVideoDecoder" },
		{ &kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder, "EnableHardwareAcceleratedVideoEncoder" },
	};
	for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
		if (*table[i].slot == NULL) {
			*table[i].slot = CFStringCreateWithCString(
				kCFAllocatorDefault, table[i].text, kCFStringEncodingUTF8);
		}
	}
}

__attribute__((constructor))
static void
vt_module_init(void)
{
	pthread_once(&sVTInitKeysOnce, vt_init_keys);
}

static inline void
vt_ensure_keys(void)
{
	pthread_once(&sVTInitKeysOnce, vt_init_keys);
}

/* ------------------------------------------------------------------ */
/* Session Structs & CFRuntime Registration                            */
/* ------------------------------------------------------------------ */

struct OpaqueVTCompressionSession {
	CFRuntimeBase base;
	pthread_mutex_t lock;
	int32_t width;
	int32_t height;
	CMVideoCodecType codecType;
	CFDictionaryRef encoderSpecification;
	CFDictionaryRef sourceImageBufferAttributes;
	CFAllocatorRef compressedDataAllocator;
	VTCompressionOutputCallback outputCallback;
	void *outputCallbackRefCon;
	CFMutableDictionaryRef properties;
	Boolean invalidated;
};

struct OpaqueVTDecompressionSession {
	CFRuntimeBase base;
	pthread_mutex_t lock;
	CMVideoFormatDescriptionRef videoFormatDescription;
	CFDictionaryRef videoDecoderSpecification;
	CFDictionaryRef destinationImageBufferAttributes;
	VTDecompressionOutputCallbackRecord outputCallbackRecord;
	CFMutableDictionaryRef properties;
	Boolean invalidated;
};

static CFTypeID kVTCompressionSessionTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t kVTCompressionSessionOnce = PTHREAD_ONCE_INIT;

static CFTypeID kVTDecompressionSessionTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t kVTDecompressionSessionOnce = PTHREAD_ONCE_INIT;

static void
VTCompressionSessionFinalize(CFTypeRef cf)
{
	struct OpaqueVTCompressionSession *s = (struct OpaqueVTCompressionSession *)cf;
	if (s->encoderSpecification) {
		CFRelease(s->encoderSpecification);
		s->encoderSpecification = NULL;
	}
	if (s->sourceImageBufferAttributes) {
		CFRelease(s->sourceImageBufferAttributes);
		s->sourceImageBufferAttributes = NULL;
	}
	if (s->compressedDataAllocator) {
		CFRelease(s->compressedDataAllocator);
		s->compressedDataAllocator = NULL;
	}
	if (s->properties) {
		CFRelease(s->properties);
		s->properties = NULL;
	}
	pthread_mutex_destroy(&s->lock);
}

static void
VTDecompressionSessionFinalize(CFTypeRef cf)
{
	struct OpaqueVTDecompressionSession *s = (struct OpaqueVTDecompressionSession *)cf;
	if (s->videoFormatDescription) {
		CFRelease(s->videoFormatDescription);
		s->videoFormatDescription = NULL;
	}
	if (s->videoDecoderSpecification) {
		CFRelease(s->videoDecoderSpecification);
		s->videoDecoderSpecification = NULL;
	}
	if (s->destinationImageBufferAttributes) {
		CFRelease(s->destinationImageBufferAttributes);
		s->destinationImageBufferAttributes = NULL;
	}
	if (s->properties) {
		CFRelease(s->properties);
		s->properties = NULL;
	}
	pthread_mutex_destroy(&s->lock);
}

static const CFRuntimeClass kVTCompressionSessionClass = {
	0,
	"VTCompressionSession",
	NULL,
	NULL,
	VTCompressionSessionFinalize,
	NULL,
	NULL,
	NULL,
	NULL
};

static const CFRuntimeClass kVTDecompressionSessionClass = {
	0,
	"VTDecompressionSession",
	NULL,
	NULL,
	VTDecompressionSessionFinalize,
	NULL,
	NULL,
	NULL,
	NULL
};

static void
VTCompressionSessionRegister(void)
{
	kVTCompressionSessionTypeID = _CFRuntimeRegisterClass(&kVTCompressionSessionClass);
}

static void
VTDecompressionSessionRegister(void)
{
	kVTDecompressionSessionTypeID = _CFRuntimeRegisterClass(&kVTDecompressionSessionClass);
}

VT_EXPORT CFTypeID
VTCompressionSessionGetTypeID(void)
{
	pthread_once(&kVTCompressionSessionOnce, VTCompressionSessionRegister);
	return kVTCompressionSessionTypeID;
}

VT_EXPORT CFTypeID
VTDecompressionSessionGetTypeID(void)
{
	pthread_once(&kVTDecompressionSessionOnce, VTDecompressionSessionRegister);
	return kVTDecompressionSessionTypeID;
}

/* ------------------------------------------------------------------ */
/* VTCompressionSession                                                */
/* ------------------------------------------------------------------ */

VT_EXPORT OSStatus
VTCompressionSessionCreate(
	CFAllocatorRef allocator,
	int32_t width,
	int32_t height,
	CMVideoCodecType codecType,
	CFDictionaryRef encoderSpecification,
	CFDictionaryRef sourceImageBufferAttributes,
	CFAllocatorRef compressedDataAllocator,
	VTCompressionOutputCallback outputCallback,
	void *outputCallbackRefCon,
	VTCompressionSessionRef *compressionSessionOut)
{
	if (!compressionSessionOut || width <= 0 || height <= 0) {
		if (compressionSessionOut) *compressionSessionOut = NULL;
		return kVTParameterErr;
	}
	*compressionSessionOut = NULL;
	vt_ensure_keys();

	CFAllocatorRef alloc = allocator ? allocator : kCFAllocatorDefault;
	CFIndex extra = (CFIndex)(sizeof(struct OpaqueVTCompressionSession) - sizeof(CFRuntimeBase));
	struct OpaqueVTCompressionSession *s = (struct OpaqueVTCompressionSession *)_CFRuntimeCreateInstance(
		alloc, VTCompressionSessionGetTypeID(), extra, NULL);
	if (!s) {
		return kVTAllocationFailedErr;
	}
	memset(((char *)s) + sizeof(CFRuntimeBase), 0, (size_t)extra);
	pthread_mutex_init(&s->lock, NULL);

	s->properties = CFDictionaryCreateMutable(
		alloc, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	if (!s->properties) {
		CFRelease(s);
		return kVTAllocationFailedErr;
	}

	s->width = width;
	s->height = height;
	s->codecType = codecType;
	if (encoderSpecification) {
		s->encoderSpecification = CFDictionaryCreateCopy(alloc, encoderSpecification);
	}
	if (sourceImageBufferAttributes) {
		s->sourceImageBufferAttributes = CFDictionaryCreateCopy(alloc, sourceImageBufferAttributes);
	}
	if (compressedDataAllocator) {
		s->compressedDataAllocator = (CFAllocatorRef)CFRetain(compressedDataAllocator);
	}
	s->outputCallback = outputCallback;
	s->outputCallbackRefCon = outputCallbackRefCon;

	if (kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder) {
		CFDictionarySetValue(
			s->properties,
			kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder,
			kCFBooleanFalse);
	}

	*compressionSessionOut = s;
	return 0;
}

VT_EXPORT OSStatus
VTCompressionSessionEncodeFrame(
	VTCompressionSessionRef session,
	CVImageBufferRef imageBuffer,
	CMTime presentationTimeStamp,
	CMTime duration,
	CFDictionaryRef frameProperties,
	void *sourceFrameRefcon,
	VTEncodeInfoFlags *infoFlagsOut)
{
	(void)presentationTimeStamp;
	(void)duration;
	(void)frameProperties;
	(void)sourceFrameRefcon;

	if (infoFlagsOut) {
		*infoFlagsOut = 0;
	}
	if (!session || CFGetTypeID(session) != VTCompressionSessionGetTypeID() || !imageBuffer) {
		return kVTParameterErr;
	}
	pthread_mutex_lock(&session->lock);
	Boolean invalidated = session->invalidated;
	pthread_mutex_unlock(&session->lock);
	if (invalidated) {
		return kVTInvalidSessionErr;
	}
	return kVTCouldNotFindVideoEncoderErr;
}

VT_EXPORT OSStatus
VTCompressionSessionCompleteFrames(
	VTCompressionSessionRef session,
	CMTime completeUntilPresentationTimeStamp)
{
	(void)completeUntilPresentationTimeStamp;

	if (!session || CFGetTypeID(session) != VTCompressionSessionGetTypeID()) {
		return kVTParameterErr;
	}
	pthread_mutex_lock(&session->lock);
	Boolean invalidated = session->invalidated;
	pthread_mutex_unlock(&session->lock);
	if (invalidated) {
		return kVTInvalidSessionErr;
	}
	return 0;
}

VT_EXPORT void
VTCompressionSessionInvalidate(VTCompressionSessionRef session)
{
	if (!session || CFGetTypeID(session) != VTCompressionSessionGetTypeID()) {
		return;
	}
	pthread_mutex_lock(&session->lock);
	session->invalidated = true;
	session->outputCallback = NULL;
	session->outputCallbackRefCon = NULL;
	pthread_mutex_unlock(&session->lock);
}

/* ------------------------------------------------------------------ */
/* VTDecompressionSession                                              */
/* ------------------------------------------------------------------ */

VT_EXPORT OSStatus
VTDecompressionSessionCreate(
	CFAllocatorRef allocator,
	CMVideoFormatDescriptionRef videoFormatDescription,
	CFDictionaryRef videoDecoderSpecification,
	CFDictionaryRef destinationImageBufferAttributes,
	const VTDecompressionOutputCallbackRecord *outputCallback,
	VTDecompressionSessionRef *decompressionSessionOut)
{
	if (!decompressionSessionOut || !videoFormatDescription) {
		if (decompressionSessionOut) *decompressionSessionOut = NULL;
		return kVTParameterErr;
	}
	*decompressionSessionOut = NULL;
	vt_ensure_keys();

	CFAllocatorRef alloc = allocator ? allocator : kCFAllocatorDefault;
	CFIndex extra = (CFIndex)(sizeof(struct OpaqueVTDecompressionSession) - sizeof(CFRuntimeBase));
	struct OpaqueVTDecompressionSession *s = (struct OpaqueVTDecompressionSession *)_CFRuntimeCreateInstance(
		alloc, VTDecompressionSessionGetTypeID(), extra, NULL);
	if (!s) {
		return kVTAllocationFailedErr;
	}
	memset(((char *)s) + sizeof(CFRuntimeBase), 0, (size_t)extra);
	pthread_mutex_init(&s->lock, NULL);

	s->properties = CFDictionaryCreateMutable(
		alloc, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	if (!s->properties) {
		CFRelease(s);
		return kVTAllocationFailedErr;
	}

	s->videoFormatDescription = (CMVideoFormatDescriptionRef)CFRetain(videoFormatDescription);
	if (videoDecoderSpecification) {
		s->videoDecoderSpecification = CFDictionaryCreateCopy(alloc, videoDecoderSpecification);
	}
	if (destinationImageBufferAttributes) {
		s->destinationImageBufferAttributes = CFDictionaryCreateCopy(alloc, destinationImageBufferAttributes);
	}
	if (outputCallback) {
		s->outputCallbackRecord = *outputCallback;
	}

	if (kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder) {
		CFDictionarySetValue(
			s->properties,
			kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
			kCFBooleanFalse);
	}

	*decompressionSessionOut = s;
	return 0;
}

VT_EXPORT OSStatus
VTDecompressionSessionDecodeFrame(
	VTDecompressionSessionRef session,
	CMSampleBufferRef sampleBuffer,
	VTDecodeFrameFlags decodeFlags,
	void *sourceFrameRefCon,
	VTDecodeInfoFlags *infoFlagsOut)
{
	(void)decodeFlags;
	(void)sourceFrameRefCon;

	if (infoFlagsOut) {
		*infoFlagsOut = 0;
	}
	if (!session || CFGetTypeID(session) != VTDecompressionSessionGetTypeID() || !sampleBuffer) {
		return kVTParameterErr;
	}
	pthread_mutex_lock(&session->lock);
	Boolean invalidated = session->invalidated;
	pthread_mutex_unlock(&session->lock);
	if (invalidated) {
		return kVTInvalidSessionErr;
	}
	return kVTCouldNotFindVideoDecoderErr;
}

VT_EXPORT OSStatus
VTDecompressionSessionWaitForAsynchronousFrames(VTDecompressionSessionRef session)
{
	if (!session || CFGetTypeID(session) != VTDecompressionSessionGetTypeID()) {
		return kVTParameterErr;
	}
	pthread_mutex_lock(&session->lock);
	Boolean invalidated = session->invalidated;
	pthread_mutex_unlock(&session->lock);
	if (invalidated) {
		return kVTInvalidSessionErr;
	}
	return 0;
}

VT_EXPORT void
VTDecompressionSessionInvalidate(VTDecompressionSessionRef session)
{
	if (!session || CFGetTypeID(session) != VTDecompressionSessionGetTypeID()) {
		return;
	}
	pthread_mutex_lock(&session->lock);
	session->invalidated = true;
	session->outputCallbackRecord.decompressionOutputCallback = NULL;
	session->outputCallbackRecord.decompressionOutputRefCon = NULL;
	pthread_mutex_unlock(&session->lock);
}

/* ------------------------------------------------------------------ */
/* VTSession Properties                                                */
/* ------------------------------------------------------------------ */

static OSStatus
vt_session_lock_props(
	VTSessionRef session,
	pthread_mutex_t **lockOut,
	CFMutableDictionaryRef *propsOut,
	Boolean *invalidatedOut)
{
	if (!session) {
		return kVTParameterErr;
	}
	CFTypeID tid = CFGetTypeID(session);
	if (tid == VTCompressionSessionGetTypeID()) {
		struct OpaqueVTCompressionSession *s = (struct OpaqueVTCompressionSession *)session;
		*lockOut = &s->lock;
		*propsOut = s->properties;
		*invalidatedOut = s->invalidated;
		return 0;
	}
	if (tid == VTDecompressionSessionGetTypeID()) {
		struct OpaqueVTDecompressionSession *s = (struct OpaqueVTDecompressionSession *)session;
		*lockOut = &s->lock;
		*propsOut = s->properties;
		*invalidatedOut = s->invalidated;
		return 0;
	}
	return kVTParameterErr;
}

VT_EXPORT OSStatus
VTSessionSetProperty(
	VTSessionRef session,
	CFStringRef propertyKey,
	CFTypeRef propertyValue)
{
	if (!session || !propertyKey) {
		return kVTParameterErr;
	}
	vt_ensure_keys();

	if ((kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder &&
	     CFEqual(propertyKey, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder)) ||
	    (kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder &&
	     CFEqual(propertyKey, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder))) {
		return kVTPropertyReadOnlyErr;
	}

	pthread_mutex_t *lock = NULL;
	CFMutableDictionaryRef props = NULL;
	Boolean invalidated = false;
	OSStatus err = vt_session_lock_props(session, &lock, &props, &invalidated);
	if (err != 0) {
		return err;
	}

	pthread_mutex_lock(lock);
	if (invalidated) {
		pthread_mutex_unlock(lock);
		return kVTInvalidSessionErr;
	}
	if (propertyValue == NULL) {
		CFDictionaryRemoveValue(props, propertyKey);
	} else {
		CFDictionarySetValue(props, propertyKey, propertyValue);
	}
	pthread_mutex_unlock(lock);
	return 0;
}

VT_EXPORT OSStatus
VTSessionCopyProperty(
	VTSessionRef session,
	CFStringRef propertyKey,
	CFAllocatorRef allocator,
	void *propertyValueOut)
{
	(void)allocator;

	if (!session || !propertyKey || !propertyValueOut) {
		return kVTParameterErr;
	}
	*(CFTypeRef *)propertyValueOut = NULL;
	vt_ensure_keys();

	pthread_mutex_t *lock = NULL;
	CFMutableDictionaryRef props = NULL;
	Boolean invalidated = false;
	OSStatus err = vt_session_lock_props(session, &lock, &props, &invalidated);
	if (err != 0) {
		return err;
	}

	pthread_mutex_lock(lock);
	if (invalidated) {
		pthread_mutex_unlock(lock);
		return kVTInvalidSessionErr;
	}
	CFTypeRef val = CFDictionaryGetValue(props, propertyKey);
	if (val) {
		*(CFTypeRef *)propertyValueOut = CFRetain(val);
		pthread_mutex_unlock(lock);
		return 0;
	}
	pthread_mutex_unlock(lock);
	return kVTPropertyNotSupportedErr;
}
