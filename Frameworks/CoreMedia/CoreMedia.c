/*
 * CoreMedia -- CFRuntime-backed time, clock, block buffer, format description,
 * and sample buffer runtime for ravynOS.
 */

#include <CoreFoundation/CoreFoundation.h>
#include "CFRuntime.h"
#include <mach/mach_time.h>
#include <math.h>
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* CoreVideo C ABI declarations (CoreVideo.h includes CoreGraphics.h which uses ObjC) */
typedef uint32_t OSType;
typedef int32_t CVReturn;
typedef enum {
	kCVAttachmentMode_ShouldNotPropagate = 0,
	kCVAttachmentMode_ShouldPropagate = 1,
} CVAttachmentMode;
typedef struct __CVPixelBuffer *CVPixelBufferRef;
typedef struct __CVPixelBuffer *CVBufferRef;

extern CFTypeID CVPixelBufferGetTypeID(void);
extern size_t CVPixelBufferGetWidth(CVPixelBufferRef pixelBuffer);
extern size_t CVPixelBufferGetHeight(CVPixelBufferRef pixelBuffer);
extern size_t CVPixelBufferGetBytesPerRow(CVPixelBufferRef pixelBuffer);
extern OSType CVPixelBufferGetPixelFormatType(CVPixelBufferRef pixelBuffer);
extern CVReturn CVBufferSetAttachment(CVBufferRef buffer, CFStringRef key, CFTypeRef value,
	CVAttachmentMode attachmentMode);
extern CFTypeRef CVBufferGetAttachment(CVBufferRef buffer, CFStringRef key, CVAttachmentMode *attachmentMode);
extern void CVBufferRemoveAttachment(CVBufferRef buffer, CFStringRef key);
extern void CVBufferRemoveAllAttachments(CVBufferRef buffer);
extern CFDictionaryRef CVBufferGetAttachments(CVBufferRef buffer, CVAttachmentMode attachmentMode);

#define CM_EXPORT __attribute__((visibility("default")))

/* ------------------------------------------------------------------ */
/* CoreMedia ABI Types and Constants                                   */
/* ------------------------------------------------------------------ */

typedef CFIndex CMItemCount;
typedef CFIndex CMItemIndex;
typedef uint32_t FourCharCode;
typedef FourCharCode CMMediaType;
typedef FourCharCode CMVideoCodecType;
typedef uint32_t CMAttachmentMode;
typedef CFTypeRef CMAttachmentBearerRef;
typedef uint32_t CMBlockBufferFlags;

typedef int64_t CMTimeValue;
typedef int32_t CMTimeScale;
typedef int64_t CMTimeEpoch;

typedef uint32_t CMTimeFlags;
enum {
	kCMTimeFlags_Valid = 1U << 0,
	kCMTimeFlags_HasBeenRounded = 1U << 1,
	kCMTimeFlags_PositiveInfinity = 1U << 2,
	kCMTimeFlags_NegativeInfinity = 1U << 3,
	kCMTimeFlags_Indefinite = 1U << 4,
	kCMTimeFlags_ImpliedValueFlagsMask =
		kCMTimeFlags_PositiveInfinity | kCMTimeFlags_NegativeInfinity | kCMTimeFlags_Indefinite
};

#define kCMTimeMaxTimescale 0x7fffffffL

#pragma pack(push, 4)

typedef struct {
	CMTimeValue value;
	CMTimeScale timescale;
	CMTimeFlags flags;
	CMTimeEpoch epoch;
} CMTime;

typedef struct {
	CMTime duration;
	CMTime presentationTimeStamp;
	CMTime decodeTimeStamp;
} CMSampleTimingInfo;

typedef struct {
	int32_t width;
	int32_t height;
} CMVideoDimensions;

#pragma pack(pop)

enum {
	kCMAttachmentMode_ShouldNotPropagate = 0,
	kCMAttachmentMode_ShouldPropagate = 1
};

enum {
	kCMMediaType_Video = 'vide',
	kCMMediaType_Audio = 'soun',
	kCMMediaType_Muxed = 'muxx',
	kCMMediaType_Text = 'text',
	kCMMediaType_ClosedCaption = 'clcp',
	kCMMediaType_Subtitle = 'sbtl',
	kCMMediaType_TimeCode = 'tmcd',
	kCMMediaType_Metadata = 'meta'
};

enum {
	kCMBlockBufferNoErr = 0,
	kCMBlockBufferStructureAllocationFailedErr = -12700,
	kCMBlockBufferBlockAllocationFailedErr = -12701,
	kCMBlockBufferBadCustomBlockSourceErr = -12702,
	kCMBlockBufferBadOffsetParameterErr = -12703,
	kCMBlockBufferBadLengthParameterErr = -12704,
	kCMBlockBufferBadPointerParameterErr = -12705,
	kCMBlockBufferEmptyBBufErr = -12706,
	kCMBlockBufferUnallocatedBlockErr = -12707,
	kCMBlockBufferInsufficientSpaceErr = -12708
};

enum {
	kCMBlockBufferAssureMemoryNowFlag = (1U << 0),
	kCMBlockBufferAlwaysCopyDataFlag = (1U << 1),
	kCMBlockBufferDontOptimizeDepthFlag = (1U << 2),
	kCMBlockBufferPermitEmptyReferenceFlag = (1U << 3)
};

enum {
	kCMFormatDescriptionError_InvalidParameter = -12710,
	kCMFormatDescriptionError_AllocationFailed = -12711,
	kCMFormatDescriptionError_ValueNotAvailable = -12718
};

enum {
	kCMSampleBufferError_AllocationFailed = -12730,
	kCMSampleBufferError_RequiredParameterMissing = -12731,
	kCMSampleBufferError_AlreadyHasDataBuffer = -12732,
	kCMSampleBufferError_BufferNotReady = -12733,
	kCMSampleBufferError_SampleIndexOutOfRange = -12734,
	kCMSampleBufferError_BufferHasNoSampleSizes = -12735,
	kCMSampleBufferError_BufferHasNoSampleTimingInfo = -12736,
	kCMSampleBufferError_ArrayTooSmall = -12737,
	kCMSampleBufferError_InvalidEntryCount = -12738,
	kCMSampleBufferError_CannotSubdivide = -12739,
	kCMSampleBufferError_SampleTimingInfoInvalid = -12740,
	kCMSampleBufferError_InvalidMediaTypeForOperation = -12741,
	kCMSampleBufferError_InvalidSampleData = -12742,
	kCMSampleBufferError_InvalidMediaFormat = -12743,
	kCMSampleBufferError_Invalidated = -12744
};

enum {
	kCMSyncError_MissingRequiredParameter = -12752,
	kCMSyncError_InvalidParameter = -12753,
	kCMSyncError_AllocationFailed = -12754,
	kCMSyncError_RateMustBeNonZero = -12755
};

typedef struct {
	uint32_t version;
	void *(*AllocateBlock)(void *refcon, size_t sizeInBytes);
	void (*FreeBlock)(void *refcon, void *doomedMemoryBlock, size_t sizeInBytes);
	void *refCon;
} CMBlockBufferCustomBlockSource;

typedef struct OpaqueCMBlockBuffer *CMBlockBufferRef;
typedef struct OpaqueCMClock *CMClockRef;
typedef struct OpaqueCMTimebase *CMTimebaseRef;
typedef const struct opaqueCMFormatDescription *CMFormatDescriptionRef;
typedef CMFormatDescriptionRef CMVideoFormatDescriptionRef;
typedef struct opaqueCMSampleBuffer *CMSampleBufferRef;
typedef CVPixelBufferRef CVImageBufferRef;

typedef OSStatus (*CMSampleBufferMakeDataReadyCallback)(
	CMSampleBufferRef sbuf,
	void *makeDataReadyRefcon);

#define CMTIME_IS_VALID(t) (((t).flags & kCMTimeFlags_Valid) != 0)
#define CMTIME_IS_POSITIVE_INFINITY(t) \
	(CMTIME_IS_VALID(t) && (((t).flags & kCMTimeFlags_PositiveInfinity) != 0))
#define CMTIME_IS_NEGATIVE_INFINITY(t) \
	(CMTIME_IS_VALID(t) && (((t).flags & kCMTimeFlags_NegativeInfinity) != 0))
#define CMTIME_IS_INDEFINITE(t) \
	(CMTIME_IS_VALID(t) && (((t).flags & kCMTimeFlags_Indefinite) != 0))
#define CMTIME_IS_NUMERIC(t) \
	(((t).flags & (kCMTimeFlags_Valid | kCMTimeFlags_ImpliedValueFlagsMask)) == kCMTimeFlags_Valid)

/* ------------------------------------------------------------------ */
/* Exported Constants                                                  */
/* ------------------------------------------------------------------ */

