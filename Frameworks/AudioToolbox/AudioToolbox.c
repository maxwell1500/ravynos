/*
 * AudioToolbox -- AudioConverter, AudioFormat, and AudioFileStream runtime for ravynOS.
 */

#include <CoreFoundation/CoreFoundation.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define AT_FOURCC(a, b, c, d) \
	(((UInt32)(uint8_t)(a) << 24) | ((UInt32)(uint8_t)(b) << 16) | \
	 ((UInt32)(uint8_t)(c) << 8) | (UInt32)(uint8_t)(d))

/* ------------------------------------------------------------------ */
/* CoreAudio / AudioToolbox ABI Types                                  */
/* ------------------------------------------------------------------ */

typedef UInt32 AudioFormatID;
typedef UInt32 AudioFormatFlags;
typedef UInt32 AudioChannelLayoutTag;
typedef UInt32 AudioChannelLabel;
typedef UInt32 AudioChannelBitmap;
typedef UInt32 AudioConverterPropertyID;
typedef UInt32 AudioFormatPropertyID;
typedef UInt32 AudioFileTypeID;
typedef UInt32 AudioFileStreamPropertyID;
typedef UInt32 AudioFileStreamParseFlags;
typedef UInt32 AudioFileStreamPropertyFlags;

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

typedef struct AudioStreamPacketDescription {
	SInt64 mStartOffset;
	UInt32 mVariableFramesInPacket;
	UInt32 mDataByteSize;
} AudioStreamPacketDescription;

typedef struct AudioChannelDescription {
	AudioChannelLabel mChannelLabel;
	UInt32 mChannelFlags;
	Float32 mCoordinates[3];
} AudioChannelDescription;

typedef struct AudioChannelLayout {
	AudioChannelLayoutTag mChannelLayoutTag;
	AudioChannelBitmap mChannelBitmap;
	UInt32 mNumberChannelDescriptions;
	AudioChannelDescription mChannelDescriptions[1];
} AudioChannelLayout;

typedef struct AudioFormatListItem {
	AudioStreamBasicDescription mASBD;
	AudioChannelLayoutTag mChannelLayoutTag;
} AudioFormatListItem;

typedef struct AudioConverterPrimeInfo {
	UInt32 leadingFrames;
	UInt32 trailingFrames;
} AudioConverterPrimeInfo;

typedef struct OpaqueAudioConverter *AudioConverterRef;
typedef struct OpaqueAudioFileStreamID *AudioFileStreamID;

typedef OSStatus (*AudioConverterComplexInputDataProc)(
	AudioConverterRef inAudioConverter,
	UInt32 *ioNumberDataPackets,
	AudioBufferList *ioData,
	AudioStreamPacketDescription **outDataPacketDescription,
	void *inUserData);

typedef void (*AudioFileStream_PropertyListenerProc)(
	void *inClientData,
	AudioFileStreamID inAudioFileStream,
	AudioFileStreamPropertyID inPropertyID,
	AudioFileStreamPropertyFlags *ioFlags);

typedef void (*AudioFileStream_PacketsProc)(
	void *inClientData,
	UInt32 inNumberBytes,
	UInt32 inNumberPackets,
	const void *inInputData,
	AudioStreamPacketDescription *inPacketDescriptions);

enum {
	kAudioFormatLinearPCM = AT_FOURCC('l', 'p', 'c', 'm'),
	kAudioFormatFlagIsFloat = (1u << 0),
	kAudioFormatFlagIsBigEndian = (1u << 1),
	kAudioFormatFlagIsSignedInteger = (1u << 2),
	kAudioFormatFlagIsPacked = (1u << 3),
	kAudioFormatFlagIsAlignedHigh = (1u << 4),
	kAudioFormatFlagIsNonInterleaved = (1u << 5)
};

enum {
	kAudioConverterPropertyMinimumInputBufferSize = AT_FOURCC('m', 'i', 'b', 's'),
	kAudioConverterPropertyMinimumOutputBufferSize = AT_FOURCC('m', 'o', 'b', 's'),
	kAudioConverterPropertyMaximumInputPacketSize = AT_FOURCC('x', 'i', 'p', 's'),
	kAudioConverterPropertyMaximumOutputPacketSize = AT_FOURCC('x', 'o', 'p', 's'),
	kAudioConverterPropertyCalculateInputBufferSize = AT_FOURCC('c', 'i', 'b', 's'),
	kAudioConverterPropertyCalculateOutputBufferSize = AT_FOURCC('c', 'o', 'b', 's'),
	kAudioConverterSampleRateConverterComplexity = AT_FOURCC('s', 'r', 'c', 'a'),
	kAudioConverterSampleRateConverterQuality = AT_FOURCC('s', 'r', 'c', 'q'),
	kAudioConverterSampleRateConverterInitialPhase = AT_FOURCC('s', 'r', 'c', 'p'),
	kAudioConverterCodecQuality = AT_FOURCC('c', 'd', 'q', 'u'),
	kAudioConverterPrimeMethod = AT_FOURCC('p', 'r', 'm', 'm'),
	kAudioConverterPrimeInfo = AT_FOURCC('p', 'r', 'i', 'm'),
	kAudioConverterChannelMap = AT_FOURCC('c', 'h', 'm', 'p'),
	kAudioConverterInputChannelLayout = AT_FOURCC('i', 'c', 'l', ' '),
	kAudioConverterOutputChannelLayout = AT_FOURCC('o', 'c', 'l', ' '),
	kAudioConverterCurrentOutputStreamDescription = AT_FOURCC('a', 'c', 'o', 'd'),
	kAudioConverterCurrentInputStreamDescription = AT_FOURCC('a', 'c', 'i', 'd'),
	kAudioConverterPropertyPerformDownmix = AT_FOURCC('d', 'm', 'i', 'x')
};

enum {
	kAudioConverterErr_FormatNotSupported = AT_FOURCC('f', 'm', 't', '?'),
	kAudioConverterErr_OperationNotSupported = 0x6F703F3Fu,
	kAudioConverterErr_PropertyNotSupported = AT_FOURCC('p', 'r', 'o', 'p'),
	kAudioConverterErr_InvalidInputSize = AT_FOURCC('i', 'n', 's', 'z'),
	kAudioConverterErr_InvalidOutputSize = AT_FOURCC('o', 't', 's', 'z'),
	kAudioConverterErr_UnspecifiedError = AT_FOURCC('w', 'h', 'a', 't'),
	kAudioConverterErr_BadPropertySizeError = AT_FOURCC('!', 's', 'i', 'z'),
	kAudioConverterErr_InputSampleRateOutOfRange = AT_FOURCC('!', 'i', 's', 'r'),
	kAudioConverterErr_OutputSampleRateOutOfRange = AT_FOURCC('!', 'o', 's', 'r')
};