CM_EXPORT const CMTime kCMTimeInvalid = { 0, 0, 0, 0 };
CM_EXPORT const CMTime kCMTimeIndefinite = { 0, 0, kCMTimeFlags_Valid | kCMTimeFlags_Indefinite, 0 };
CM_EXPORT const CMTime kCMTimePositiveInfinity = { 0, 0, kCMTimeFlags_Valid | kCMTimeFlags_PositiveInfinity, 0 };
CM_EXPORT const CMTime kCMTimeNegativeInfinity = { 0, 0, kCMTimeFlags_Valid | kCMTimeFlags_NegativeInfinity, 0 };
CM_EXPORT const CMTime kCMTimeZero = { 0, 1, kCMTimeFlags_Valid, 0 };

CM_EXPORT const CMSampleTimingInfo kCMTimingInfoInvalid = {
	{ 0, 0, 0, 0 },
	{ 0, 0, 0, 0 },
	{ 0, 0, 0, 0 }
};

CM_EXPORT CFStringRef kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms = NULL;
CM_EXPORT CFStringRef kCMSampleAttachmentKey_DisplayImmediately = NULL;
CM_EXPORT CFStringRef kCMSampleAttachmentKey_NotSync = NULL;

static CFStringRef sKeyAvcC = NULL;
static CFStringRef sKeyBytesPerRow = NULL;

static pthread_once_t sInitKeysOnce = PTHREAD_ONCE_INIT;

static void
cm_init_keys(void)
{
	kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms =
		CFStringCreateWithCString(kCFAllocatorDefault, "SampleDescriptionExtensionAtoms", kCFStringEncodingUTF8);
	kCMSampleAttachmentKey_DisplayImmediately =
		CFStringCreateWithCString(kCFAllocatorDefault, "DisplayImmediately", kCFStringEncodingUTF8);
	kCMSampleAttachmentKey_NotSync =
		CFStringCreateWithCString(kCFAllocatorDefault, "NotSync", kCFStringEncodingUTF8);
	sKeyAvcC = CFStringCreateWithCString(kCFAllocatorDefault, "avcC", kCFStringEncodingUTF8);
	sKeyBytesPerRow = CFStringCreateWithCString(kCFAllocatorDefault, "BytesPerRow", kCFStringEncodingUTF8);
}

__attribute__((constructor))
static void
cm_module_init(void)
{
	pthread_once(&sInitKeysOnce, cm_init_keys);
}

static inline void
cm_ensure_keys(void)
{
	pthread_once(&sInitKeysOnce, cm_init_keys);
}

/* ------------------------------------------------------------------ */
/* Forward Declarations                                                */
/* ------------------------------------------------------------------ */

CM_EXPORT CMTime CMTimeMake(int64_t value, int32_t timescale);
CM_EXPORT Float64 CMTimeGetSeconds(CMTime time);
CM_EXPORT CMTime CMTimeSubtract(CMTime lhs, CMTime rhs);
CM_EXPORT CMTime CMTimeAdd(CMTime lhs, CMTime rhs);
CM_EXPORT int32_t CMTimeCompare(CMTime time1, CMTime time2);
CM_EXPORT CFTypeID CMBlockBufferGetTypeID(void);
CM_EXPORT CFTypeID CMClockGetTypeID(void);
CM_EXPORT CFTypeID CMTimebaseGetTypeID(void);
CM_EXPORT CFTypeID CMFormatDescriptionGetTypeID(void);
CM_EXPORT CFTypeID CMSampleBufferGetTypeID(void);
CM_EXPORT CMTime CMClockGetTime(CMClockRef clock);
CM_EXPORT CFPropertyListRef CMFormatDescriptionGetExtension(CMFormatDescriptionRef desc, CFStringRef extensionKey);
CM_EXPORT OSStatus CMFormatDescriptionCreate(CFAllocatorRef allocator, CMMediaType mediaType,
	FourCharCode mediaSubType, CFDictionaryRef extensions, CMFormatDescriptionRef *formatDescriptionOut);
CM_EXPORT OSStatus CMVideoFormatDescriptionCreate(CFAllocatorRef allocator, CMVideoCodecType codecType,
	int32_t width, int32_t height, CFDictionaryRef extensions, CMVideoFormatDescriptionRef *formatDescriptionOut);

/* ------------------------------------------------------------------ */
/* CMTime                                                              */
/* ------------------------------------------------------------------ */

static int64_t
cm_gcd_i64(int64_t a, int64_t b)
{
	if (a < 0) a = -a;
	if (b < 0) b = -b;
	while (b != 0) {
		int64_t t = a % b;
		a = b;
		b = t;
	}
	return a ? a : 1;
}

CM_EXPORT CMTime
CMTimeMake(int64_t value, int32_t timescale)
{
	CMTime t;
	if (timescale == 0) {
		return kCMTimeInvalid;
	}
	if (timescale < 0) {
		if (timescale == INT32_MIN || value == INT64_MIN) {
			return kCMTimeInvalid;
		}
		value = -value;
		timescale = -timescale;
	}
	t.value = value;
	t.timescale = timescale;
	t.flags = kCMTimeFlags_Valid;
	t.epoch = 0;
	return t;
}

CM_EXPORT CMTime
CMTimeMakeWithEpoch(int64_t value, int32_t timescale, int64_t epoch)
{
	CMTime t = CMTimeMake(value, timescale);
	if (CMTIME_IS_VALID(t)) {
		t.epoch = epoch;
	}
	return t;
}

CM_EXPORT Float64
CMTimeGetSeconds(CMTime time)
{
	if (!CMTIME_IS_VALID(time) || CMTIME_IS_INDEFINITE(time)) {
		return (Float64)NAN;
	}
	if (CMTIME_IS_POSITIVE_INFINITY(time)) {
		return (Float64)INFINITY;
	}
	if (CMTIME_IS_NEGATIVE_INFINITY(time)) {
		return -(Float64)INFINITY;
	}
	if (time.timescale == 0) {
		return (Float64)NAN;
	}
	return (Float64)time.value / (Float64)time.timescale;
}

static CMTime
cm_make_rational_i128(__int128 num, int64_t scale, uint32_t base_flags, int64_t epoch)
{
	uint32_t flags = kCMTimeFlags_Valid | (base_flags & kCMTimeFlags_HasBeenRounded);

	if (scale <= 0) {
		return kCMTimeInvalid;
	}

	if (scale > kCMTimeMaxTimescale) {
		__int128 scaled = (num * (__int128)kCMTimeMaxTimescale);
		__int128 q = scaled / scale;
		__int128 r = scaled % scale;
		if (r != 0) {
			flags |= kCMTimeFlags_HasBeenRounded;
			if ((r > 0 && r * 2 >= scale) || (r < 0 && (-r) * 2 >= scale)) {
				q += (scaled >= 0) ? 1 : -1;
			}
		}
		num = q;
		scale = kCMTimeMaxTimescale;
	}

	while ((num > INT64_MAX || num < INT64_MIN) && scale > 1) {
		int64_t half = scale / 2;
		if (half < 1) half = 1;
		__int128 q = (num * half) / scale;
		__int128 r = (num * half) % scale;
		if (r != 0) {
			flags |= kCMTimeFlags_HasBeenRounded;
			if ((r > 0 && r * 2 >= scale) || (r < 0 && (-r) * 2 >= scale)) {
				q += (num >= 0) ? 1 : -1;
			}
		}
		num = q;
		scale = half;
	}

	if (num > INT64_MAX) {
		return kCMTimePositiveInfinity;
	}
	if (num < INT64_MIN) {
		return kCMTimeNegativeInfinity;
	}

	CMTime out;
	out.value = (int64_t)num;
	out.timescale = (int32_t)scale;
	out.flags = flags;
	out.epoch = epoch;
	return out;
}

static CMTime
cm_add_sub(CMTime lhs, CMTime rhs, bool subtract)
{
	if (!CMTIME_IS_VALID(lhs) || !CMTIME_IS_VALID(rhs)) {
		return kCMTimeInvalid;
	}

	bool lhs_pos_inf = CMTIME_IS_POSITIVE_INFINITY(lhs);
	bool lhs_neg_inf = CMTIME_IS_NEGATIVE_INFINITY(lhs);
	bool rhs_pos_inf = subtract ? CMTIME_IS_NEGATIVE_INFINITY(rhs) : CMTIME_IS_POSITIVE_INFINITY(rhs);
	bool rhs_neg_inf = subtract ? CMTIME_IS_POSITIVE_INFINITY(rhs) : CMTIME_IS_NEGATIVE_INFINITY(rhs);

	if (lhs_pos_inf || lhs_neg_inf || rhs_pos_inf || rhs_neg_inf) {
		if ((lhs_pos_inf && rhs_neg_inf) || (lhs_neg_inf && rhs_pos_inf)) {
			return kCMTimeInvalid;
		}
		return (lhs_pos_inf || rhs_pos_inf) ? kCMTimePositiveInfinity : kCMTimeNegativeInfinity;
	}

	if (CMTIME_IS_INDEFINITE(lhs) || CMTIME_IS_INDEFINITE(rhs)) {
		return kCMTimeIndefinite;
	}

	if (lhs.timescale <= 0 || rhs.timescale <= 0) {
		return kCMTimeInvalid;
	}

	if (lhs.epoch != 0 && rhs.epoch != 0 && lhs.epoch != rhs.epoch) {
		return kCMTimeInvalid;
	}

	int64_t out_epoch = (lhs.epoch == rhs.epoch) ? 0 : (lhs.epoch != 0 ? lhs.epoch : rhs.epoch);
	uint32_t rounded = (lhs.flags | rhs.flags) & kCMTimeFlags_HasBeenRounded;

	__int128 rval = subtract ? -(__int128)rhs.value : (__int128)rhs.value;

	if (lhs.timescale == rhs.timescale) {
		__int128 sum = (__int128)lhs.value + rval;
		return cm_make_rational_i128(sum, lhs.timescale, rounded, out_epoch);
	}

	int64_t g = cm_gcd_i64(lhs.timescale, rhs.timescale);
	int64_t mul_l = rhs.timescale / g;
	int64_t mul_r = lhs.timescale / g;
	__int128 lcm = (__int128)lhs.timescale * mul_l;
	__int128 num = (__int128)lhs.value * mul_l + rval * mul_r;

	if (lcm > kCMTimeMaxTimescale) {
		__int128 scaled = num * (__int128)kCMTimeMaxTimescale;
		__int128 q = scaled / lcm;
		__int128 r = scaled % lcm;
		if (r != 0) {
			rounded |= kCMTimeFlags_HasBeenRounded;
			if ((r > 0 && r * 2 >= lcm) || (r < 0 && (-r) * 2 >= lcm)) {
				q += (scaled >= 0) ? 1 : -1;
			}
		}
		return cm_make_rational_i128(q, kCMTimeMaxTimescale, rounded, out_epoch);
	}

	return cm_make_rational_i128(num, (int64_t)lcm, rounded, out_epoch);
}

CM_EXPORT CMTime
CMTimeAdd(CMTime lhs, CMTime rhs)
{
	return cm_add_sub(lhs, rhs, false);
}

CM_EXPORT CMTime
CMTimeSubtract(CMTime lhs, CMTime rhs)
{
	return cm_add_sub(lhs, rhs, true);
}

static int
cm_time_rank(CMTime t)
{
	if (!CMTIME_IS_VALID(t)) return 4;
	if (CMTIME_IS_POSITIVE_INFINITY(t)) return 3;
	if (CMTIME_IS_INDEFINITE(t)) return 2;
	if (CMTIME_IS_NEGATIVE_INFINITY(t)) return 0;
	return 1;
}

CM_EXPORT int32_t
CMTimeCompare(CMTime time1, CMTime time2)
{
	int r1 = cm_time_rank(time1);
	int r2 = cm_time_rank(time2);
	if (r1 != r2) {
		return (r1 < r2) ? -1 : 1;
	}
	if (r1 != 1) {
		return 0;
	}
	if (time1.epoch != time2.epoch) {
		return (time1.epoch < time2.epoch) ? -1 : 1;
	}
	if (time1.timescale <= 0 || time2.timescale <= 0) {
		return 0;
	}
	__int128 lhs = (__int128)time1.value * (__int128)time2.timescale;
	__int128 rhs = (__int128)time2.value * (__int128)time1.timescale;
	if (lhs < rhs) return -1;
	if (lhs > rhs) return 1;
	return 0;
}

/* ------------------------------------------------------------------ */
/* Shared Attachment Helper                                            */
/* ------------------------------------------------------------------ */

typedef struct {
	CFMutableDictionaryRef propagated;
	CFMutableDictionaryRef nonPropagated;
} CMAttachmentStorage;

static void
cm_attachments_destroy(CMAttachmentStorage *st)
{
	if (st->propagated) {
		CFRelease(st->propagated);
		st->propagated = NULL;
	}
	if (st->nonPropagated) {
		CFRelease(st->nonPropagated);
		st->nonPropagated = NULL;
	}
}

static CFDictionaryRef
cm_attachments_copy_dict(CFAllocatorRef allocator, const CMAttachmentStorage *st, CMAttachmentMode mode)
{
	CFMutableDictionaryRef src = NULL;
	if (mode == kCMAttachmentMode_ShouldPropagate) {
		src = st->propagated;
	} else if (mode == kCMAttachmentMode_ShouldNotPropagate) {
		src = st->nonPropagated;
	} else {
		return NULL;
	}
	if (!src || CFDictionaryGetCount(src) == 0) {
		return NULL;
	}
	return CFDictionaryCreateCopy(allocator ? allocator : kCFAllocatorDefault, src);
}

static void
cm_attachments_set(CMAttachmentStorage *st, CFStringRef key, CFTypeRef value, CMAttachmentMode mode)
{
	if (!key) return;
	if (st->propagated) CFDictionaryRemoveValue(st->propagated, key);
	if (st->nonPropagated) CFDictionaryRemoveValue(st->nonPropagated, key);
	if (!value) return;

	CFMutableDictionaryRef *slot = NULL;
	if (mode == kCMAttachmentMode_ShouldPropagate) {
		slot = &st->propagated;
	} else if (mode == kCMAttachmentMode_ShouldNotPropagate) {
		slot = &st->nonPropagated;
	} else {
		return;
	}
	if (*slot == NULL) {
		*slot = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
			&kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	}
	if (*slot) {
		CFDictionarySetValue(*slot, key, value);
	}
}

/* ------------------------------------------------------------------ */
/* CFRuntime Types                                                     */
/* ------------------------------------------------------------------ */

struct OpaqueCMBlockBuffer {
	CFRuntimeBase base;
	void *memoryBlock;
	size_t blockLength;
	CFAllocatorRef blockAllocator;
	CMBlockBufferCustomBlockSource customBlockSource;
	bool hasCustomBlockSource;
	size_t offsetToData;
	size_t dataLength;
	CMAttachmentStorage attachments;
};

struct OpaqueCMClock {
	CFRuntimeBase base;
	Boolean invalidated;
	CMAttachmentStorage attachments;
};

struct OpaqueCMTimebase {
	CFRuntimeBase base;
	pthread_mutex_t lock;
	CMClockRef masterClock;
	Float64 rate;
	CMTime anchorTime;
	CMTime masterAnchorTime;
	CMAttachmentStorage attachments;
};

struct opaqueCMFormatDescription {
	CFRuntimeBase base;
	CMMediaType mediaType;
	FourCharCode mediaSubType;
	int32_t width;
	int32_t height;
	CFDictionaryRef extensions;
	CMAttachmentStorage attachments;
};

struct opaqueCMSampleBuffer {
	CFRuntimeBase base;
	CMBlockBufferRef dataBuffer;
	CVImageBufferRef imageBuffer;
	CMFormatDescriptionRef formatDescription;
	Boolean dataReady;
	Boolean invalidated;
	CMSampleBufferMakeDataReadyCallback makeDataReadyCallback;
	void *makeDataReadyRefcon;
	CMItemCount numSamples;
	CMItemCount numSampleTimingEntries;
	CMSampleTimingInfo *sampleTimingArray;
	CMItemCount numSampleSizeEntries;
	size_t *sampleSizeArray;
	CFMutableArrayRef sampleAttachmentsArray;
	CMAttachmentStorage attachments;
};

static CMAttachmentStorage *
cm_get_attachment_storage(CMAttachmentBearerRef target)
{
	if (!target) return NULL;
	CFTypeID tid = CFGetTypeID(target);
	if (tid == CMSampleBufferGetTypeID()) {
		return &((struct opaqueCMSampleBuffer *)target)->attachments;
	}
	if (tid == CMBlockBufferGetTypeID()) {
		return &((struct OpaqueCMBlockBuffer *)target)->attachments;
	}
	if (tid == CMFormatDescriptionGetTypeID()) {
		return &((struct opaqueCMFormatDescription *)target)->attachments;
	}
	if (tid == CMClockGetTypeID()) {
		return &((struct OpaqueCMClock *)target)->attachments;
	}
	if (tid == CMTimebaseGetTypeID()) {
		return &((struct OpaqueCMTimebase *)target)->attachments;
	}
	return NULL;
}

/* ------------------------------------------------------------------ */
/* CMBlockBuffer                                                       */
/* ------------------------------------------------------------------ */

static CFTypeID kCMBlockBufferTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t kCMBlockBufferOnce = PTHREAD_ONCE_INIT;

static void
CMBlockBufferFinalize(CFTypeRef cf)
{
	struct OpaqueCMBlockBuffer *buf = (struct OpaqueCMBlockBuffer *)cf;
	if (buf->memoryBlock != NULL) {
		if (buf->hasCustomBlockSource) {
			if (buf->customBlockSource.FreeBlock != NULL) {
				buf->customBlockSource.FreeBlock(
					buf->customBlockSource.refCon,
					buf->memoryBlock,
					buf->blockLength);
			}
		} else if (buf->blockAllocator != kCFAllocatorNull) {
			CFAllocatorRef alloc = buf->blockAllocator ? buf->blockAllocator : kCFAllocatorDefault;
			CFAllocatorDeallocate(alloc, buf->memoryBlock);
		}
		buf->memoryBlock = NULL;
	}
	if (buf->blockAllocator && buf->blockAllocator != kCFAllocatorNull) {
		CFRelease(buf->blockAllocator);
		buf->blockAllocator = NULL;
	}
	cm_attachments_destroy(&buf->attachments);
}