enum {
	kAudioFormatProperty_FormatInfo = AT_FOURCC('f', 'm', 't', 'i'),
	kAudioFormatProperty_FormatName = AT_FOURCC('f', 'n', 'a', 'm'),
	kAudioFormatProperty_EncodeFormatIDs = AT_FOURCC('a', 'c', 'o', 'f'),
	kAudioFormatProperty_DecodeFormatIDs = AT_FOURCC('a', 'c', 'i', 'f'),
	kAudioFormatProperty_FormatList = AT_FOURCC('f', 'l', 's', 't'),
	kAudioFormatProperty_OutputFormatList = AT_FOURCC('o', 'f', 'l', 's'),
	kAudioFormatProperty_FormatIsVBR = AT_FOURCC('f', 'v', 'b', 'r'),
	kAudioFormatProperty_FormatIsExternallyFramed = AT_FOURCC('f', 'e', 'x', 'f'),
	kAudioFormatProperty_FormatIsEncrypted = AT_FOURCC('c', 'r', 'y', 'p'),
	kAudioFormatProperty_NumberOfChannelsForLayout = AT_FOURCC('n', 'c', 'h', 'm'),
	kAudioFormatProperty_ChannelLayoutName = AT_FOURCC('l', 'o', 'n', 'm'),
	kAudioFormatProperty_ChannelLayoutSimpleName = AT_FOURCC('l', 's', 'n', 'm'),

	kAudioFormatUnspecifiedError = AT_FOURCC('w', 'h', 'a', 't'),
	kAudioFormatUnsupportedPropertyError = AT_FOURCC('p', 'r', 'o', 'p'),
	kAudioFormatBadPropertySizeError = AT_FOURCC('!', 's', 'i', 'z'),
	kAudioFormatBadSpecifierSizeError = AT_FOURCC('!', 's', 'p', 'c'),
	kAudioFormatUnsupportedDataFormatError = AT_FOURCC('f', 'm', 't', '?')
};

enum {
	kAudioFileStreamProperty_ReadyToProducePackets = AT_FOURCC('r', 'e', 'd', 'y'),
	kAudioFileStreamProperty_FileFormat = AT_FOURCC('f', 'f', 'm', 't'),
	kAudioFileStreamProperty_DataFormat = AT_FOURCC('d', 'f', 'm', 't'),

	kAudioFileStreamError_UnsupportedFileType = AT_FOURCC('t', 'y', 'p', '?'),
	kAudioFileStreamError_UnsupportedProperty = AT_FOURCC('p', 't', 'y', '?'),
	kAudioFileStreamError_BadPropertySize = AT_FOURCC('!', 's', 'i', 'z'),
	kAudioFileStreamError_ValueUnknown = AT_FOURCC('u', 'n', 'k', 'w')
};

/* ------------------------------------------------------------------ */
/* AudioConverter                                                      */
/* ------------------------------------------------------------------ */

#define AT_MAX_CHANNELS 16

typedef enum ATPcmSampleKind {
	AT_PCM_FLOAT32 = 1,
	AT_PCM_FLOAT64,
	AT_PCM_SINT16,
	AT_PCM_SINT32,
	AT_PCM_SINT8,
	AT_PCM_UINT8
} ATPcmSampleKind;

struct OpaqueAudioConverter {
	AudioStreamBasicDescription src;
	AudioStreamBasicDescription dst;
	ATPcmSampleKind srcKind;
	ATPcmSampleKind dstKind;
	UInt32 srcBytesPerSample;
	UInt32 dstBytesPerSample;
	SInt32 *channelMap;
	UInt32 srcQuality;
	UInt32 srcComplexity;
	UInt32 primeMethod;
	UInt32 performDownmix;

	/* Scratch input buffers offered to inputDataProc */
	void *scratchPtrs[AT_MAX_CHANNELS];
	size_t scratchCapBytes;

	/* Residual normalized input frames (interleaved float32, src.mChannelsPerFrame) */
	float *pendingFrames;
	UInt32 pendingCount;
	UInt32 pendingOffset;
	UInt32 pendingCap;

	/* Linear-interpolation resampler state */
	double srcPhase;
	float prevFrame[AT_MAX_CHANNELS];
	bool hasPrevFrame;
};