static const CFRuntimeClass kCMBlockBufferClass = {
	0,
	"CMBlockBuffer",
	NULL,
	NULL,
	CMBlockBufferFinalize,
	NULL,
	NULL,
	NULL,
	NULL
};

static void
CMBlockBufferRegisterClass(void)
{
	kCMBlockBufferTypeID = _CFRuntimeRegisterClass(&kCMBlockBufferClass);
}

CM_EXPORT CFTypeID
CMBlockBufferGetTypeID(void)
{
	pthread_once(&kCMBlockBufferOnce, CMBlockBufferRegisterClass);
	return kCMBlockBufferTypeID;
}

CM_EXPORT OSStatus
CMBlockBufferCreateWithMemoryBlock(
	CFAllocatorRef structureAllocator,
	void *memoryBlock,
	size_t blockLength,
	CFAllocatorRef blockAllocator,
	const CMBlockBufferCustomBlockSource *customBlockSource,
	size_t offsetToData,
	size_t dataLength,
	CMBlockBufferFlags flags,
	CMBlockBufferRef *blockBufferOut)
{
	if (!blockBufferOut) {
		return kCMBlockBufferBadPointerParameterErr;
	}
	*blockBufferOut = NULL;

	if (blockLength == 0) {
		return kCMBlockBufferBadLengthParameterErr;
	}
	if (offsetToData > blockLength || dataLength > blockLength - offsetToData) {
		return kCMBlockBufferBadOffsetParameterErr;
	}
	if (customBlockSource != NULL && memoryBlock == NULL && customBlockSource->AllocateBlock == NULL) {
		return kCMBlockBufferBadCustomBlockSourceErr;
	}

	CFAllocatorRef sAlloc = structureAllocator ? structureAllocator : kCFAllocatorDefault;
	CFIndex extra = (CFIndex)(sizeof(struct OpaqueCMBlockBuffer) - sizeof(CFRuntimeBase));
	struct OpaqueCMBlockBuffer *buf = (struct OpaqueCMBlockBuffer *)_CFRuntimeCreateInstance(
		sAlloc, CMBlockBufferGetTypeID(), extra, NULL);
	if (!buf) {
		return kCMBlockBufferStructureAllocationFailedErr;
	}
	memset(((char *)buf) + sizeof(CFRuntimeBase), 0, (size_t)extra);

	if (customBlockSource != NULL) {
		buf->customBlockSource = *customBlockSource;
		buf->hasCustomBlockSource = true;
	} else if (blockAllocator != NULL) {
		buf->blockAllocator = (blockAllocator == kCFAllocatorNull)
			? kCFAllocatorNull
			: (CFAllocatorRef)CFRetain(blockAllocator);
	}

	if (memoryBlock == NULL && (flags & kCMBlockBufferAssureMemoryNowFlag) != 0) {
		if (buf->hasCustomBlockSource) {
			memoryBlock = buf->customBlockSource.AllocateBlock(
				buf->customBlockSource.refCon, blockLength);
		} else {
			CFAllocatorRef bAlloc = (buf->blockAllocator && buf->blockAllocator != kCFAllocatorNull)
				? buf->blockAllocator : kCFAllocatorDefault;
			memoryBlock = CFAllocatorAllocate(bAlloc, (CFIndex)blockLength, 0);
		}
		if (!memoryBlock) {
			CFRelease(buf);
			return kCMBlockBufferBlockAllocationFailedErr;
		}
	}

	buf->memoryBlock = memoryBlock;
	buf->blockLength = blockLength;
	buf->offsetToData = offsetToData;
	buf->dataLength = dataLength;

	*blockBufferOut = buf;
	return kCMBlockBufferNoErr;
}

CM_EXPORT size_t
CMBlockBufferGetDataLength(CMBlockBufferRef theBuffer)
{
	if (!theBuffer || CFGetTypeID(theBuffer) != CMBlockBufferGetTypeID()) {
		return 0;
	}
	return theBuffer->dataLength;
}

CM_EXPORT OSStatus
CMBlockBufferCopyDataBytes(
	CMBlockBufferRef theSourceBuffer,
	size_t offsetToData,
	size_t dataLength,
	void *destination)
{
	if (!theSourceBuffer || !destination) {
		return kCMBlockBufferBadPointerParameterErr;
	}
	if (CFGetTypeID(theSourceBuffer) != CMBlockBufferGetTypeID()) {
		return kCMBlockBufferBadPointerParameterErr;
	}
	if (dataLength == 0) {
		return kCMBlockBufferBadLengthParameterErr;
	}
	if (theSourceBuffer->dataLength == 0) {
		return kCMBlockBufferEmptyBBufErr;
	}
	if (offsetToData > theSourceBuffer->dataLength ||
	    dataLength > theSourceBuffer->dataLength - offsetToData) {
		return kCMBlockBufferBadOffsetParameterErr;
	}
	if (theSourceBuffer->memoryBlock == NULL) {
		return kCMBlockBufferUnallocatedBlockErr;
	}

	const uint8_t *src = (const uint8_t *)theSourceBuffer->memoryBlock +
		theSourceBuffer->offsetToData + offsetToData;
	memcpy(destination, src, dataLength);
	return kCMBlockBufferNoErr;
}

/* ------------------------------------------------------------------ */
/* CMClock & CMTimebase                                                */
/* ------------------------------------------------------------------ */

static CFTypeID kCMClockTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t kCMClockOnce = PTHREAD_ONCE_INIT;
static CMClockRef kHostTimeClock = NULL;
static pthread_once_t kHostTimeClockOnce = PTHREAD_ONCE_INIT;
static mach_timebase_info_data_t sTimebaseInfo;
static pthread_once_t sTimebaseOnce = PTHREAD_ONCE_INIT;

static void
cm_init_timebase_info(void)
{
	if (mach_timebase_info(&sTimebaseInfo) != KERN_SUCCESS || sTimebaseInfo.denom == 0) {
		sTimebaseInfo.numer = 1;
		sTimebaseInfo.denom = 1;
	}
}

static void
CMClockFinalize(CFTypeRef cf)
{
	struct OpaqueCMClock *clk = (struct OpaqueCMClock *)cf;
	cm_attachments_destroy(&clk->attachments);
}

static const CFRuntimeClass kCMClockClass = {
	0,
	"CMClock",
	NULL,
	NULL,
	CMClockFinalize,
	NULL,
	NULL,
	NULL,
	NULL
};

static void
CMClockRegisterClass(void)
{
	kCMClockTypeID = _CFRuntimeRegisterClass(&kCMClockClass);
}

CM_EXPORT CFTypeID
CMClockGetTypeID(void)
{
	pthread_once(&kCMClockOnce, CMClockRegisterClass);
	return kCMClockTypeID;
}

static void
cm_create_host_clock(void)
{
	CFIndex extra = (CFIndex)(sizeof(struct OpaqueCMClock) - sizeof(CFRuntimeBase));
	struct OpaqueCMClock *clk = (struct OpaqueCMClock *)_CFRuntimeCreateInstance(
		kCFAllocatorDefault, CMClockGetTypeID(), extra, NULL);
	if (clk) {
		memset(((char *)clk) + sizeof(CFRuntimeBase), 0, (size_t)extra);
		kHostTimeClock = clk;
	}
}

CM_EXPORT CMClockRef
CMClockGetHostTimeClock(void)
{
	pthread_once(&kHostTimeClockOnce, cm_create_host_clock);
	return kHostTimeClock;
}

CM_EXPORT CMTime
CMClockGetTime(CMClockRef clock)
{
	if (!clock || CFGetTypeID(clock) != CMClockGetTypeID() || clock->invalidated) {
		return kCMTimeInvalid;
	}
	pthread_once(&sTimebaseOnce, cm_init_timebase_info);
	uint64_t ticks = mach_absolute_time();
	__uint128_t ns = ((__uint128_t)ticks * sTimebaseInfo.numer) / sTimebaseInfo.denom;
	return CMTimeMake((int64_t)ns, 1000000000);
}

static CFTypeID kCMTimebaseTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t kCMTimebaseOnce = PTHREAD_ONCE_INIT;

static void
CMTimebaseFinalize(CFTypeRef cf)
{
	struct OpaqueCMTimebase *tb = (struct OpaqueCMTimebase *)cf;
	if (tb->masterClock) {
		CFRelease(tb->masterClock);
		tb->masterClock = NULL;
	}
	cm_attachments_destroy(&tb->attachments);
	pthread_mutex_destroy(&tb->lock);
}

static const CFRuntimeClass kCMTimebaseClass = {
	0,
	"CMTimebase",
	NULL,
	NULL,
	CMTimebaseFinalize,
	NULL,
	NULL,
	NULL,
	NULL
};

static void
CMTimebaseRegisterClass(void)
{
	kCMTimebaseTypeID = _CFRuntimeRegisterClass(&kCMTimebaseClass);
}

CM_EXPORT CFTypeID
CMTimebaseGetTypeID(void)
{
	pthread_once(&kCMTimebaseOnce, CMTimebaseRegisterClass);
	return kCMTimebaseTypeID;
}