static bool
at_classify_pcm(const AudioStreamBasicDescription *asbd, ATPcmSampleKind *outKind,
    UInt32 *outBytesPerSample)
{
	if (asbd == NULL || asbd->mFormatID != kAudioFormatLinearPCM)
		return false;
	if (asbd->mChannelsPerFrame == 0 || asbd->mChannelsPerFrame > AT_MAX_CHANNELS)
		return false;
	if (asbd->mSampleRate <= 0.0)
		return false;

	bool isFloat = (asbd->mFormatFlags & kAudioFormatFlagIsFloat) != 0;
	bool isSigned = (asbd->mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0;

	if (isFloat) {
		if (asbd->mBitsPerChannel == 32) {
			*outKind = AT_PCM_FLOAT32;
			*outBytesPerSample = 4;
			return true;
		}
		if (asbd->mBitsPerChannel == 64) {
			*outKind = AT_PCM_FLOAT64;
			*outBytesPerSample = 8;
			return true;
		}
		return false;
	}

	if (asbd->mBitsPerChannel == 16) {
		*outKind = AT_PCM_SINT16;
		*outBytesPerSample = 2;
		return true;
	}
	if (asbd->mBitsPerChannel == 32) {
		*outKind = AT_PCM_SINT32;
		*outBytesPerSample = 4;
		return true;
	}
	if (asbd->mBitsPerChannel == 8) {
		*outKind = isSigned ? AT_PCM_SINT8 : AT_PCM_UINT8;
		*outBytesPerSample = 1;
		return true;
	}
	return false;
}

static AudioStreamBasicDescription
at_normalize_asbd(const AudioStreamBasicDescription *in, UInt32 bytesPerSample)
{
	AudioStreamBasicDescription out = *in;
	bool nonInterleaved = (out.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
	if (out.mFramesPerPacket == 0)
		out.mFramesPerPacket = 1;
	if (out.mBytesPerFrame == 0)
		out.mBytesPerFrame = (nonInterleaved ? 1 : out.mChannelsPerFrame) * bytesPerSample;
	if (out.mBytesPerPacket == 0)
		out.mBytesPerPacket = out.mBytesPerFrame * out.mFramesPerPacket;
	return out;
}

static inline uint16_t
at_bswap16(uint16_t v)
{
	return (uint16_t)((v >> 8) | (v << 8));
}

static inline uint32_t
at_bswap32(uint32_t v)
{
	return ((v & 0x000000FFu) << 24) |
	       ((v & 0x0000FF00u) << 8) |
	       ((v & 0x00FF0000u) >> 8) |
	       ((v & 0xFF000000u) >> 24);
}

static inline uint64_t
at_bswap64(uint64_t v)
{
	return ((uint64_t)at_bswap32((uint32_t)(v & 0xFFFFFFFFu)) << 32) |
	       (uint64_t)at_bswap32((uint32_t)(v >> 32));
}

static float
at_read_sample(const uint8_t *ptr, ATPcmSampleKind kind, bool bigEndian)
{
	switch (kind) {
	case AT_PCM_FLOAT32: {
		uint32_t u;
		float f;
		memcpy(&u, ptr, 4);
		if (bigEndian)
			u = at_bswap32(u);
		memcpy(&f, &u, 4);
		return f;
	}
	case AT_PCM_FLOAT64: {
		uint64_t u;
		double d;
		memcpy(&u, ptr, 8);
		if (bigEndian)
			u = at_bswap64(u);
		memcpy(&d, &u, 8);
		return (float)d;
	}
	case AT_PCM_SINT16: {
		uint16_t u;
		memcpy(&u, ptr, 2);
		if (bigEndian)
			u = at_bswap16(u);
		int16_t s = (int16_t)u;
		return (float)s / 32768.0f;
	}
	case AT_PCM_SINT32: {
		uint32_t u;
		memcpy(&u, ptr, 4);
		if (bigEndian)
			u = at_bswap32(u);
		int32_t s = (int32_t)u;
		return (float)((double)s / 2147483648.0);
	}
	case AT_PCM_SINT8: {
		int8_t s = (int8_t)ptr[0];
		return (float)s / 128.0f;
	}
	case AT_PCM_UINT8: {
		return ((float)ptr[0] - 128.0f) / 128.0f;
	}
	}
	return 0.0f;
}

static void
at_write_sample(uint8_t *ptr, ATPcmSampleKind kind, bool bigEndian, float v)
{
	switch (kind) {
	case AT_PCM_FLOAT32: {
		uint32_t u;
		memcpy(&u, &v, 4);
		if (bigEndian)
			u = at_bswap32(u);
		memcpy(ptr, &u, 4);
		break;
	}
	case AT_PCM_FLOAT64: {
		double d = (double)v;
		uint64_t u;
		memcpy(&u, &d, 8);
		if (bigEndian)
			u = at_bswap64(u);
		memcpy(ptr, &u, 8);
		break;
	}
	case AT_PCM_SINT16: {
		if (v > 1.0f)
			v = 1.0f;
		else if (v < -1.0f)
			v = -1.0f;
		double scaled = (double)v * 32767.0;
		if (scaled > 32767.0)
			scaled = 32767.0;
		else if (scaled < -32768.0)
			scaled = -32768.0;
		int16_t s = (int16_t)lrint(scaled);
		uint16_t u = (uint16_t)s;
		if (bigEndian)
			u = at_bswap16(u);
		memcpy(ptr, &u, 2);
		break;
	}
	case AT_PCM_SINT32: {
		if (v > 1.0f)
			v = 1.0f;
		else if (v < -1.0f)
			v = -1.0f;
		double scaled = (double)v * 2147483647.0;
		if (scaled > 2147483647.0)
			scaled = 2147483647.0;
		else if (scaled < -2147483648.0)
			scaled = -2147483648.0;
		int32_t s = (int32_t)llrint(scaled);
		uint32_t u = (uint32_t)s;
		if (bigEndian)
			u = at_bswap32(u);
		memcpy(ptr, &u, 4);
		break;
	}
	case AT_PCM_SINT8: {
		if (v > 1.0f)
			v = 1.0f;
		else if (v < -1.0f)
			v = -1.0f;
		int8_t s = (int8_t)lrint((double)v * 127.0);
		ptr[0] = (uint8_t)s;
		break;
	}
	case AT_PCM_UINT8: {
		if (v > 1.0f)
			v = 1.0f;
		else if (v < -1.0f)
			v = -1.0f;
		long s = lrint((double)v * 127.0) + 128;
		if (s < 0)
			s = 0;
		if (s > 255)
			s = 255;
		ptr[0] = (uint8_t)s;
		break;
	}
	}
}

static void
at_map_channels(const struct OpaqueAudioConverter *c, const float *inFrame, float *outFrame)
{
	UInt32 sc = c->src.mChannelsPerFrame;
	UInt32 dc = c->dst.mChannelsPerFrame;

	if (c->channelMap != NULL) {
		for (UInt32 d = 0; d < dc; d++) {
			SInt32 srcIdx = c->channelMap[d];
			outFrame[d] = (srcIdx >= 0 && (UInt32)srcIdx < sc) ? inFrame[srcIdx] : 0.0f;
		}
		return;
	}

	if (sc == dc) {
		memcpy(outFrame, inFrame, dc * sizeof(float));
	} else if (sc == 1) {
		for (UInt32 d = 0; d < dc; d++)
			outFrame[d] = inFrame[0];
	} else if (dc == 1) {
		float sum = 0.0f;
		for (UInt32 s = 0; s < sc; s++)
			sum += inFrame[s];
		outFrame[0] = sum / (float)sc;
	} else if (sc > dc) {
		for (UInt32 d = 0; d < dc; d++)
			outFrame[d] = inFrame[d];
	} else {
		for (UInt32 d = 0; d < sc; d++)
			outFrame[d] = inFrame[d];
		for (UInt32 d = sc; d < dc; d++)
			outFrame[d] = 0.0f;
	}
}

static bool
at_ensure_pending_capacity(struct OpaqueAudioConverter *c, UInt32 additionalFrames)
{
	UInt32 avail = c->pendingCount - c->pendingOffset;
	if (c->pendingOffset > 0 && avail > 0) {
		memmove(c->pendingFrames,
		    c->pendingFrames + (size_t)c->pendingOffset * c->src.mChannelsPerFrame,
		    (size_t)avail * c->src.mChannelsPerFrame * sizeof(float));
	}
	c->pendingOffset = 0;
	c->pendingCount = avail;

	UInt32 needed = avail + additionalFrames;
	if (needed <= c->pendingCap)
		return true;

	UInt32 newCap = (c->pendingCap == 0) ? 1024 : c->pendingCap;
	while (newCap < needed)
		newCap *= 2;
	float *buf = (float *)realloc(c->pendingFrames,
	    (size_t)newCap * c->src.mChannelsPerFrame * sizeof(float));
	if (buf == NULL)
		return false;
	c->pendingFrames = buf;
	c->pendingCap = newCap;
	return true;
}

static bool
at_ensure_scratch(struct OpaqueAudioConverter *c, UInt32 numBufs, size_t bytesPerBuf)
{
	if (bytesPerBuf <= c->scratchCapBytes) {
		bool allPresent = true;
		for (UInt32 i = 0; i < numBufs; i++) {
			if (c->scratchPtrs[i] == NULL) {
				allPresent = false;
				break;
			}
		}
		if (allPresent)
			return true;
	}
	size_t allocSize = (bytesPerBuf > 4096) ? bytesPerBuf : 4096;
	for (UInt32 i = 0; i < numBufs; i++) {
		void *p = realloc(c->scratchPtrs[i], allocSize);
		if (p == NULL)
			return false;
		c->scratchPtrs[i] = p;
	}
	c->scratchCapBytes = allocSize;
	return true;
}

OSStatus
AudioConverterNew(const AudioStreamBasicDescription *inSourceFormat,
    const AudioStreamBasicDescription *inDestinationFormat,
    AudioConverterRef *outAudioConverter)
{
	if (inSourceFormat == NULL || inDestinationFormat == NULL || outAudioConverter == NULL)
		return -50; /* paramErr */
	*outAudioConverter = NULL;

	ATPcmSampleKind srcKind, dstKind;
	UInt32 srcBps, dstBps;
	if (!at_classify_pcm(inSourceFormat, &srcKind, &srcBps) ||
	    !at_classify_pcm(inDestinationFormat, &dstKind, &dstBps)) {
		return kAudioConverterErr_FormatNotSupported;
	}

	struct OpaqueAudioConverter *c = (struct OpaqueAudioConverter *)calloc(1,
	    sizeof(struct OpaqueAudioConverter));
	if (c == NULL)
		return -108; /* memFullErr */

	c->src = at_normalize_asbd(inSourceFormat, srcBps);
	c->dst = at_normalize_asbd(inDestinationFormat, dstBps);
	c->srcKind = srcKind;
	c->dstKind = dstKind;
	c->srcBytesPerSample = srcBps;
	c->dstBytesPerSample = dstBps;
	c->srcQuality = 0x7F;
	c->srcComplexity = AT_FOURCC('n', 'o', 'r', 'm');
	c->primeMethod = 2; /* kConverterPrimeMethod_None */
	*outAudioConverter = c;
	return noErr;
}

OSStatus
AudioConverterDispose(AudioConverterRef inAudioConverter)
{
	if (inAudioConverter == NULL)
		return -50;
	free(inAudioConverter->channelMap);
	free(inAudioConverter->pendingFrames);
	for (UInt32 i = 0; i < AT_MAX_CHANNELS; i++)
		free(inAudioConverter->scratchPtrs[i]);
	free(inAudioConverter);
	return noErr;
}

OSStatus
AudioConverterReset(AudioConverterRef inAudioConverter)
{
	if (inAudioConverter == NULL)
		return -50;
	inAudioConverter->pendingCount = 0;
	inAudioConverter->pendingOffset = 0;
	inAudioConverter->srcPhase = 0.0;
	inAudioConverter->hasPrevFrame = false;
	memset(inAudioConverter->prevFrame, 0, sizeof(inAudioConverter->prevFrame));
	return noErr;
}

OSStatus
AudioConverterGetPropertyInfo(AudioConverterRef inAudioConverter,
    AudioConverterPropertyID inPropertyID,
    UInt32 *outSize,
    Boolean *outWritable)
{
	if (inAudioConverter == NULL)
		return -50;

	UInt32 size = 0;
	Boolean writable = false;

	switch (inPropertyID) {
	case kAudioConverterCurrentInputStreamDescription:
	case kAudioConverterCurrentOutputStreamDescription:
		size = (UInt32)sizeof(AudioStreamBasicDescription);
		break;
	case kAudioConverterPropertyMinimumInputBufferSize:
	case kAudioConverterPropertyMinimumOutputBufferSize:
	case kAudioConverterPropertyMaximumInputPacketSize:
	case kAudioConverterPropertyMaximumOutputPacketSize:
	case kAudioConverterPropertyCalculateInputBufferSize:
	case kAudioConverterPropertyCalculateOutputBufferSize:
		size = (UInt32)sizeof(UInt32);
		break;
	case kAudioConverterSampleRateConverterQuality:
	case kAudioConverterSampleRateConverterComplexity:
	case kAudioConverterPrimeMethod:
	case kAudioConverterPropertyPerformDownmix:
		size = (UInt32)sizeof(UInt32);
		writable = true;
		break;
	case kAudioConverterPrimeInfo:
		size = (UInt32)sizeof(AudioConverterPrimeInfo);
		break;
	case kAudioConverterChannelMap:
		size = inAudioConverter->dst.mChannelsPerFrame * (UInt32)sizeof(SInt32);
		writable = true;
		break;
	default:
		return kAudioConverterErr_PropertyNotSupported;
	}

	if (outSize != NULL)
		*outSize = size;
	if (outWritable != NULL)
		*outWritable = writable;
	return noErr;
}

OSStatus
AudioConverterGetProperty(AudioConverterRef inAudioConverter,
    AudioConverterPropertyID inPropertyID,
    UInt32 *ioPropertyDataSize,
    void *outPropertyData)
{
	if (inAudioConverter == NULL || ioPropertyDataSize == NULL || outPropertyData == NULL)
		return -50;

	switch (inPropertyID) {
	case kAudioConverterCurrentInputStreamDescription:
		if (*ioPropertyDataSize < sizeof(AudioStreamBasicDescription))
			return kAudioConverterErr_BadPropertySizeError;
		*(AudioStreamBasicDescription *)outPropertyData = inAudioConverter->src;
		*ioPropertyDataSize = (UInt32)sizeof(AudioStreamBasicDescription);
		return noErr;
	case kAudioConverterCurrentOutputStreamDescription:
		if (*ioPropertyDataSize < sizeof(AudioStreamBasicDescription))
			return kAudioConverterErr_BadPropertySizeError;
		*(AudioStreamBasicDescription *)outPropertyData = inAudioConverter->dst;
		*ioPropertyDataSize = (UInt32)sizeof(AudioStreamBasicDescription);
		return noErr;
	case kAudioConverterPropertyMinimumInputBufferSize:
	case kAudioConverterPropertyMaximumInputPacketSize:
		if (*ioPropertyDataSize < sizeof(UInt32))
			return kAudioConverterErr_BadPropertySizeError;
		*(UInt32 *)outPropertyData = inAudioConverter->src.mBytesPerPacket;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	case kAudioConverterPropertyMinimumOutputBufferSize:
	case kAudioConverterPropertyMaximumOutputPacketSize:
		if (*ioPropertyDataSize < sizeof(UInt32))
			return kAudioConverterErr_BadPropertySizeError;
		*(UInt32 *)outPropertyData = inAudioConverter->dst.mBytesPerPacket;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	case kAudioConverterPropertyCalculateInputBufferSize: {
		if (*ioPropertyDataSize < sizeof(UInt32))
			return kAudioConverterErr_BadPropertySizeError;
		UInt32 outBytes = *(UInt32 *)outPropertyData;
		UInt32 dstBpf = inAudioConverter->dst.mBytesPerFrame ?
		    inAudioConverter->dst.mBytesPerFrame : 1;
		double outFrames = (double)outBytes / (double)dstBpf;
		double ratio = inAudioConverter->src.mSampleRate / inAudioConverter->dst.mSampleRate;
		UInt32 inFrames = (UInt32)ceil(outFrames * ratio) + 1;
		*(UInt32 *)outPropertyData = inFrames * inAudioConverter->src.mBytesPerFrame;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	}
	case kAudioConverterPropertyCalculateOutputBufferSize: {
		if (*ioPropertyDataSize < sizeof(UInt32))
			return kAudioConverterErr_BadPropertySizeError;
		UInt32 inBytes = *(UInt32 *)outPropertyData;
		UInt32 srcBpf = inAudioConverter->src.mBytesPerFrame ?
		    inAudioConverter->src.mBytesPerFrame : 1;
		double inFrames = (double)inBytes / (double)srcBpf;
		double ratio = inAudioConverter->dst.mSampleRate / inAudioConverter->src.mSampleRate;
		UInt32 outFrames = (UInt32)ceil(inFrames * ratio);
		*(UInt32 *)outPropertyData = outFrames * inAudioConverter->dst.mBytesPerFrame;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	}
	case kAudioConverterSampleRateConverterQuality:
		if (*ioPropertyDataSize < sizeof(UInt32))
			return kAudioConverterErr_BadPropertySizeError;
		*(UInt32 *)outPropertyData = inAudioConverter->srcQuality;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	case kAudioConverterSampleRateConverterComplexity:
		if (*ioPropertyDataSize < sizeof(UInt32))
			return kAudioConverterErr_BadPropertySizeError;
		*(UInt32 *)outPropertyData = inAudioConverter->srcComplexity;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	case kAudioConverterPrimeMethod:
		if (*ioPropertyDataSize < sizeof(UInt32))
			return kAudioConverterErr_BadPropertySizeError;
		*(UInt32 *)outPropertyData = inAudioConverter->primeMethod;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	case kAudioConverterPropertyPerformDownmix:
		if (*ioPropertyDataSize < sizeof(UInt32))
			return kAudioConverterErr_BadPropertySizeError;
		*(UInt32 *)outPropertyData = inAudioConverter->performDownmix;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	case kAudioConverterPrimeInfo: {
		if (*ioPropertyDataSize < sizeof(AudioConverterPrimeInfo))
			return kAudioConverterErr_BadPropertySizeError;
		AudioConverterPrimeInfo *info = (AudioConverterPrimeInfo *)outPropertyData;
		info->leadingFrames = 0;
		info->trailingFrames = 0;
		*ioPropertyDataSize = (UInt32)sizeof(AudioConverterPrimeInfo);
		return noErr;
	}
	case kAudioConverterChannelMap: {
		UInt32 need = inAudioConverter->dst.mChannelsPerFrame * (UInt32)sizeof(SInt32);
		if (*ioPropertyDataSize < need)
			return kAudioConverterErr_BadPropertySizeError;
		SInt32 *dstMap = (SInt32 *)outPropertyData;
		if (inAudioConverter->channelMap != NULL) {
			memcpy(dstMap, inAudioConverter->channelMap, need);
		} else {
			for (UInt32 i = 0; i < inAudioConverter->dst.mChannelsPerFrame; i++) {
				dstMap[i] = (i < inAudioConverter->src.mChannelsPerFrame) ?
				    (SInt32)i : -1;
			}
		}
		*ioPropertyDataSize = need;
		return noErr;
	}
	default:
		return kAudioConverterErr_PropertyNotSupported;
	}
}

OSStatus
AudioConverterSetProperty(AudioConverterRef inAudioConverter,
    AudioConverterPropertyID inPropertyID,
    UInt32 inPropertyDataSize,
    const void *inPropertyData)
{
	if (inAudioConverter == NULL || inPropertyData == NULL)
		return -50;

	switch (inPropertyID) {
	case kAudioConverterChannelMap: {
		UInt32 need = inAudioConverter->dst.mChannelsPerFrame * (UInt32)sizeof(SInt32);
		if (inPropertyDataSize != need)
			return kAudioConverterErr_BadPropertySizeError;
		SInt32 *map = (SInt32 *)realloc(inAudioConverter->channelMap, need);
		if (map == NULL)
			return -108;
		memcpy(map, inPropertyData, need);
		inAudioConverter->channelMap = map;
		return noErr;
	}
	case kAudioConverterSampleRateConverterQuality:
		if (inPropertyDataSize < sizeof(UInt32))
			return kAudioConverterErr_BadPropertySizeError;
		inAudioConverter->srcQuality = *(const UInt32 *)inPropertyData;
		return noErr;
	case kAudioConverterSampleRateConverterComplexity:
		if (inPropertyDataSize < sizeof(UInt32))
			return kAudioConverterErr_BadPropertySizeError;
		inAudioConverter->srcComplexity = *(const UInt32 *)inPropertyData;
		return noErr;
	case kAudioConverterPrimeMethod:
		if (inPropertyDataSize < sizeof(UInt32))
			return kAudioConverterErr_BadPropertySizeError;
		inAudioConverter->primeMethod = *(const UInt32 *)inPropertyData;
		return noErr;
	case kAudioConverterPropertyPerformDownmix:
		if (inPropertyDataSize < sizeof(UInt32))
			return kAudioConverterErr_BadPropertySizeError;
		inAudioConverter->performDownmix = *(const UInt32 *)inPropertyData;
		return noErr;
	case kAudioConverterInputChannelLayout:
	case kAudioConverterOutputChannelLayout:
		return noErr;
	default:
		return kAudioConverterErr_PropertyNotSupported;
	}
}

static void
at_write_output_frame(const struct OpaqueAudioConverter *c, AudioBufferList *outOutputData,
    UInt32 frameIdx, const float *outSample)
{
	bool dstNonInt = (c->dst.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
	bool dstBE = (c->dst.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0;
	UInt32 dc = c->dst.mChannelsPerFrame;
	UInt32 bps = c->dstBytesPerSample;

	if (dstNonInt) {
		for (UInt32 ch = 0; ch < dc; ch++) {
			uint8_t *base = (uint8_t *)outOutputData->mBuffers[ch].mData;
			at_write_sample(base + (size_t)frameIdx * bps, c->dstKind, dstBE, outSample[ch]);
		}
	} else {
		uint8_t *base = (uint8_t *)outOutputData->mBuffers[0].mData;
		uint8_t *framePtr = base + (size_t)frameIdx * dc * bps;
		for (UInt32 ch = 0; ch < dc; ch++)
			at_write_sample(framePtr + (size_t)ch * bps, c->dstKind, dstBE, outSample[ch]);
	}
}

OSStatus
AudioConverterFillComplexBuffer(AudioConverterRef inAudioConverter,
    AudioConverterComplexInputDataProc inInputDataProc,
    void *inInputDataProcUserData,
    UInt32 *ioOutputDataPacketSize,
    AudioBufferList *outOutputData,
    AudioStreamPacketDescription *outPacketDescription)
{
	if (inAudioConverter == NULL || inInputDataProc == NULL ||
	    ioOutputDataPacketSize == NULL || outOutputData == NULL) {
		return -50;
	}

	struct OpaqueAudioConverter *c = inAudioConverter;
	bool dstNonInt = (c->dst.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
	UInt32 expectedOutBufs = dstNonInt ? c->dst.mChannelsPerFrame : 1;
	if (outOutputData->mNumberBuffers < expectedOutBufs)
		return kAudioConverterErr_InvalidOutputSize;

	UInt32 requestedFrames = *ioOutputDataPacketSize;
	UInt32 dstFrameStride = dstNonInt ? c->dstBytesPerSample :
	    (c->dst.mChannelsPerFrame * c->dstBytesPerSample);
	for (UInt32 b = 0; b < expectedOutBufs; b++) {
		if (outOutputData->mBuffers[b].mData == NULL)
			return -50;
		if (outOutputData->mBuffers[b].mDataByteSize > 0) {
			UInt32 capFrames = outOutputData->mBuffers[b].mDataByteSize / dstFrameStride;
			if (capFrames < requestedFrames)
				requestedFrames = capFrames;
		}
	}

	if (requestedFrames == 0) {
		*ioOutputDataPacketSize = 0;
		for (UInt32 b = 0; b < expectedOutBufs; b++)
			outOutputData->mBuffers[b].mDataByteSize = 0;
		return noErr;
	}

	bool srcNonInt = (c->src.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
	bool srcBE = (c->src.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0;
	UInt32 expectedInBufs = srcNonInt ? c->src.mChannelsPerFrame : 1;
	UInt32 srcFrameStride = srcNonInt ? c->srcBytesPerSample :
	    (c->src.mChannelsPerFrame * c->srcBytesPerSample);

	size_t inABLBytes = sizeof(AudioBufferList) +
	    (expectedInBufs > 1 ? (expectedInBufs - 1) * sizeof(AudioBuffer) : 0);
	AudioBufferList *inABL = (AudioBufferList *)alloca(inABLBytes);

	double rateRatio = c->src.mSampleRate / c->dst.mSampleRate;
	bool sameRate = (fabs(c->src.mSampleRate - c->dst.mSampleRate) < 1e-6);

	UInt32 outProduced = 0;
	OSStatus finalStatus = noErr;

	while (outProduced < requestedFrames) {
		UInt32 availIn = c->pendingCount - c->pendingOffset;
		UInt32 outRem = requestedFrames - outProduced;

		if (availIn == 0) {
			UInt32 askFrames;
			if (sameRate) {
				askFrames = outRem;
			} else {
				askFrames = (UInt32)ceil((double)outRem * rateRatio) + 2;
				if (askFrames < 1)
					askFrames = 1;
			}

			size_t scratchBytes = (size_t)askFrames * srcFrameStride;
			if (!at_ensure_scratch(c, expectedInBufs, scratchBytes)) {
				finalStatus = -108;
				break;
			}

			inABL->mNumberBuffers = expectedInBufs;
			for (UInt32 b = 0; b < expectedInBufs; b++) {
				inABL->mBuffers[b].mNumberChannels = srcNonInt ? 1 : c->src.mChannelsPerFrame;
				inABL->mBuffers[b].mDataByteSize = (UInt32)scratchBytes;
				inABL->mBuffers[b].mData = c->scratchPtrs[b];
			}

			UInt32 packets = askFrames;
			AudioStreamPacketDescription *pktDesc = NULL;
			OSStatus cbErr = inInputDataProc(c, &packets, inABL, &pktDesc,
			    inInputDataProcUserData);
			if (packets == 0 || cbErr != noErr) {
				finalStatus = cbErr;
				break;
			}

			if (!at_ensure_pending_capacity(c, packets)) {
				finalStatus = -108;
				break;
			}

			UInt32 sc = c->src.mChannelsPerFrame;
			float *dstPending = c->pendingFrames +
			    (size_t)c->pendingCount * sc;
			for (UInt32 f = 0; f < packets; f++) {
				if (srcNonInt) {
					for (UInt32 ch = 0; ch < sc; ch++) {
						const uint8_t *base = (const uint8_t *)inABL->mBuffers[ch].mData;
						dstPending[(size_t)f * sc + ch] =
						    at_read_sample(base + (size_t)f * c->srcBytesPerSample,
						        c->srcKind, srcBE);
					}
				} else {
					const uint8_t *base = (const uint8_t *)inABL->mBuffers[0].mData;
					const uint8_t *fp = base + (size_t)f * sc * c->srcBytesPerSample;
					for (UInt32 ch = 0; ch < sc; ch++) {
						dstPending[(size_t)f * sc + ch] =
						    at_read_sample(fp + (size_t)ch * c->srcBytesPerSample,
						        c->srcKind, srcBE);
					}
				}
			}
			c->pendingCount += packets;
			availIn = c->pendingCount - c->pendingOffset;
		}

		UInt32 sc = c->src.mChannelsPerFrame;
		float mapped[AT_MAX_CHANNELS];

		if (sameRate) {
			UInt32 toCopy = (availIn < outRem) ? availIn : outRem;
			for (UInt32 i = 0; i < toCopy; i++) {
				const float *inFrame = c->pendingFrames +
				    (size_t)(c->pendingOffset + i) * sc;
				at_map_channels(c, inFrame, mapped);
				at_write_output_frame(c, outOutputData, outProduced + i, mapped);
			}
			c->pendingOffset += toCopy;
			outProduced += toCopy;
		} else {
			while (outProduced < requestedFrames) {
				if (c->srcPhase < 0.0) {
					UInt32 idx = 0;
					if (idx >= availIn)
						break;
					const float *cur = c->pendingFrames +
					    (size_t)(c->pendingOffset + idx) * sc;
					double frac = 1.0 + c->srcPhase; /* in [0, 1) */
					float interp[AT_MAX_CHANNELS];
					for (UInt32 ch = 0; ch < sc; ch++) {
						float p = c->hasPrevFrame ? c->prevFrame[ch] : cur[ch];
						interp[ch] = p + (float)frac * (cur[ch] - p);
					}
					at_map_channels(c, interp, mapped);
					at_write_output_frame(c, outOutputData, outProduced, mapped);
					outProduced++;
					c->srcPhase += rateRatio;
				} else {
					UInt32 i0 = (UInt32)floor(c->srcPhase);
					if (i0 + 1 >= availIn) {
						/* Consume processed frames, keep last frame as prevFrame if needed */
						if (availIn > 0 && i0 >= availIn - 1) {
							UInt32 consume = availIn;
							const float *last = c->pendingFrames +
							    (size_t)(c->pendingOffset + availIn - 1) * sc;
							memcpy(c->prevFrame, last, sc * sizeof(float));
							c->hasPrevFrame = true;
							c->pendingOffset += consume;
							c->srcPhase -= (double)consume;
						}
						break;
					}
					const float *f0 = c->pendingFrames +
					    (size_t)(c->pendingOffset + i0) * sc;
					const float *f1 = f0 + sc;
					double frac = c->srcPhase - (double)i0;
					float interp[AT_MAX_CHANNELS];
					for (UInt32 ch = 0; ch < sc; ch++)
						interp[ch] = f0[ch] + (float)frac * (f1[ch] - f0[ch]);
					at_map_channels(c, interp, mapped);
					at_write_output_frame(c, outOutputData, outProduced, mapped);
					outProduced++;
					c->srcPhase += rateRatio;
				}

				if (c->srcPhase >= 1.0 && c->pendingOffset < c->pendingCount) {
					UInt32 adv = (UInt32)floor(c->srcPhase);
					if (adv > availIn)
						adv = availIn;
					if (adv > 0) {
						const float *last = c->pendingFrames +
						    (size_t)(c->pendingOffset + adv - 1) * sc;
						memcpy(c->prevFrame, last, sc * sizeof(float));
						c->hasPrevFrame = true;
						c->pendingOffset += adv;
						c->srcPhase -= (double)adv;
						availIn = c->pendingCount - c->pendingOffset;
					}
				}
			}
		}
	}

	*ioOutputDataPacketSize = outProduced;
	for (UInt32 b = 0; b < expectedOutBufs; b++)
		outOutputData->mBuffers[b].mDataByteSize = outProduced * dstFrameStride;

	if (outPacketDescription != NULL) {
		for (UInt32 i = 0; i < outProduced; i++) {
			outPacketDescription[i].mStartOffset = (SInt64)i * c->dst.mBytesPerPacket;
			outPacketDescription[i].mVariableFramesInPacket = 0;
			outPacketDescription[i].mDataByteSize = c->dst.mBytesPerPacket;
		}
	}

	return finalStatus;
}

/* ------------------------------------------------------------------ */
/* AudioFormat                                                         */
/* ------------------------------------------------------------------ */

OSStatus
AudioFormatGetPropertyInfo(AudioFormatPropertyID inPropertyID,
    UInt32 inSpecifierSize,
    const void *inSpecifier,
    UInt32 *outPropertyDataSize)
{
	if (outPropertyDataSize == NULL)
		return -50;

	switch (inPropertyID) {
	case kAudioFormatProperty_FormatInfo:
		if (inSpecifier == NULL || inSpecifierSize < sizeof(AudioStreamBasicDescription))
			return kAudioFormatBadSpecifierSizeError;
		*outPropertyDataSize = (UInt32)sizeof(AudioStreamBasicDescription);
		return noErr;
	case kAudioFormatProperty_FormatName:
	case kAudioFormatProperty_ChannelLayoutName:
	case kAudioFormatProperty_ChannelLayoutSimpleName:
		*outPropertyDataSize = (UInt32)sizeof(CFStringRef);
		return noErr;
	case kAudioFormatProperty_FormatIsVBR:
	case kAudioFormatProperty_FormatIsExternallyFramed:
	case kAudioFormatProperty_FormatIsEncrypted:
	case kAudioFormatProperty_NumberOfChannelsForLayout:
	case kAudioFormatProperty_EncodeFormatIDs:
	case kAudioFormatProperty_DecodeFormatIDs:
		*outPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	case kAudioFormatProperty_FormatList:
	case kAudioFormatProperty_OutputFormatList:
		if (inSpecifier == NULL || inSpecifierSize < sizeof(AudioStreamBasicDescription))
			return kAudioFormatBadSpecifierSizeError;
		*outPropertyDataSize = (UInt32)sizeof(AudioFormatListItem);
		return noErr;
	default:
		return kAudioFormatUnsupportedPropertyError;
	}
}

OSStatus
AudioFormatGetProperty(AudioFormatPropertyID inPropertyID,
    UInt32 inSpecifierSize,
    const void *inSpecifier,
    UInt32 *ioPropertyDataSize,
    void *outPropertyData)
{
	if (ioPropertyDataSize == NULL)
		return -50;

	UInt32 needed = 0;
	OSStatus infoErr = AudioFormatGetPropertyInfo(inPropertyID, inSpecifierSize,
	    inSpecifier, &needed);
	if (infoErr != noErr)
		return infoErr;

	if (outPropertyData == NULL) {
		*ioPropertyDataSize = needed;
		return noErr;
	}
	if (*ioPropertyDataSize < needed)
		return kAudioFormatBadPropertySizeError;

	switch (inPropertyID) {
	case kAudioFormatProperty_FormatInfo: {
		AudioStreamBasicDescription asbd =
		    *(const AudioStreamBasicDescription *)inSpecifier;
		if (asbd.mFormatID == kAudioFormatLinearPCM) {
			UInt32 bps = (asbd.mBitsPerChannel > 0) ? ((asbd.mBitsPerChannel + 7) / 8) : 4;
			if (asbd.mChannelsPerFrame == 0)
				asbd.mChannelsPerFrame = 2;
			if (asbd.mSampleRate <= 0.0)
				asbd.mSampleRate = 48000.0;
			if (asbd.mFormatFlags == 0) {
				asbd.mFormatFlags = (bps == 4 ? kAudioFormatFlagIsFloat :
				    kAudioFormatFlagIsSignedInteger) | kAudioFormatFlagIsPacked;
			}
			asbd = at_normalize_asbd(&asbd, bps);
		}
		*(AudioStreamBasicDescription *)outPropertyData = asbd;
		*ioPropertyDataSize = (UInt32)sizeof(AudioStreamBasicDescription);
		return noErr;
	}
	case kAudioFormatProperty_FormatName: {
		const AudioStreamBasicDescription *asbd =
		    (const AudioStreamBasicDescription *)inSpecifier;
		const char *name = (asbd != NULL && asbd->mFormatID == kAudioFormatLinearPCM) ?
		    "Linear PCM" : "Audio Format";
		*(CFStringRef *)outPropertyData = CFStringCreateWithCString(
		    kCFAllocatorDefault, name, kCFStringEncodingUTF8);
		*ioPropertyDataSize = (UInt32)sizeof(CFStringRef);
		return noErr;
	}
	case kAudioFormatProperty_ChannelLayoutName:
	case kAudioFormatProperty_ChannelLayoutSimpleName: {
		const AudioChannelLayout *layout = (const AudioChannelLayout *)inSpecifier;
		const char *name = "Stereo";
		if (layout != NULL && inSpecifierSize >= sizeof(AudioChannelLayout) - sizeof(AudioChannelDescription)) {
			UInt32 ch = layout->mChannelLayoutTag & 0xFFFFu;
			if (ch == 0)
				ch = layout->mNumberChannelDescriptions;
			if (ch == 1)
				name = "Mono";
			else if (ch > 2)
				name = "Multichannel";
		}
		*(CFStringRef *)outPropertyData = CFStringCreateWithCString(
		    kCFAllocatorDefault, name, kCFStringEncodingUTF8);
		*ioPropertyDataSize = (UInt32)sizeof(CFStringRef);
		return noErr;
	}
	case kAudioFormatProperty_FormatIsVBR: {
		const AudioStreamBasicDescription *asbd =
		    (const AudioStreamBasicDescription *)inSpecifier;
		UInt32 vbr = (asbd != NULL && asbd->mFormatID != kAudioFormatLinearPCM &&
		    asbd->mBytesPerPacket == 0) ? 1 : 0;
		*(UInt32 *)outPropertyData = vbr;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	}
	case kAudioFormatProperty_FormatIsExternallyFramed:
	case kAudioFormatProperty_FormatIsEncrypted:
		*(UInt32 *)outPropertyData = 0;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	case kAudioFormatProperty_EncodeFormatIDs:
	case kAudioFormatProperty_DecodeFormatIDs:
		*(UInt32 *)outPropertyData = kAudioFormatLinearPCM;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	case kAudioFormatProperty_NumberOfChannelsForLayout: {
		if (inSpecifier == NULL ||
		    inSpecifierSize < sizeof(AudioChannelLayout) - sizeof(AudioChannelDescription)) {
			return kAudioFormatBadSpecifierSizeError;
		}
		const AudioChannelLayout *layout = (const AudioChannelLayout *)inSpecifier;
		UInt32 ch = layout->mChannelLayoutTag & 0xFFFFu;
		if (ch == 0)
			ch = layout->mNumberChannelDescriptions;
		*(UInt32 *)outPropertyData = ch;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	}
	case kAudioFormatProperty_FormatList:
	case kAudioFormatProperty_OutputFormatList: {
		AudioFormatListItem item;
		memset(&item, 0, sizeof(item));
		item.mASBD = *(const AudioStreamBasicDescription *)inSpecifier;
		item.mChannelLayoutTag = (item.mASBD.mChannelsPerFrame == 1) ?
		    ((100u << 16) | 1u) : ((101u << 16) | 2u);
		*(AudioFormatListItem *)outPropertyData = item;
		*ioPropertyDataSize = (UInt32)sizeof(AudioFormatListItem);
		return noErr;
	}
	default:
		return kAudioFormatUnsupportedPropertyError;
	}
}

/* ------------------------------------------------------------------ */
/* AudioFileStream                                                     */
/* ------------------------------------------------------------------ */

struct OpaqueAudioFileStreamID {
	void *clientData;
	AudioFileStream_PropertyListenerProc propertyListener;
	AudioFileStream_PacketsProc packetsProc;
	AudioFileTypeID fileTypeHint;
	UInt32 readyToProducePackets;
};

OSStatus
AudioFileStreamOpen(void *inClientData,
    AudioFileStream_PropertyListenerProc inPropertyListenerProc,
    AudioFileStream_PacketsProc inPacketsProc,
    AudioFileTypeID inFileTypeHint,
    AudioFileStreamID *outAudioFileStream)
{
	if (outAudioFileStream == NULL)
		return -50;
	struct OpaqueAudioFileStreamID *afs = (struct OpaqueAudioFileStreamID *)calloc(1,
	    sizeof(struct OpaqueAudioFileStreamID));
	if (afs == NULL)
		return -108;
	afs->clientData = inClientData;
	afs->propertyListener = inPropertyListenerProc;
	afs->packetsProc = inPacketsProc;
	afs->fileTypeHint = inFileTypeHint;
	*outAudioFileStream = afs;
	return noErr;
}

OSStatus
AudioFileStreamParseBytes(AudioFileStreamID inAudioFileStream,
    UInt32 inDataByteSize,
    const void *inData,
    AudioFileStreamParseFlags inFlags)
{
	(void)inFlags;
	if (inAudioFileStream == NULL)
		return -50;
	if (inData == NULL && inDataByteSize == 0)
		return noErr;
	return kAudioFileStreamError_UnsupportedFileType;
}

OSStatus
AudioFileStreamGetPropertyInfo(AudioFileStreamID inAudioFileStream,
    AudioFileStreamPropertyID inPropertyID,
    UInt32 *outPropertyDataSize,
    Boolean *outWritable)
{
	if (inAudioFileStream == NULL)
		return -50;
	if (outWritable != NULL)
		*outWritable = false;

	switch (inPropertyID) {
	case kAudioFileStreamProperty_ReadyToProducePackets:
		if (outPropertyDataSize != NULL)
			*outPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	case kAudioFileStreamProperty_FileFormat:
		if (outPropertyDataSize != NULL)
			*outPropertyDataSize = (UInt32)sizeof(AudioFileTypeID);
		return noErr;
	case kAudioFileStreamProperty_DataFormat:
		return kAudioFileStreamError_ValueUnknown;
	default:
		return kAudioFileStreamError_UnsupportedProperty;
	}
}

OSStatus
AudioFileStreamGetProperty(AudioFileStreamID inAudioFileStream,
    AudioFileStreamPropertyID inPropertyID,
    UInt32 *ioPropertyDataSize,
    void *outPropertyData)
{
	if (inAudioFileStream == NULL || ioPropertyDataSize == NULL || outPropertyData == NULL)
		return -50;

	switch (inPropertyID) {
	case kAudioFileStreamProperty_ReadyToProducePackets:
		if (*ioPropertyDataSize < sizeof(UInt32))
			return kAudioFileStreamError_BadPropertySize;
		*(UInt32 *)outPropertyData = inAudioFileStream->readyToProducePackets;
		*ioPropertyDataSize = (UInt32)sizeof(UInt32);
		return noErr;
	case kAudioFileStreamProperty_FileFormat:
		if (inAudioFileStream->fileTypeHint == 0)
			return kAudioFileStreamError_ValueUnknown;
		if (*ioPropertyDataSize < sizeof(AudioFileTypeID))
			return kAudioFileStreamError_BadPropertySize;
		*(AudioFileTypeID *)outPropertyData = inAudioFileStream->fileTypeHint;
		*ioPropertyDataSize = (UInt32)sizeof(AudioFileTypeID);
		return noErr;
	case kAudioFileStreamProperty_DataFormat:
		return kAudioFileStreamError_ValueUnknown;
	default:
		return kAudioFileStreamError_UnsupportedProperty;
	}
}

OSStatus
AudioFileStreamClose(AudioFileStreamID inAudioFileStream)
{
	if (inAudioFileStream == NULL)
		return -50;
	free(inAudioFileStream);
	return noErr;
}