static CMTime
cm_timebase_compute_time_locked(struct OpaqueCMTimebase *tb)
{
	if (!tb->masterClock || tb->rate == 0.0) {
		return tb->anchorTime;
	}
	CMTime nowMaster = CMClockGetTime(tb->masterClock);
	if (!CMTIME_IS_NUMERIC(nowMaster) || !CMTIME_IS_NUMERIC(tb->masterAnchorTime)) {
		return tb->anchorTime;
	}
	CMTime elapsed = CMTimeSubtract(nowMaster, tb->masterAnchorTime);
	Float64 elapsedSec = CMTimeGetSeconds(elapsed);
	Float64 scaledSec = elapsedSec * tb->rate;
	int64_t deltaNs = (int64_t)(scaledSec * 1000000000.0);
	CMTime delta = CMTimeMake(deltaNs, 1000000000);
	return CMTimeAdd(tb->anchorTime, delta);
}

CM_EXPORT OSStatus
CMTimebaseCreateWithMasterClock(
	CFAllocatorRef allocator,
	CMClockRef masterClock,
	CMTimebaseRef *timebaseOut)
{
	if (!timebaseOut) {
		return kCMSyncError_InvalidParameter;
	}
	*timebaseOut = NULL;
	if (!masterClock || CFGetTypeID(masterClock) != CMClockGetTypeID()) {
		return kCMSyncError_InvalidParameter;
	}

	CFAllocatorRef alloc = allocator ? allocator : kCFAllocatorDefault;
	CFIndex extra = (CFIndex)(sizeof(struct OpaqueCMTimebase) - sizeof(CFRuntimeBase));
	struct OpaqueCMTimebase *tb = (struct OpaqueCMTimebase *)_CFRuntimeCreateInstance(
		alloc, CMTimebaseGetTypeID(), extra, NULL);
	if (!tb) {
		return kCMSyncError_AllocationFailed;
	}
	memset(((char *)tb) + sizeof(CFRuntimeBase), 0, (size_t)extra);
	pthread_mutex_init(&tb->lock, NULL);
	tb->masterClock = (CMClockRef)CFRetain(masterClock);
	tb->rate = 0.0;
	tb->anchorTime = kCMTimeZero;
	tb->masterAnchorTime = CMClockGetTime(masterClock);

	*timebaseOut = tb;
	return 0;
}

CM_EXPORT OSStatus
CMTimebaseSetRate(CMTimebaseRef timebase, Float64 rate)
{
	if (!timebase || CFGetTypeID(timebase) != CMTimebaseGetTypeID()) {
		return kCMSyncError_InvalidParameter;
	}
	if (!isfinite(rate)) {
		return kCMSyncError_InvalidParameter;
	}
	pthread_mutex_lock(&timebase->lock);
	timebase->anchorTime = cm_timebase_compute_time_locked(timebase);
	if (timebase->masterClock) {
		timebase->masterAnchorTime = CMClockGetTime(timebase->masterClock);
	}
	timebase->rate = rate;
	pthread_mutex_unlock(&timebase->lock);
	return 0;
}

CM_EXPORT Float64
CMTimebaseGetRate(CMTimebaseRef timebase)
{
	if (!timebase || CFGetTypeID(timebase) != CMTimebaseGetTypeID()) {
		return 0.0;
	}
	pthread_mutex_lock(&timebase->lock);
	Float64 r = timebase->rate;
	pthread_mutex_unlock(&timebase->lock);
	return r;
}

CM_EXPORT CMTime
CMTimebaseGetTime(CMTimebaseRef timebase)
{
	if (!timebase || CFGetTypeID(timebase) != CMTimebaseGetTypeID()) {
		return kCMTimeInvalid;
	}
	pthread_mutex_lock(&timebase->lock);
	CMTime t = cm_timebase_compute_time_locked(timebase);
	pthread_mutex_unlock(&timebase->lock);
	return t;
}

/* ------------------------------------------------------------------ */
/* CMFormatDescription                                                 */
/* ------------------------------------------------------------------ */

static CFTypeID kCMFormatDescriptionTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t kCMFormatDescriptionOnce = PTHREAD_ONCE_INIT;

static void
CMFormatDescriptionFinalize(CFTypeRef cf)
{
	struct opaqueCMFormatDescription *desc = (struct opaqueCMFormatDescription *)cf;
	if (desc->extensions) {
		CFRelease(desc->extensions);
		desc->extensions = NULL;
	}
	cm_attachments_destroy(&desc->attachments);
}

static Boolean
CMFormatDescriptionCFEqual(CFTypeRef cf1, CFTypeRef cf2)
{
	const struct opaqueCMFormatDescription *d1 = (const struct opaqueCMFormatDescription *)cf1;
	const struct opaqueCMFormatDescription *d2 = (const struct opaqueCMFormatDescription *)cf2;
	if (d1->mediaType != d2->mediaType || d1->mediaSubType != d2->mediaSubType) {
		return false;
	}
	if (d1->width != d2->width || d1->height != d2->height) {
		return false;
	}
	if (d1->extensions == d2->extensions) {
		return true;
	}
	if (!d1->extensions || !d2->extensions) {
		return false;
	}
	return CFEqual(d1->extensions, d2->extensions);
}

static const CFRuntimeClass kCMFormatDescriptionClass = {
	0,
	"CMFormatDescription",
	NULL,
	NULL,
	CMFormatDescriptionFinalize,
	CMFormatDescriptionCFEqual,
	NULL,
	NULL,
	NULL
};

static void
CMFormatDescriptionRegisterClass(void)
{
	kCMFormatDescriptionTypeID = _CFRuntimeRegisterClass(&kCMFormatDescriptionClass);
}

CM_EXPORT CFTypeID
CMFormatDescriptionGetTypeID(void)
{
	pthread_once(&kCMFormatDescriptionOnce, CMFormatDescriptionRegisterClass);
	return kCMFormatDescriptionTypeID;
}

CM_EXPORT OSStatus
CMFormatDescriptionCreate(
	CFAllocatorRef allocator,
	CMMediaType mediaType,
	FourCharCode mediaSubType,
	CFDictionaryRef extensions,
	CMFormatDescriptionRef *formatDescriptionOut)
{
	if (!formatDescriptionOut) {
		return kCMFormatDescriptionError_InvalidParameter;
	}
	*formatDescriptionOut = NULL;

	CFAllocatorRef alloc = allocator ? allocator : kCFAllocatorDefault;
	CFIndex extra = (CFIndex)(sizeof(struct opaqueCMFormatDescription) - sizeof(CFRuntimeBase));
	struct opaqueCMFormatDescription *desc = (struct opaqueCMFormatDescription *)_CFRuntimeCreateInstance(
		alloc, CMFormatDescriptionGetTypeID(), extra, NULL);
	if (!desc) {
		return kCMFormatDescriptionError_AllocationFailed;
	}
	memset(((char *)desc) + sizeof(CFRuntimeBase), 0, (size_t)extra);

	desc->mediaType = mediaType;
	desc->mediaSubType = mediaSubType;
	if (extensions) {
		desc->extensions = CFDictionaryCreateCopy(alloc, extensions);
	}

	*formatDescriptionOut = desc;
	return 0;
}

CM_EXPORT OSStatus
CMVideoFormatDescriptionCreate(
	CFAllocatorRef allocator,
	CMVideoCodecType codecType,
	int32_t width,
	int32_t height,
	CFDictionaryRef extensions,
	CMVideoFormatDescriptionRef *formatDescriptionOut)
{
	if (!formatDescriptionOut || width <= 0 || height <= 0) {
		if (formatDescriptionOut) *formatDescriptionOut = NULL;
		return kCMFormatDescriptionError_InvalidParameter;
	}
	CMFormatDescriptionRef genericDesc = NULL;
	OSStatus err = CMFormatDescriptionCreate(allocator, kCMMediaType_Video, codecType, extensions, &genericDesc);
	if (err != 0) {
		return err;
	}
	struct opaqueCMFormatDescription *mut = (struct opaqueCMFormatDescription *)genericDesc;
	mut->width = width;
	mut->height = height;
	*formatDescriptionOut = genericDesc;
	return 0;
}

CM_EXPORT OSStatus
CMVideoFormatDescriptionCreateForImageBuffer(
	CFAllocatorRef allocator,
	CVImageBufferRef imageBuffer,
	CMVideoFormatDescriptionRef *formatDescriptionOut)
{
	if (!formatDescriptionOut || !imageBuffer) {
		if (formatDescriptionOut) *formatDescriptionOut = NULL;
		return kCMFormatDescriptionError_InvalidParameter;
	}
	*formatDescriptionOut = NULL;

	OSType codecType = 0;
	size_t w = 0;
	size_t h = 0;
	if (CFGetTypeID(imageBuffer) == CVPixelBufferGetTypeID()) {
		codecType = CVPixelBufferGetPixelFormatType(imageBuffer);
		w = CVPixelBufferGetWidth(imageBuffer);
		h = CVPixelBufferGetHeight(imageBuffer);
	}
	if (w == 0 || h == 0 || w > INT32_MAX || h > INT32_MAX) {
		return kCMFormatDescriptionError_InvalidParameter;
	}

	cm_ensure_keys();
	CFMutableDictionaryRef ext = CFDictionaryCreateMutable(
		allocator ? allocator : kCFAllocatorDefault, 0,
		&kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	if (ext) {
		CFDictionaryRef propagated = CVBufferGetAttachments(imageBuffer, kCVAttachmentMode_ShouldPropagate);
		if (propagated) {
			CFIndex count = CFDictionaryGetCount(propagated);
			if (count > 0) {
				const void **keys = malloc((size_t)count * sizeof(void *));
				const void **vals = malloc((size_t)count * sizeof(void *));
				if (keys && vals) {
					CFDictionaryGetKeysAndValues(propagated, keys, vals);
					for (CFIndex i = 0; i < count; i++) {
						CFDictionarySetValue(ext, keys[i], vals[i]);
					}
				}
				free(keys);
				free(vals);
			}
		}
		if (CFGetTypeID(imageBuffer) == CVPixelBufferGetTypeID() && sKeyBytesPerRow) {
			size_t bpr = CVPixelBufferGetBytesPerRow(imageBuffer);
			int64_t bpr64 = (int64_t)bpr;
			CFNumberRef bprNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &bpr64);
			if (bprNum) {
				CFDictionarySetValue(ext, sKeyBytesPerRow, bprNum);
				CFRelease(bprNum);
			}
		}
	}

	OSStatus err = CMVideoFormatDescriptionCreate(
		allocator, codecType, (int32_t)w, (int32_t)h, ext, formatDescriptionOut);
	if (ext) {
		CFRelease(ext);
	}
	return err;
}

CM_EXPORT CMMediaType
CMFormatDescriptionGetMediaType(CMFormatDescriptionRef desc)
{
	if (!desc || CFGetTypeID(desc) != CMFormatDescriptionGetTypeID()) {
		return 0;
	}
	return desc->mediaType;
}

CM_EXPORT FourCharCode
CMFormatDescriptionGetMediaSubType(CMFormatDescriptionRef desc)
{
	if (!desc || CFGetTypeID(desc) != CMFormatDescriptionGetTypeID()) {
		return 0;
	}
	return desc->mediaSubType;
}

CM_EXPORT CFDictionaryRef
CMFormatDescriptionGetExtensions(CMFormatDescriptionRef desc)
{
	if (!desc || CFGetTypeID(desc) != CMFormatDescriptionGetTypeID()) {
		return NULL;
	}
	return desc->extensions;
}

CM_EXPORT CFPropertyListRef
CMFormatDescriptionGetExtension(CMFormatDescriptionRef desc, CFStringRef extensionKey)
{
	if (!desc || !extensionKey || CFGetTypeID(desc) != CMFormatDescriptionGetTypeID()) {
		return NULL;
	}
	if (!desc->extensions) {
		return NULL;
	}
	return CFDictionaryGetValue(desc->extensions, extensionKey);
}

CM_EXPORT CMVideoDimensions
CMVideoFormatDescriptionGetDimensions(CMVideoFormatDescriptionRef videoDesc)
{
	CMVideoDimensions dims = { 0, 0 };
	if (!videoDesc || CFGetTypeID(videoDesc) != CMFormatDescriptionGetTypeID()) {
		return dims;
	}
	dims.width = videoDesc->width;
	dims.height = videoDesc->height;
	return dims;
}

CM_EXPORT OSStatus
CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
	CMFormatDescriptionRef videoDesc,
	size_t parameterSetIndex,
	const uint8_t **parameterSetPointerOut,
	size_t *parameterSetSizeOut,
	size_t *parameterSetCountOut,
	int *NALUnitHeaderLengthOut)
{
	if (!videoDesc || CFGetTypeID(videoDesc) != CMFormatDescriptionGetTypeID()) {
		return kCMFormatDescriptionError_InvalidParameter;
	}
	if (videoDesc->mediaType != kCMMediaType_Video) {
		return kCMFormatDescriptionError_InvalidParameter;
	}

	cm_ensure_keys();
	CFTypeRef atomsObj = CMFormatDescriptionGetExtension(
		videoDesc, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
	if (!atomsObj || CFGetTypeID(atomsObj) != CFDictionaryGetTypeID()) {
		return kCMFormatDescriptionError_ValueNotAvailable;
	}
	CFDataRef avcC = (CFDataRef)CFDictionaryGetValue((CFDictionaryRef)atomsObj, sKeyAvcC);
	if (!avcC || CFGetTypeID(avcC) != CFDataGetTypeID()) {
		return kCMFormatDescriptionError_ValueNotAvailable;
	}

	const uint8_t *bytes = CFDataGetBytePtr(avcC);
	CFIndex rawLen = CFDataGetLength(avcC);
	if (!bytes || rawLen < 7) {
		return kCMFormatDescriptionError_InvalidParameter;
	}
	size_t len = (size_t)rawLen;
	int nalLen = (int)(bytes[4] & 0x03) + 1;
	if (nalLen == 3) {
		return kCMFormatDescriptionError_InvalidParameter;
	}

	size_t pos = 5;
	size_t numSPS = bytes[pos++] & 0x1F;
	size_t total = 0;
	const uint8_t *foundPtr = NULL;
	size_t foundSize = 0;

	for (size_t i = 0; i < numSPS; i++) {
		if (pos + 2 > len) {
			return kCMFormatDescriptionError_InvalidParameter;
		}
		size_t nalSize = ((size_t)bytes[pos] << 8) | (size_t)bytes[pos + 1];
		pos += 2;
		if (pos + nalSize > len) {
			return kCMFormatDescriptionError_InvalidParameter;
		}
		if (total == parameterSetIndex) {
			foundPtr = bytes + pos;
			foundSize = nalSize;
		}
		pos += nalSize;
		total++;
	}

	if (pos >= len) {
		return kCMFormatDescriptionError_InvalidParameter;
	}
	size_t numPPS = bytes[pos++];
	for (size_t i = 0; i < numPPS; i++) {
		if (pos + 2 > len) {
			return kCMFormatDescriptionError_InvalidParameter;
		}
		size_t nalSize = ((size_t)bytes[pos] << 8) | (size_t)bytes[pos + 1];
		pos += 2;
		if (pos + nalSize > len) {
			return kCMFormatDescriptionError_InvalidParameter;
		}
		if (total == parameterSetIndex) {
			foundPtr = bytes + pos;
			foundSize = nalSize;
		}
		pos += nalSize;
		total++;
	}

	if (NALUnitHeaderLengthOut) {
		*NALUnitHeaderLengthOut = nalLen;
	}
	if (parameterSetCountOut) {
		*parameterSetCountOut = total;
	}
	if (parameterSetPointerOut || parameterSetSizeOut) {
		if (parameterSetIndex >= total) {
			return kCMFormatDescriptionError_InvalidParameter;
		}
		if (parameterSetPointerOut) {
			*parameterSetPointerOut = foundPtr;
		}
		if (parameterSetSizeOut) {
			*parameterSetSizeOut = foundSize;
		}
	}
	return 0;
}

/* ------------------------------------------------------------------ */
/* CMAttachmentBearer                                                  */
/* ------------------------------------------------------------------ */

CM_EXPORT void
CMSetAttachment(CMAttachmentBearerRef target, CFStringRef key, CFTypeRef value, CMAttachmentMode attachmentMode)
{
	if (!target || !key) return;
	if (CFGetTypeID(target) == CVPixelBufferGetTypeID()) {
		CVBufferSetAttachment((CVBufferRef)target, key, value, (CVAttachmentMode)attachmentMode);
		return;
	}
	CMAttachmentStorage *st = cm_get_attachment_storage(target);
	if (st) {
		cm_attachments_set(st, key, value, attachmentMode);
	}
}

CM_EXPORT CFTypeRef
CMGetAttachment(CMAttachmentBearerRef target, CFStringRef key, CMAttachmentMode *attachmentModeOut)
{
	if (!target || !key) return NULL;
	if (CFGetTypeID(target) == CVPixelBufferGetTypeID()) {
		CVAttachmentMode cvMode = kCVAttachmentMode_ShouldNotPropagate;
		CFTypeRef val = CVBufferGetAttachment((CVBufferRef)target, key, attachmentModeOut ? &cvMode : NULL);
		if (val && attachmentModeOut) {
			*attachmentModeOut = (CMAttachmentMode)cvMode;
		}
		return val;
	}
	CMAttachmentStorage *st = cm_get_attachment_storage(target);
	if (!st) return NULL;
	if (st->propagated) {
		CFTypeRef v = CFDictionaryGetValue(st->propagated, key);
		if (v) {
			if (attachmentModeOut) *attachmentModeOut = kCMAttachmentMode_ShouldPropagate;
			return v;
		}
	}
	if (st->nonPropagated) {
		CFTypeRef v = CFDictionaryGetValue(st->nonPropagated, key);
		if (v) {
			if (attachmentModeOut) *attachmentModeOut = kCMAttachmentMode_ShouldNotPropagate;
			return v;
		}
	}
	return NULL;
}

CM_EXPORT void
CMRemoveAttachment(CMAttachmentBearerRef target, CFStringRef key)
{
	if (!target || !key) return;
	if (CFGetTypeID(target) == CVPixelBufferGetTypeID()) {
		CVBufferRemoveAttachment((CVBufferRef)target, key);
		return;
	}
	CMAttachmentStorage *st = cm_get_attachment_storage(target);
	if (!st) return;
	if (st->propagated) CFDictionaryRemoveValue(st->propagated, key);
	if (st->nonPropagated) CFDictionaryRemoveValue(st->nonPropagated, key);
}

CM_EXPORT void
CMRemoveAllAttachments(CMAttachmentBearerRef target)
{
	if (!target) return;
	if (CFGetTypeID(target) == CVPixelBufferGetTypeID()) {
		CVBufferRemoveAllAttachments((CVBufferRef)target);
		return;
	}
	CMAttachmentStorage *st = cm_get_attachment_storage(target);
	if (!st) return;
	if (st->propagated) CFDictionaryRemoveAllValues(st->propagated);
	if (st->nonPropagated) CFDictionaryRemoveAllValues(st->nonPropagated);
}

CM_EXPORT CFDictionaryRef
CMCopyDictionaryOfAttachments(
	CFAllocatorRef allocator,
	CMAttachmentBearerRef target,
	CMAttachmentMode attachmentMode)
{
	if (!target) {
		return NULL;
	}
	if (attachmentMode != kCMAttachmentMode_ShouldNotPropagate &&
	    attachmentMode != kCMAttachmentMode_ShouldPropagate) {
		return NULL;
	}
	if (CFGetTypeID(target) == CVPixelBufferGetTypeID()) {
		CFDictionaryRef dict = CVBufferGetAttachments((CVBufferRef)target, (CVAttachmentMode)attachmentMode);
		if (!dict || CFDictionaryGetCount(dict) == 0) {
			return NULL;
		}
		return CFDictionaryCreateCopy(allocator ? allocator : kCFAllocatorDefault, dict);
	}
	CMAttachmentStorage *st = cm_get_attachment_storage(target);
	if (!st) {
		return NULL;
	}
	return cm_attachments_copy_dict(allocator, st, attachmentMode);
}

/* ------------------------------------------------------------------ */
/* CMSampleBuffer                                                      */
/* ------------------------------------------------------------------ */

static CFTypeID kCMSampleBufferTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t kCMSampleBufferOnce = PTHREAD_ONCE_INIT;

static void
CMSampleBufferFinalize(CFTypeRef cf)
{
	struct opaqueCMSampleBuffer *sb = (struct opaqueCMSampleBuffer *)cf;
	if (sb->dataBuffer) {
		CFRelease(sb->dataBuffer);
		sb->dataBuffer = NULL;
	}
	if (sb->imageBuffer) {
		CFRelease(sb->imageBuffer);
		sb->imageBuffer = NULL;
	}
	if (sb->formatDescription) {
		CFRelease(sb->formatDescription);
		sb->formatDescription = NULL;
	}
	free(sb->sampleTimingArray);
	sb->sampleTimingArray = NULL;
	free(sb->sampleSizeArray);
	sb->sampleSizeArray = NULL;
	if (sb->sampleAttachmentsArray) {
		CFRelease(sb->sampleAttachmentsArray);
		sb->sampleAttachmentsArray = NULL;
	}
	cm_attachments_destroy(&sb->attachments);
}

static const CFRuntimeClass kCMSampleBufferClass = {
	0,
	"CMSampleBuffer",
	NULL,
	NULL,
	CMSampleBufferFinalize,
	NULL,
	NULL,
	NULL,
	NULL
};

static void
CMSampleBufferRegisterClass(void)
{
	kCMSampleBufferTypeID = _CFRuntimeRegisterClass(&kCMSampleBufferClass);
}

CM_EXPORT CFTypeID
CMSampleBufferGetTypeID(void)
{
	pthread_once(&kCMSampleBufferOnce, CMSampleBufferRegisterClass);
	return kCMSampleBufferTypeID;
}

CM_EXPORT OSStatus
CMSampleBufferCreate(
	CFAllocatorRef allocator,
	CMBlockBufferRef dataBuffer,
	Boolean dataReady,
	CMSampleBufferMakeDataReadyCallback makeDataReadyCallback,
	void *makeDataReadyRefcon,
	CMFormatDescriptionRef formatDescription,
	CMItemCount numSamples,
	CMItemCount numSampleTimingEntries,
	const CMSampleTimingInfo *sampleTimingArray,
	CMItemCount numSampleSizeEntries,
	const size_t *sampleSizeArray,
	CMSampleBufferRef *sampleBufferOut)
{
	if (!sampleBufferOut) {
		return kCMSampleBufferError_RequiredParameterMissing;
	}
	*sampleBufferOut = NULL;

	if (numSamples < 0) {
		return kCMSampleBufferError_RequiredParameterMissing;
	}
	if (numSampleTimingEntries != 0 && numSampleTimingEntries != 1 && numSampleTimingEntries != numSamples) {
		return kCMSampleBufferError_InvalidEntryCount;
	}
	if (numSampleSizeEntries != 0 && numSampleSizeEntries != 1 && numSampleSizeEntries != numSamples) {
		return kCMSampleBufferError_InvalidEntryCount;
	}
	if (numSampleTimingEntries > 0 && !sampleTimingArray) {
		return kCMSampleBufferError_RequiredParameterMissing;
	}
	if (numSampleSizeEntries > 0 && !sampleSizeArray) {
		return kCMSampleBufferError_RequiredParameterMissing;
	}

	CFAllocatorRef alloc = allocator ? allocator : kCFAllocatorDefault;
	CFIndex extra = (CFIndex)(sizeof(struct opaqueCMSampleBuffer) - sizeof(CFRuntimeBase));
	struct opaqueCMSampleBuffer *sb = (struct opaqueCMSampleBuffer *)_CFRuntimeCreateInstance(
		alloc, CMSampleBufferGetTypeID(), extra, NULL);
	if (!sb) {
		return kCMSampleBufferError_AllocationFailed;
	}
	memset(((char *)sb) + sizeof(CFRuntimeBase), 0, (size_t)extra);

	if (numSampleTimingEntries > 0) {
		sb->sampleTimingArray = malloc((size_t)numSampleTimingEntries * sizeof(CMSampleTimingInfo));
		if (!sb->sampleTimingArray) {
			CFRelease(sb);
			return kCMSampleBufferError_AllocationFailed;
		}
		memcpy(sb->sampleTimingArray, sampleTimingArray,
			(size_t)numSampleTimingEntries * sizeof(CMSampleTimingInfo));
	}
	if (numSampleSizeEntries > 0) {
		sb->sampleSizeArray = malloc((size_t)numSampleSizeEntries * sizeof(size_t));
		if (!sb->sampleSizeArray) {
			CFRelease(sb);
			return kCMSampleBufferError_AllocationFailed;
		}
		memcpy(sb->sampleSizeArray, sampleSizeArray,
			(size_t)numSampleSizeEntries * sizeof(size_t));
	}

	if (dataBuffer) {
		sb->dataBuffer = (CMBlockBufferRef)CFRetain(dataBuffer);
	}
	if (formatDescription) {
		sb->formatDescription = (CMFormatDescriptionRef)CFRetain(formatDescription);
	}
	sb->dataReady = dataReady ? true : false;
	sb->makeDataReadyCallback = makeDataReadyCallback;
	sb->makeDataReadyRefcon = makeDataReadyRefcon;
	sb->numSamples = numSamples;
	sb->numSampleTimingEntries = numSampleTimingEntries;
	sb->numSampleSizeEntries = numSampleSizeEntries;

	*sampleBufferOut = sb;
	return 0;
}

CM_EXPORT OSStatus
CMSampleBufferCreateReady(
	CFAllocatorRef allocator,
	CMBlockBufferRef dataBuffer,
	CMFormatDescriptionRef formatDescription,
	CMItemCount numSamples,
	CMItemCount numSampleTimingEntries,
	const CMSampleTimingInfo *sampleTimingArray,
	CMItemCount numSampleSizeEntries,
	const size_t *sampleSizeArray,
	CMSampleBufferRef *sampleBufferOut)
{
	return CMSampleBufferCreate(
		allocator, dataBuffer, true, NULL, NULL,
		formatDescription, numSamples,
		numSampleTimingEntries, sampleTimingArray,
		numSampleSizeEntries, sampleSizeArray,
		sampleBufferOut);
}

CM_EXPORT OSStatus
CMSampleBufferCreateForImageBuffer(
	CFAllocatorRef allocator,
	CVImageBufferRef imageBuffer,
	Boolean dataReady,
	CMSampleBufferMakeDataReadyCallback makeDataReadyCallback,
	void *makeDataReadyRefcon,
	CMVideoFormatDescriptionRef formatDescription,
	const CMSampleTimingInfo *sampleTiming,
	CMSampleBufferRef *sampleBufferOut)
{
	if (!sampleBufferOut) {
		return kCMSampleBufferError_RequiredParameterMissing;
	}
	*sampleBufferOut = NULL;
	if (!imageBuffer || !formatDescription || !sampleTiming) {
		return kCMSampleBufferError_RequiredParameterMissing;
	}

	CFAllocatorRef alloc = allocator ? allocator : kCFAllocatorDefault;
	CFIndex extra = (CFIndex)(sizeof(struct opaqueCMSampleBuffer) - sizeof(CFRuntimeBase));
	struct opaqueCMSampleBuffer *sb = (struct opaqueCMSampleBuffer *)_CFRuntimeCreateInstance(
		alloc, CMSampleBufferGetTypeID(), extra, NULL);
	if (!sb) {
		return kCMSampleBufferError_AllocationFailed;
	}
	memset(((char *)sb) + sizeof(CFRuntimeBase), 0, (size_t)extra);

	sb->sampleTimingArray = malloc(sizeof(CMSampleTimingInfo));
	if (!sb->sampleTimingArray) {
		CFRelease(sb);
		return kCMSampleBufferError_AllocationFailed;
	}
	*sb->sampleTimingArray = *sampleTiming;
	sb->numSampleTimingEntries = 1;
	sb->numSamples = 1;
	sb->imageBuffer = (CVImageBufferRef)CFRetain(imageBuffer);
	sb->formatDescription = (CMFormatDescriptionRef)CFRetain(formatDescription);
	sb->dataReady = dataReady ? true : false;
	sb->makeDataReadyCallback = makeDataReadyCallback;
	sb->makeDataReadyRefcon = makeDataReadyRefcon;

	*sampleBufferOut = sb;
	return 0;
}

CM_EXPORT OSStatus
CMSampleBufferCreateReadyWithImageBuffer(
	CFAllocatorRef allocator,
	CVImageBufferRef imageBuffer,
	CMVideoFormatDescriptionRef formatDescription,
	const CMSampleTimingInfo *sampleTiming,
	CMSampleBufferRef *sampleBufferOut)
{
	return CMSampleBufferCreateForImageBuffer(
		allocator, imageBuffer, true, NULL, NULL,
		formatDescription, sampleTiming, sampleBufferOut);
}

CM_EXPORT Boolean
CMSampleBufferIsValid(CMSampleBufferRef sbuf)
{
	if (!sbuf || CFGetTypeID(sbuf) != CMSampleBufferGetTypeID()) {
		return false;
	}
	return !sbuf->invalidated;
}

CM_EXPORT OSStatus
CMSampleBufferInvalidate(CMSampleBufferRef sbuf)
{
	if (!sbuf || CFGetTypeID(sbuf) != CMSampleBufferGetTypeID()) {
		return kCMSampleBufferError_RequiredParameterMissing;
	}
	sbuf->invalidated = true;
	return 0;
}

CM_EXPORT Boolean
CMSampleBufferDataIsReady(CMSampleBufferRef sbuf)
{
	if (!CMSampleBufferIsValid(sbuf)) {
		return false;
	}
	return sbuf->dataReady;
}

CM_EXPORT CMBlockBufferRef
CMSampleBufferGetDataBuffer(CMSampleBufferRef sbuf)
{
	if (!CMSampleBufferIsValid(sbuf)) {
		return NULL;
	}
	return sbuf->dataBuffer;
}

CM_EXPORT CVImageBufferRef
CMSampleBufferGetImageBuffer(CMSampleBufferRef sbuf)
{
	if (!CMSampleBufferIsValid(sbuf)) {
		return NULL;
	}
	return sbuf->imageBuffer;
}

CM_EXPORT CMFormatDescriptionRef
CMSampleBufferGetFormatDescription(CMSampleBufferRef sbuf)
{
	if (!CMSampleBufferIsValid(sbuf)) {
		return NULL;
	}
	return sbuf->formatDescription;
}

CM_EXPORT CMItemCount
CMSampleBufferGetNumSamples(CMSampleBufferRef sbuf)
{
	if (!CMSampleBufferIsValid(sbuf)) {
		return 0;
	}
	return sbuf->numSamples;
}

CM_EXPORT CMTime
CMSampleBufferGetPresentationTimeStamp(CMSampleBufferRef sbuf)
{
	if (!CMSampleBufferIsValid(sbuf) || sbuf->numSamples == 0 ||
	    sbuf->numSampleTimingEntries == 0 || !sbuf->sampleTimingArray) {
		return kCMTimeInvalid;
	}
	CMTime earliest = sbuf->sampleTimingArray[0].presentationTimeStamp;
	for (CMItemCount i = 1; i < sbuf->numSampleTimingEntries; i++) {
		CMTime cand = sbuf->sampleTimingArray[i].presentationTimeStamp;
		if (CMTIME_IS_VALID(cand) && (!CMTIME_IS_VALID(earliest) || CMTimeCompare(cand, earliest) < 0)) {
			earliest = cand;
		}
	}
	return earliest;
}

CM_EXPORT CMTime
CMSampleBufferGetDecodeTimeStamp(CMSampleBufferRef sbuf)
{
	if (!CMSampleBufferIsValid(sbuf) || sbuf->numSamples == 0 ||
	    sbuf->numSampleTimingEntries == 0 || !sbuf->sampleTimingArray) {
		return kCMTimeInvalid;
	}
	return sbuf->sampleTimingArray[0].decodeTimeStamp;
}

CM_EXPORT CMTime
CMSampleBufferGetDuration(CMSampleBufferRef sbuf)
{
	if (!CMSampleBufferIsValid(sbuf) || sbuf->numSamples == 0 ||
	    sbuf->numSampleTimingEntries == 0 || !sbuf->sampleTimingArray) {
		return kCMTimeInvalid;
	}
	if (sbuf->numSampleTimingEntries == 1) {
		CMTime d = sbuf->sampleTimingArray[0].duration;
		if (!CMTIME_IS_NUMERIC(d) || sbuf->numSamples == 1) {
			return d;
		}
		__int128 total = (__int128)d.value * (__int128)sbuf->numSamples;
		return cm_make_rational_i128(total, d.timescale, d.flags, d.epoch);
	}
	CMTime total = sbuf->sampleTimingArray[0].duration;
	for (CMItemCount i = 1; i < sbuf->numSampleTimingEntries; i++) {
		total = CMTimeAdd(total, sbuf->sampleTimingArray[i].duration);
	}
	return total;
}

CM_EXPORT CMTime
CMSampleBufferGetOutputDuration(CMSampleBufferRef sbuf)
{
	return CMSampleBufferGetDuration(sbuf);
}

CM_EXPORT CMTime
CMSampleBufferGetOutputPresentationTimeStamp(CMSampleBufferRef sbuf)
{
	return CMSampleBufferGetPresentationTimeStamp(sbuf);
}

CM_EXPORT size_t
CMSampleBufferGetSampleSize(CMSampleBufferRef sbuf, CMItemIndex sampleIndex)
{
	if (!CMSampleBufferIsValid(sbuf) || sbuf->imageBuffer != NULL ||
	    sampleIndex < 0 || sampleIndex >= sbuf->numSamples ||
	    sbuf->numSampleSizeEntries == 0 || !sbuf->sampleSizeArray) {
		return 0;
	}
	if (sbuf->numSampleSizeEntries == 1) {
		return sbuf->sampleSizeArray[0];
	}
	return sbuf->sampleSizeArray[sampleIndex];
}

CM_EXPORT size_t
CMSampleBufferGetTotalSampleSize(CMSampleBufferRef sbuf)
{
	if (!CMSampleBufferIsValid(sbuf) || sbuf->imageBuffer != NULL ||
	    sbuf->numSampleSizeEntries == 0 || !sbuf->sampleSizeArray) {
		return 0;
	}
	if (sbuf->numSampleSizeEntries == 1) {
		return sbuf->sampleSizeArray[0] * (size_t)sbuf->numSamples;
	}
	size_t total = 0;
	for (CMItemCount i = 0; i < sbuf->numSampleSizeEntries; i++) {
		total += sbuf->sampleSizeArray[i];
	}
	return total;
}

CM_EXPORT CFArrayRef
CMSampleBufferGetSampleAttachmentsArray(CMSampleBufferRef sbuf, Boolean createIfNecessary)
{
	if (!CMSampleBufferIsValid(sbuf)) {
		return NULL;
	}
	if (!sbuf->sampleAttachmentsArray && createIfNecessary) {
		CFAllocatorRef alloc = CFGetAllocator(sbuf);
		CFMutableArrayRef arr = CFArrayCreateMutable(alloc, sbuf->numSamples, &kCFTypeArrayCallBacks);
		if (!arr) {
			return NULL;
		}
		for (CMItemCount i = 0; i < sbuf->numSamples; i++) {
			CFMutableDictionaryRef dict = CFDictionaryCreateMutable(
				alloc, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
			if (!dict) {
				CFRelease(arr);
				return NULL;
			}
			CFArrayAppendValue(arr, dict);
			CFRelease(dict);
		}
		sbuf->sampleAttachmentsArray = arr;
	}
	return sbuf->sampleAttachmentsArray;
}
