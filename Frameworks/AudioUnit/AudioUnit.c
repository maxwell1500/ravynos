/*
 * AudioUnit -- AudioComponent and AUHAL output unit runtime for ravynOS.
 */

#include <errno.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <math.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define AU_FOURCC(a, b, c, d) \
	(((UInt32)(uint8_t)(a) << 24) | ((UInt32)(uint8_t)(b) << 16) | \
	 ((UInt32)(uint8_t)(c) << 8) | (UInt32)(uint8_t)(d))

/* ------------------------------------------------------------------ */
/* AudioUnit / CoreAudio ABI Types & Constants                         */
/* ------------------------------------------------------------------ */

typedef int32_t OSStatus;
typedef uint8_t Boolean;
typedef uint32_t UInt32;
typedef int32_t SInt32;
typedef int16_t SInt16;
typedef uint64_t UInt64;
typedef float Float32;
typedef double Float64;
typedef UInt32 OSType;
typedef UInt32 AudioFormatID;
typedef UInt32 AudioFormatFlags;
typedef UInt32 AudioObjectID;
typedef UInt32 AudioDeviceID;
typedef UInt32 AudioUnitPropertyID;
typedef UInt32 AudioUnitScope;
typedef UInt32 AudioUnitElement;
typedef UInt32 AudioUnitParameterID;
typedef Float32 AudioUnitParameterValue;
typedef UInt32 AudioUnitRenderActionFlags;

enum {
	noErr = 0,
	paramErr = -50,
	memFullErr = -108
};

#pragma pack(push, 4)
typedef struct AudioComponentDescription {
	OSType componentType;
	OSType componentSubType;
	OSType componentManufacturer;
	UInt32 componentFlags;
	UInt32 componentFlagsMask;
} AudioComponentDescription;
#pragma pack(pop)

typedef struct OpaqueAudioComponent *AudioComponent;
typedef struct OpaqueAudioComponentInstance *AudioComponentInstance;
typedef AudioComponentInstance AudioUnit;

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

typedef struct SMPTETime {
	SInt16 mSubframes;
	SInt16 mSubframeDivisor;
	UInt32 mCounter;
	UInt32 mType;
	UInt32 mFlags;
	SInt16 mHours;
	SInt16 mMinutes;
	SInt16 mSeconds;
	SInt16 mFrames;
} SMPTETime;

typedef struct AudioTimeStamp {
	Float64 mSampleTime;
	UInt64 mHostTime;
	Float64 mRateScalar;
	UInt64 mWordClockTime;
	SMPTETime mSMPTETime;
	UInt32 mFlags;
	UInt32 mReserved;
} AudioTimeStamp;

typedef struct AUChannelInfo {
	SInt16 inChannels;
	SInt16 outChannels;
} AUChannelInfo;

typedef OSStatus (*AURenderCallback)(
	void *inRefCon,
	AudioUnitRenderActionFlags *ioActionFlags,
	const AudioTimeStamp *inTimeStamp,
	UInt32 inBusNumber,
	UInt32 inNumberFrames,
	AudioBufferList *ioData);

typedef struct AURenderCallbackStruct {
	AURenderCallback inputProc;
	void *inputProcRefCon;
} AURenderCallbackStruct;

typedef void (*AudioUnitPropertyListenerProc)(
	void *inRefCon,
	AudioUnit inUnit,
	AudioUnitPropertyID inID,
	AudioUnitScope inScope,
	AudioUnitElement inElement);

enum {
	kAudioUnitType_Output = AU_FOURCC('a', 'u', 'o', 'u'),
	kAudioUnitSubType_HALOutput = AU_FOURCC('a', 'h', 'a', 'l'),
	kAudioUnitSubType_DefaultOutput = AU_FOURCC('d', 'e', 'f', ' '),
	kAudioUnitSubType_SystemOutput = AU_FOURCC('s', 'y', 's', ' '),
	kAudioUnitManufacturer_Apple = AU_FOURCC('a', 'p', 'p', 'l'),

	kAudioFormatLinearPCM = AU_FOURCC('l', 'p', 'c', 'm'),
	kAudioFormatFlagIsFloat = (1u << 0),
	kAudioFormatFlagIsBigEndian = (1u << 1),
	kAudioFormatFlagIsSignedInteger = (1u << 2),
	kAudioFormatFlagIsPacked = (1u << 3),
	kAudioFormatFlagIsNonInterleaved = (1u << 5),

	kAudioTimeStampSampleTimeValid = (1u << 0),
	kAudioTimeStampHostTimeValid = (1u << 1),
	kAudioTimeStampRateScalarValid = (1u << 2)
};

enum {
	kAudioUnitScope_Global = 0,
	kAudioUnitScope_Input = 1,
	kAudioUnitScope_Output = 2
};

enum {
	kAudioUnitProperty_SampleRate = 2,
	kAudioUnitProperty_StreamFormat = 8,
	kAudioUnitProperty_ElementCount = 11,
	kAudioUnitProperty_Latency = 12,
	kAudioUnitProperty_SupportedNumChannels = 13,
	kAudioUnitProperty_MaximumFramesPerSlice = 14,
	kAudioUnitProperty_SetRenderCallback = 23,
	kAudioUnitProperty_ShouldAllocateBuffer = 51,
	kAudioOutputUnitProperty_CurrentDevice = 2000,
	kAudioOutputUnitProperty_IsRunning = 2001,
	kAudioOutputUnitProperty_EnableIO = 2003,
	kAudioOutputUnitProperty_StartTime = 2004,
	kAudioOutputUnitProperty_SetInputCallback = 2005,
	kAudioOutputUnitProperty_HasIO = 2006,
	kAudioOutputUnitProperty_StartTimestampsAtZero = 2007,
	kAudioDevicePropertyBufferFrameSize = AU_FOURCC('f', 's', 'i', 'z')
};

enum {
	kHALOutputParam_Volume = 14
};

enum {
	kAudioUnitErr_InvalidProperty = -10879,
	kAudioUnitErr_InvalidParameter = -10878,
	kAudioUnitErr_InvalidElement = -10877,
	kAudioUnitErr_FailedInitialization = -10875,
	kAudioUnitErr_TooManyFramesToProcess = -10874,
	kAudioUnitErr_FormatNotSupported = -10868,
	kAudioUnitErr_Uninitialized = -10867,
	kAudioUnitErr_InvalidScope = -10866,
	kAudioUnitErr_PropertyNotWritable = -10865,
	kAudioUnitErr_InvalidPropertyValue = -10851,
	kAudioUnitErr_Initialized = -10849
};

/* Standard OSS ioctl requests for optional /dev/dsp output */
#define OSS_SNDCTL_DSP_SPEED    0xC0045002u
#define OSS_SNDCTL_DSP_SETFMT   0xC0045005u
#define OSS_SNDCTL_DSP_CHANNELS 0xC0045006u
#define OSS_AFMT_S16_LE         0x00000010

#define AU_MAX_CHANNELS 16
#define AU_MAX_PARAMS 16

/* ------------------------------------------------------------------ */
/* Component Registry                                                  */
/* ------------------------------------------------------------------ */

struct OpaqueAudioComponent {
	AudioComponentDescription desc;
};

static struct OpaqueAudioComponent g_builtin_components[] = {
	{ { kAudioUnitType_Output, kAudioUnitSubType_DefaultOutput, kAudioUnitManufacturer_Apple, 0, 0 } },
	{ { kAudioUnitType_Output, kAudioUnitSubType_HALOutput, kAudioUnitManufacturer_Apple, 0, 0 } },
	{ { kAudioUnitType_Output, kAudioUnitSubType_SystemOutput, kAudioUnitManufacturer_Apple, 0, 0 } }
};

static bool
au_component_matches(const AudioComponentDescription *cand,
    const AudioComponentDescription *query)
{
	if (query == NULL)
		return true;
	if (query->componentType != 0 && query->componentType != cand->componentType)
		return false;
	if (query->componentSubType != 0 && query->componentSubType != cand->componentSubType)
		return false;
	if (query->componentManufacturer != 0 &&
	    query->componentManufacturer != cand->componentManufacturer)
		return false;
	return true;
}

AudioComponent
AudioComponentFindNext(AudioComponent inComponent,
    const AudioComponentDescription *inDesc)
{
	size_t count = sizeof(g_builtin_components) / sizeof(g_builtin_components[0]);
	size_t start = 0;

	if (inComponent != NULL) {
		bool found = false;
		for (size_t i = 0; i < count; i++) {
			if (inComponent == &g_builtin_components[i]) {
				start = i + 1;
				found = true;
				break;
			}
		}
		if (!found)
			return NULL;
	}

	for (size_t i = start; i < count; i++) {
		if (au_component_matches(&g_builtin_components[i].desc, inDesc))
			return &g_builtin_components[i];
	}
	return NULL;
}

/* ------------------------------------------------------------------ */
/* Timebase Helpers                                                    */
/* ------------------------------------------------------------------ */

static mach_timebase_info_data_t g_au_timebase = { 0, 0 };
static pthread_once_t g_au_timebase_once = PTHREAD_ONCE_INIT;

static void
au_init_timebase(void)
{
	if (mach_timebase_info(&g_au_timebase) != KERN_SUCCESS ||
	    g_au_timebase.numer == 0 || g_au_timebase.denom == 0) {
		g_au_timebase.numer = 1;
		g_au_timebase.denom = 1;
	}
}

static uint64_t
au_host_to_nanos(uint64_t host)
{
	pthread_once(&g_au_timebase_once, au_init_timebase);
	return (uint64_t)(((__uint128_t)host * g_au_timebase.numer) /
	    g_au_timebase.denom);
}

static uint64_t
au_nanos_to_host(uint64_t nanos)
{
	pthread_once(&g_au_timebase_once, au_init_timebase);
	return (uint64_t)(((__uint128_t)nanos * g_au_timebase.denom) /
	    g_au_timebase.numer);
}

/* ------------------------------------------------------------------ */
/* AudioUnit Instance State                                            */
/* ------------------------------------------------------------------ */

typedef struct AUPropertyListenerEntry {
	AudioUnitPropertyID id;
	AudioUnitPropertyListenerProc proc;
	void *userData;
} AUPropertyListenerEntry;

typedef struct AUParamEntry {
	AudioUnitParameterID id;
	AudioUnitScope scope;
	AudioUnitElement element;
	AudioUnitParameterValue value;
	bool used;
} AUParamEntry;

struct OpaqueAudioComponentInstance {
	AudioComponent component;
	pthread_mutex_t lock;
	pthread_cond_t stopCond;
	pthread_t renderThread;
	bool threadActive;
	bool initialized;
	bool running;
	bool stopRequested;

	AudioDeviceID currentDevice;
	UInt32 enableOutput;
	UInt32 enableInput;
	UInt32 maxFramesPerSlice;
	UInt32 bufferFrameSize;
	UInt32 shouldAllocateBuffer;
	UInt32 startTimestampsAtZero;
	Float32 volume;

	AudioStreamBasicDescription clientOutputFormat;
	AudioStreamBasicDescription deviceOutputFormat;
	AudioStreamBasicDescription clientInputFormat;
	AudioStreamBasicDescription deviceInputFormat;

	AURenderCallbackStruct renderCallback;
	AURenderCallbackStruct inputCallback;

	AUPropertyListenerEntry *listeners;
	size_t listenerCount;
	size_t listenerCap;

	AUParamEntry params[AU_MAX_PARAMS];

	/* Render buffers allocated on AudioUnitInitialize */
	AudioBufferList *renderABL;
	void *channelBuffers[AU_MAX_CHANNELS];
	size_t channelBufferBytes;
	int16_t *dspScratch;
	size_t dspScratchSamples;
	int dspFd;

	Float64 sampleTime;
};

static AudioStreamBasicDescription
au_default_asbd(bool nonInterleaved)
{
	AudioStreamBasicDescription asbd;
	memset(&asbd, 0, sizeof(asbd));
	asbd.mSampleRate = 48000.0;
	asbd.mFormatID = kAudioFormatLinearPCM;
	asbd.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked |
	    (nonInterleaved ? kAudioFormatFlagIsNonInterleaved : 0u);
	asbd.mChannelsPerFrame = 2;
	asbd.mBitsPerChannel = 32;
	asbd.mFramesPerPacket = 1;
	asbd.mBytesPerFrame = nonInterleaved ? 4u : 8u;
	asbd.mBytesPerPacket = asbd.mBytesPerFrame;
	return asbd;
}

static void
au_notify_property(AudioUnit au, AudioUnitPropertyID propID,
    AudioUnitScope scope, AudioUnitElement element)
{
	AUPropertyListenerEntry *snapshot = NULL;
	size_t n = 0;

	pthread_mutex_lock(&au->lock);
	if (au->listenerCount > 0) {
		snapshot = (AUPropertyListenerEntry *)malloc(
		    au->listenerCount * sizeof(AUPropertyListenerEntry));
		if (snapshot != NULL) {
			for (size_t i = 0; i < au->listenerCount; i++) {
				if (au->listeners[i].id == propID)
					snapshot[n++] = au->listeners[i];
			}
		}
	}
	pthread_mutex_unlock(&au->lock);

	for (size_t i = 0; i < n; i++) {
		if (snapshot[i].proc != NULL)
			snapshot[i].proc(snapshot[i].userData, au, propID, scope, element);
	}
	free(snapshot);
}

static void
au_free_render_buffers(struct OpaqueAudioComponentInstance *au)
{
	for (UInt32 i = 0; i < AU_MAX_CHANNELS; i++) {
		free(au->channelBuffers[i]);
		au->channelBuffers[i] = NULL;
	}
	au->channelBufferBytes = 0;
	free(au->renderABL);
	au->renderABL = NULL;
	free(au->dspScratch);
	au->dspScratch = NULL;
	au->dspScratchSamples = 0;
}

static OSStatus
au_alloc_render_buffers(struct OpaqueAudioComponentInstance *au)
{
	au_free_render_buffers(au);

	UInt32 ch = au->clientOutputFormat.mChannelsPerFrame;
	if (ch == 0 || ch > AU_MAX_CHANNELS)
		ch = 2;
	bool nonInt = (au->clientOutputFormat.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
	UInt32 bps = (au->clientOutputFormat.mBitsPerChannel > 0) ?
	    ((au->clientOutputFormat.mBitsPerChannel + 7) / 8) : 4;
	UInt32 numBufs = nonInt ? ch : 1;
	UInt32 frames = au->maxFramesPerSlice > 0 ? au->maxFramesPerSlice : 4096;
	size_t bytesPerBuf = (size_t)frames * (nonInt ? 1u : ch) * bps;

	size_t ablSize = sizeof(AudioBufferList) +
	    (numBufs > 1 ? (numBufs - 1) * sizeof(AudioBuffer) : 0);
	au->renderABL = (AudioBufferList *)calloc(1, ablSize);
	if (au->renderABL == NULL)
		return memFullErr;

	au->renderABL->mNumberBuffers = numBufs;
	for (UInt32 i = 0; i < numBufs; i++) {
		au->channelBuffers[i] = calloc(1, bytesPerBuf);
		if (au->channelBuffers[i] == NULL) {
			au_free_render_buffers(au);
			return memFullErr;
		}
		au->renderABL->mBuffers[i].mNumberChannels = nonInt ? 1 : ch;
		au->renderABL->mBuffers[i].mDataByteSize = (UInt32)bytesPerBuf;
		au->renderABL->mBuffers[i].mData = au->channelBuffers[i];
	}
	au->channelBufferBytes = bytesPerBuf;

	au->dspScratchSamples = (size_t)frames * ch;
	au->dspScratch = (int16_t *)calloc(au->dspScratchSamples, sizeof(int16_t));
	if (au->dspScratch == NULL) {
		au_free_render_buffers(au);
		return memFullErr;
	}
	return noErr;
}

static void
au_write_to_dsp(int fd, const AudioStreamBasicDescription *fmt,
    const AudioBufferList *abl, UInt32 frames, Float32 volume, int16_t *scratch)
{
	if (fd < 0 || abl == NULL || scratch == NULL || frames == 0)
		return;

	UInt32 ch = fmt->mChannelsPerFrame;
	if (ch == 0 || ch > AU_MAX_CHANNELS)
		return;

	bool nonInt = (fmt->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
	bool isFloat = (fmt->mFormatFlags & kAudioFormatFlagIsFloat) != 0;
	UInt32 bits = fmt->mBitsPerChannel;

	for (UInt32 f = 0; f < frames; f++) {
		for (UInt32 c = 0; c < ch; c++) {
			float sample = 0.0f;
			const uint8_t *buf = nonInt ?
			    (const uint8_t *)abl->mBuffers[c].mData :
			    (const uint8_t *)abl->mBuffers[0].mData;
			if (buf != NULL) {
				size_t idx = nonInt ? f : ((size_t)f * ch + c);
				if (isFloat && bits == 32) {
					memcpy(&sample, buf + idx * 4, 4);
				} else if (!isFloat && bits == 16) {
					int16_t s16;
					memcpy(&s16, buf + idx * 2, 2);
					sample = (float)s16 / 32768.0f;
				} else if (!isFloat && bits == 32) {
					int32_t s32;
					memcpy(&s32, buf + idx * 4, 4);
					sample = (float)((double)s32 / 2147483648.0);
				}
			}
			sample *= volume;
			if (sample > 1.0f)
				sample = 1.0f;
			else if (sample < -1.0f)
				sample = -1.0f;
			scratch[(size_t)f * ch + c] = (int16_t)lrint((double)sample * 32767.0);
		}
	}

	size_t totalBytes = (size_t)frames * ch * sizeof(int16_t);
	const uint8_t *p = (const uint8_t *)scratch;
	while (totalBytes > 0) {
		ssize_t w = write(fd, p, totalBytes);
		if (w <= 0)
			break;
		p += w;
		totalBytes -= (size_t)w;
	}
}

static void *
au_render_thread_main(void *arg)
{
	struct OpaqueAudioComponentInstance *au = (struct OpaqueAudioComponentInstance *)arg;
	uint64_t nextDeadlineHost = mach_absolute_time();

	pthread_mutex_lock(&au->lock);
	while (!au->stopRequested) {
		AURenderCallbackStruct cb = au->renderCallback;
		AudioStreamBasicDescription fmt = au->clientOutputFormat;
		UInt32 frames = au->bufferFrameSize;
		if (frames < 64)
			frames = 64;
		if (frames > au->maxFramesPerSlice)
			frames = au->maxFramesPerSlice;
		Float64 rate = (fmt.mSampleRate > 0.0) ? fmt.mSampleRate : 48000.0;
		Float32 volume = au->volume;
		AudioBufferList *abl = au->renderABL;
		int dspFd = au->dspFd;
		int16_t *dspScratch = au->dspScratch;
		Float64 curSampleTime = au->sampleTime;
		au->sampleTime += (Float64)frames;
		pthread_mutex_unlock(&au->lock);

		uint64_t nowHost = mach_absolute_time();

		if (abl != NULL && cb.inputProc != NULL) {
			bool nonInt = (fmt.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
			UInt32 ch = fmt.mChannelsPerFrame > 0 ? fmt.mChannelsPerFrame : 2;
			UInt32 bps = fmt.mBitsPerChannel > 0 ? ((fmt.mBitsPerChannel + 7) / 8) : 4;
			UInt32 numBufs = nonInt ? ch : 1;
			UInt32 byteSize = frames * (nonInt ? 1u : ch) * bps;
			if (numBufs <= abl->mNumberBuffers) {
				for (UInt32 b = 0; b < numBufs; b++) {
					if (abl->mBuffers[b].mData != NULL &&
					    byteSize <= au->channelBufferBytes) {
						memset(abl->mBuffers[b].mData, 0, byteSize);
						abl->mBuffers[b].mDataByteSize = byteSize;
						abl->mBuffers[b].mNumberChannels = nonInt ? 1 : ch;
					}
				}
			}

			AudioTimeStamp ts;
			memset(&ts, 0, sizeof(ts));
			ts.mSampleTime = curSampleTime;
			ts.mHostTime = nowHost;
			ts.mRateScalar = 1.0;
			ts.mFlags = kAudioTimeStampSampleTimeValid |
			    kAudioTimeStampHostTimeValid |
			    kAudioTimeStampRateScalarValid;

			AudioUnitRenderActionFlags actionFlags = 0;
			OSStatus err = cb.inputProc(cb.inputProcRefCon, &actionFlags, &ts,
			    0, frames, abl);
			if (err == noErr && dspFd >= 0) {
				au_write_to_dsp(dspFd, &fmt, abl, frames, volume, dspScratch);
			}
		}

		uint64_t periodNanos = (uint64_t)(((double)frames * 1000000000.0) / rate);
		if (periodNanos < 1000000ULL)
			periodNanos = 1000000ULL;
		uint64_t periodHost = au_nanos_to_host(periodNanos);

		nextDeadlineHost += periodHost;
		uint64_t afterHost = mach_absolute_time();
		if (afterHost > nextDeadlineHost + periodHost * 4)
			nextDeadlineHost = afterHost + periodHost;

		pthread_mutex_lock(&au->lock);
		if (!au->stopRequested && nextDeadlineHost > afterHost) {
			uint64_t waitNanos = au_host_to_nanos(nextDeadlineHost - afterHost);
			struct timespec rel;
			rel.tv_sec = (time_t)(waitNanos / 1000000000ULL);
			rel.tv_nsec = (long)(waitNanos % 1000000000ULL);
			pthread_cond_timedwait_relative_np(&au->stopCond, &au->lock, &rel);
		}
	}
	au->running = false;
	pthread_mutex_unlock(&au->lock);
	return NULL;
}

OSStatus AudioUnitUninitialize(AudioUnit inUnit);
OSStatus AudioOutputUnitStop(AudioUnit ci);

/* ------------------------------------------------------------------ */
/* Public AudioComponent & AudioUnit API                               */
/* ------------------------------------------------------------------ */

OSStatus
AudioComponentInstanceNew(AudioComponent inComponent,
    AudioComponentInstance *outInstance)
{
	if (inComponent == NULL || outInstance == NULL)
		return paramErr;
	*outInstance = NULL;

	struct OpaqueAudioComponentInstance *au =
	    (struct OpaqueAudioComponentInstance *)calloc(1,
	        sizeof(struct OpaqueAudioComponentInstance));
	if (au == NULL)
		return memFullErr;

	pthread_mutex_init(&au->lock, NULL);
	pthread_cond_init(&au->stopCond, NULL);
	au->component = inComponent;
	au->currentDevice = 2; /* kRavynDefaultOutputDeviceID */
	au->enableOutput = 1;
	au->enableInput = 0;
	au->maxFramesPerSlice = 4096;
	au->bufferFrameSize = 512;
	au->shouldAllocateBuffer = 1;
	au->volume = 1.0f;
	au->dspFd = -1;
	au->clientOutputFormat = au_default_asbd(true);
	au->deviceOutputFormat = au_default_asbd(false);
	au->clientInputFormat = au_default_asbd(true);
	au->deviceInputFormat = au_default_asbd(false);

	*outInstance = au;
	return noErr;
}

OSStatus
AudioComponentInstanceDispose(AudioComponentInstance inInstance)
{
	if (inInstance == NULL)
		return paramErr;

	AudioOutputUnitStop(inInstance);
	AudioUnitUninitialize(inInstance);

	pthread_mutex_destroy(&inInstance->lock);
	pthread_cond_destroy(&inInstance->stopCond);
	free(inInstance->listeners);
	free(inInstance);
	return noErr;
}

OSStatus
AudioUnitInitialize(AudioUnit inUnit)
{
	if (inUnit == NULL)
		return paramErr;

	pthread_mutex_lock(&inUnit->lock);
	if (inUnit->initialized) {
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	}
	OSStatus err = au_alloc_render_buffers(inUnit);
	if (err == noErr)
		inUnit->initialized = true;
	pthread_mutex_unlock(&inUnit->lock);
	return err;
}

OSStatus
AudioUnitUninitialize(AudioUnit inUnit)
{
	if (inUnit == NULL)
		return paramErr;

	AudioOutputUnitStop(inUnit);

	pthread_mutex_lock(&inUnit->lock);
	au_free_render_buffers(inUnit);
	inUnit->initialized = false;
	pthread_mutex_unlock(&inUnit->lock);
	return noErr;
}

OSStatus
AudioOutputUnitStart(AudioUnit ci)
{
	if (ci == NULL)
		return paramErr;

	pthread_mutex_lock(&ci->lock);
	if (!ci->initialized) {
		pthread_mutex_unlock(&ci->lock);
		return kAudioUnitErr_Uninitialized;
	}
	if (ci->running) {
		pthread_mutex_unlock(&ci->lock);
		return noErr;
	}

	if (ci->dspFd < 0) {
		int fd = open("/dev/dsp", O_WRONLY | O_NONBLOCK | O_CLOEXEC);
		if (fd >= 0) {
			int fmt = OSS_AFMT_S16_LE;
			int ch = (int)ci->clientOutputFormat.mChannelsPerFrame;
			int rate = (int)ci->clientOutputFormat.mSampleRate;
			(void)ioctl(fd, OSS_SNDCTL_DSP_SETFMT, &fmt);
			(void)ioctl(fd, OSS_SNDCTL_DSP_CHANNELS, &ch);
			(void)ioctl(fd, OSS_SNDCTL_DSP_SPEED, &rate);
			ci->dspFd = fd;
		}
	}

	if (ci->startTimestampsAtZero)
		ci->sampleTime = 0.0;
	ci->stopRequested = false;
	ci->running = true;
	if (pthread_create(&ci->renderThread, NULL, au_render_thread_main, ci) != 0) {
		ci->running = false;
		if (ci->dspFd >= 0) {
			close(ci->dspFd);
			ci->dspFd = -1;
		}
		pthread_mutex_unlock(&ci->lock);
		return kAudioUnitErr_FailedInitialization;
	}
	ci->threadActive = true;
	pthread_mutex_unlock(&ci->lock);

	au_notify_property(ci, kAudioOutputUnitProperty_IsRunning,
	    kAudioUnitScope_Global, 0);
	return noErr;
}

OSStatus
AudioOutputUnitStop(AudioUnit ci)
{
	if (ci == NULL)
		return paramErr;

	pthread_mutex_lock(&ci->lock);
	if (!ci->threadActive && !ci->running) {
		pthread_mutex_unlock(&ci->lock);
		return noErr;
	}

	ci->stopRequested = true;
	ci->running = false;
	pthread_cond_signal(&ci->stopCond);

	bool sameThread = ci->threadActive &&
	    pthread_equal(pthread_self(), ci->renderThread);
	pthread_t tid = ci->renderThread;
	bool shouldJoin = ci->threadActive && !sameThread;
	if (shouldJoin)
		ci->threadActive = false;
	pthread_mutex_unlock(&ci->lock);

	if (shouldJoin)
		pthread_join(tid, NULL);

	pthread_mutex_lock(&ci->lock);
	if (ci->dspFd >= 0) {
		close(ci->dspFd);
		ci->dspFd = -1;
	}
	pthread_mutex_unlock(&ci->lock);

	au_notify_property(ci, kAudioOutputUnitProperty_IsRunning,
	    kAudioUnitScope_Global, 0);
	return noErr;
}

OSStatus
AudioUnitGetPropertyInfo(AudioUnit inUnit,
    AudioUnitPropertyID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    UInt32 *outDataSize,
    Boolean *outWritable)
{
	if (inUnit == NULL)
		return paramErr;

	UInt32 size = 0;
	Boolean writable = false;

	switch (inID) {
	case kAudioUnitProperty_StreamFormat:
		if (inElement > 1)
			return kAudioUnitErr_InvalidElement;
		size = (UInt32)sizeof(AudioStreamBasicDescription);
		writable = true;
		break;
	case kAudioUnitProperty_SampleRate:
		size = (UInt32)sizeof(Float64);
		writable = true;
		break;
	case kAudioUnitProperty_SetRenderCallback:
	case kAudioOutputUnitProperty_SetInputCallback:
		size = (UInt32)sizeof(AURenderCallbackStruct);
		writable = true;
		break;
	case kAudioOutputUnitProperty_CurrentDevice:
		size = (UInt32)sizeof(AudioDeviceID);
		writable = true;
		break;
	case kAudioOutputUnitProperty_EnableIO:
	case kAudioUnitProperty_MaximumFramesPerSlice:
	case kAudioDevicePropertyBufferFrameSize:
	case kAudioUnitProperty_ShouldAllocateBuffer:
	case kAudioOutputUnitProperty_StartTimestampsAtZero:
		size = (UInt32)sizeof(UInt32);
		writable = true;
		break;
	case kAudioOutputUnitProperty_HasIO:
	case kAudioOutputUnitProperty_IsRunning:
	case kAudioUnitProperty_ElementCount:
		size = (UInt32)sizeof(UInt32);
		writable = false;
		break;
	case kAudioUnitProperty_Latency:
		size = (UInt32)sizeof(Float64);
		writable = false;
		break;
	case kAudioUnitProperty_SupportedNumChannels:
		size = (UInt32)sizeof(AUChannelInfo);
		writable = false;
		break;
	default:
		(void)inScope;
		return kAudioUnitErr_InvalidProperty;
	}

	if (outDataSize != NULL)
		*outDataSize = size;
	if (outWritable != NULL)
		*outWritable = writable;
	return noErr;
}

OSStatus
AudioUnitGetProperty(AudioUnit inUnit,
    AudioUnitPropertyID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    void *outData,
    UInt32 *ioDataSize)
{
	if (inUnit == NULL || outData == NULL || ioDataSize == NULL)
		return paramErr;

	pthread_mutex_lock(&inUnit->lock);
	switch (inID) {
	case kAudioUnitProperty_StreamFormat: {
		if (*ioDataSize < sizeof(AudioStreamBasicDescription)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		AudioStreamBasicDescription *dst = (AudioStreamBasicDescription *)outData;
		if (inElement == 0) {
			*dst = (inScope == kAudioUnitScope_Output) ?
			    inUnit->deviceOutputFormat : inUnit->clientOutputFormat;
		} else if (inElement == 1) {
			*dst = (inScope == kAudioUnitScope_Input) ?
			    inUnit->deviceInputFormat : inUnit->clientInputFormat;
		} else {
			pthread_mutex_unlock(&inUnit->lock);
			return kAudioUnitErr_InvalidElement;
		}
		*ioDataSize = (UInt32)sizeof(AudioStreamBasicDescription);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	}
	case kAudioUnitProperty_SampleRate:
		if (*ioDataSize < sizeof(Float64)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		*(Float64 *)outData = (inElement == 1) ?
		    inUnit->clientInputFormat.mSampleRate :
		    inUnit->clientOutputFormat.mSampleRate;
		*ioDataSize = (UInt32)sizeof(Float64);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioUnitProperty_SetRenderCallback:
		if (*ioDataSize < sizeof(AURenderCallbackStruct)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		*(AURenderCallbackStruct *)outData = inUnit->renderCallback;
		*ioDataSize = (UInt32)sizeof(AURenderCallbackStruct);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioOutputUnitProperty_SetInputCallback:
		if (*ioDataSize < sizeof(AURenderCallbackStruct)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		*(AURenderCallbackStruct *)outData = inUnit->inputCallback;
		*ioDataSize = (UInt32)sizeof(AURenderCallbackStruct);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioOutputUnitProperty_CurrentDevice:
		if (*ioDataSize < sizeof(AudioDeviceID)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		*(AudioDeviceID *)outData = inUnit->currentDevice;
		*ioDataSize = (UInt32)sizeof(AudioDeviceID);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioOutputUnitProperty_EnableIO:
		if (*ioDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		*(UInt32 *)outData = (inElement == 1) ?
		    inUnit->enableInput : inUnit->enableOutput;
		*ioDataSize = (UInt32)sizeof(UInt32);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioOutputUnitProperty_HasIO:
		if (*ioDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		*(UInt32 *)outData = (inElement == 0) ? 1u : 0u;
		*ioDataSize = (UInt32)sizeof(UInt32);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioOutputUnitProperty_IsRunning:
		if (*ioDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		*(UInt32 *)outData = inUnit->running ? 1u : 0u;
		*ioDataSize = (UInt32)sizeof(UInt32);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioUnitProperty_MaximumFramesPerSlice:
		if (*ioDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		*(UInt32 *)outData = inUnit->maxFramesPerSlice;
		*ioDataSize = (UInt32)sizeof(UInt32);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioDevicePropertyBufferFrameSize:
		if (*ioDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		*(UInt32 *)outData = inUnit->bufferFrameSize;
		*ioDataSize = (UInt32)sizeof(UInt32);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioUnitProperty_ShouldAllocateBuffer:
		if (*ioDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		*(UInt32 *)outData = inUnit->shouldAllocateBuffer;
		*ioDataSize = (UInt32)sizeof(UInt32);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioOutputUnitProperty_StartTimestampsAtZero:
		if (*ioDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		*(UInt32 *)outData = inUnit->startTimestampsAtZero;
		*ioDataSize = (UInt32)sizeof(UInt32);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioUnitProperty_ElementCount:
		if (*ioDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		*(UInt32 *)outData = (inScope == kAudioUnitScope_Global) ? 1u : 2u;
		*ioDataSize = (UInt32)sizeof(UInt32);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioUnitProperty_Latency: {
		if (*ioDataSize < sizeof(Float64)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		Float64 sr = inUnit->clientOutputFormat.mSampleRate;
		*(Float64 *)outData = (sr > 0.0) ? (256.0 / sr) : 0.0;
		*ioDataSize = (UInt32)sizeof(Float64);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	}
	case kAudioUnitProperty_SupportedNumChannels: {
		if (*ioDataSize < sizeof(AUChannelInfo)) {
			pthread_mutex_unlock(&inUnit->lock);
			return -50;
		}
		AUChannelInfo *ci = (AUChannelInfo *)outData;
		ci->inChannels = -1;
		ci->outChannels = -1;
		*ioDataSize = (UInt32)sizeof(AUChannelInfo);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	}
	default:
		pthread_mutex_unlock(&inUnit->lock);
		return kAudioUnitErr_InvalidProperty;
	}
}

OSStatus
AudioUnitSetProperty(AudioUnit inUnit,
    AudioUnitPropertyID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    const void *inData,
    UInt32 inDataSize)
{
	if (inUnit == NULL)
		return paramErr;

	pthread_mutex_lock(&inUnit->lock);
	switch (inID) {
	case kAudioUnitProperty_StreamFormat: {
		if (inData == NULL || inDataSize < sizeof(AudioStreamBasicDescription)) {
			pthread_mutex_unlock(&inUnit->lock);
			return paramErr;
		}
		const AudioStreamBasicDescription *asbd =
		    (const AudioStreamBasicDescription *)inData;
		if (asbd->mFormatID != kAudioFormatLinearPCM ||
		    asbd->mSampleRate <= 0.0 ||
		    asbd->mChannelsPerFrame == 0 ||
		    asbd->mChannelsPerFrame > AU_MAX_CHANNELS) {
			pthread_mutex_unlock(&inUnit->lock);
			return kAudioUnitErr_FormatNotSupported;
		}
		if (inElement == 0) {
			if (inScope == kAudioUnitScope_Output)
				inUnit->deviceOutputFormat = *asbd;
			else
				inUnit->clientOutputFormat = *asbd;
			if (inUnit->initialized)
				(void)au_alloc_render_buffers(inUnit);
		} else if (inElement == 1) {
			if (inScope == kAudioUnitScope_Input)
				inUnit->deviceInputFormat = *asbd;
			else
				inUnit->clientInputFormat = *asbd;
		} else {
			pthread_mutex_unlock(&inUnit->lock);
			return kAudioUnitErr_InvalidElement;
		}
		pthread_mutex_unlock(&inUnit->lock);
		au_notify_property(inUnit, kAudioUnitProperty_StreamFormat, inScope, inElement);
		return noErr;
	}
	case kAudioUnitProperty_SampleRate: {
		if (inData == NULL || inDataSize < sizeof(Float64)) {
			pthread_mutex_unlock(&inUnit->lock);
			return paramErr;
		}
		Float64 sr = *(const Float64 *)inData;
		if (sr <= 0.0) {
			pthread_mutex_unlock(&inUnit->lock);
			return kAudioUnitErr_InvalidPropertyValue;
		}
		if (inElement == 1) {
			inUnit->clientInputFormat.mSampleRate = sr;
			inUnit->deviceInputFormat.mSampleRate = sr;
		} else {
			inUnit->clientOutputFormat.mSampleRate = sr;
			inUnit->deviceOutputFormat.mSampleRate = sr;
		}
		pthread_mutex_unlock(&inUnit->lock);
		au_notify_property(inUnit, kAudioUnitProperty_SampleRate, inScope, inElement);
		return noErr;
	}
	case kAudioUnitProperty_SetRenderCallback:
		if (inData == NULL || inDataSize < sizeof(AURenderCallbackStruct)) {
			pthread_mutex_unlock(&inUnit->lock);
			return paramErr;
		}
		inUnit->renderCallback = *(const AURenderCallbackStruct *)inData;
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioOutputUnitProperty_SetInputCallback:
		if (inData == NULL || inDataSize < sizeof(AURenderCallbackStruct)) {
			pthread_mutex_unlock(&inUnit->lock);
			return paramErr;
		}
		inUnit->inputCallback = *(const AURenderCallbackStruct *)inData;
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioOutputUnitProperty_CurrentDevice:
		if (inData == NULL || inDataSize < sizeof(AudioDeviceID)) {
			pthread_mutex_unlock(&inUnit->lock);
			return paramErr;
		}
		inUnit->currentDevice = *(const AudioDeviceID *)inData;
		pthread_mutex_unlock(&inUnit->lock);
		au_notify_property(inUnit, kAudioOutputUnitProperty_CurrentDevice,
		    inScope, inElement);
		return noErr;
	case kAudioOutputUnitProperty_EnableIO:
		if (inData == NULL || inDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return paramErr;
		}
		if (inElement == 1)
			inUnit->enableInput = *(const UInt32 *)inData ? 1u : 0u;
		else
			inUnit->enableOutput = *(const UInt32 *)inData ? 1u : 0u;
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioUnitProperty_MaximumFramesPerSlice: {
		if (inData == NULL || inDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return paramErr;
		}
		UInt32 mfps = *(const UInt32 *)inData;
		if (mfps == 0)
			mfps = 4096;
		inUnit->maxFramesPerSlice = mfps;
		if (inUnit->initialized)
			(void)au_alloc_render_buffers(inUnit);
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	}
	case kAudioDevicePropertyBufferFrameSize: {
		if (inData == NULL || inDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return paramErr;
		}
		UInt32 bfs = *(const UInt32 *)inData;
		if (bfs < 64)
			bfs = 64;
		if (bfs > inUnit->maxFramesPerSlice)
			bfs = inUnit->maxFramesPerSlice;
		inUnit->bufferFrameSize = bfs;
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	}
	case kAudioUnitProperty_ShouldAllocateBuffer:
		if (inData == NULL || inDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return paramErr;
		}
		inUnit->shouldAllocateBuffer = *(const UInt32 *)inData ? 1u : 0u;
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	case kAudioOutputUnitProperty_StartTimestampsAtZero:
		if (inData == NULL || inDataSize < sizeof(UInt32)) {
			pthread_mutex_unlock(&inUnit->lock);
			return paramErr;
		}
		inUnit->startTimestampsAtZero = *(const UInt32 *)inData ? 1u : 0u;
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	default:
		pthread_mutex_unlock(&inUnit->lock);
		return kAudioUnitErr_InvalidProperty;
	}
}

OSStatus
AudioUnitAddPropertyListener(AudioUnit inUnit,
    AudioUnitPropertyID inID,
    AudioUnitPropertyListenerProc inProc,
    void *inProcUserData)
{
	if (inUnit == NULL || inProc == NULL)
		return paramErr;

	pthread_mutex_lock(&inUnit->lock);
	if (inUnit->listenerCount == inUnit->listenerCap) {
		size_t newCap = (inUnit->listenerCap == 0) ? 8 : inUnit->listenerCap * 2;
		AUPropertyListenerEntry *next = (AUPropertyListenerEntry *)realloc(
		    inUnit->listeners, newCap * sizeof(AUPropertyListenerEntry));
		if (next == NULL) {
			pthread_mutex_unlock(&inUnit->lock);
			return memFullErr;
		}
		inUnit->listeners = next;
		inUnit->listenerCap = newCap;
	}
	inUnit->listeners[inUnit->listenerCount].id = inID;
	inUnit->listeners[inUnit->listenerCount].proc = inProc;
	inUnit->listeners[inUnit->listenerCount].userData = inProcUserData;
	inUnit->listenerCount++;
	pthread_mutex_unlock(&inUnit->lock);
	return noErr;
}

OSStatus
AudioUnitRemovePropertyListenerWithUserData(AudioUnit inUnit,
    AudioUnitPropertyID inID,
    AudioUnitPropertyListenerProc inProc,
    void *inProcUserData)
{
	if (inUnit == NULL || inProc == NULL)
		return paramErr;

	pthread_mutex_lock(&inUnit->lock);
	for (size_t i = 0; i < inUnit->listenerCount; i++) {
		if (inUnit->listeners[i].id == inID &&
		    inUnit->listeners[i].proc == inProc &&
		    inUnit->listeners[i].userData == inProcUserData) {
			inUnit->listeners[i] = inUnit->listeners[inUnit->listenerCount - 1];
			inUnit->listenerCount--;
			break;
		}
	}
	pthread_mutex_unlock(&inUnit->lock);
	return noErr;
}

OSStatus
AudioUnitGetParameter(AudioUnit inUnit,
    AudioUnitParameterID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    AudioUnitParameterValue *outValue)
{
	if (inUnit == NULL || outValue == NULL)
		return paramErr;

	pthread_mutex_lock(&inUnit->lock);
	if (inID == kHALOutputParam_Volume && inScope == kAudioUnitScope_Global) {
		*outValue = inUnit->volume;
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	}
	for (size_t i = 0; i < AU_MAX_PARAMS; i++) {
		if (inUnit->params[i].used &&
		    inUnit->params[i].id == inID &&
		    inUnit->params[i].scope == inScope &&
		    inUnit->params[i].element == inElement) {
			*outValue = inUnit->params[i].value;
			pthread_mutex_unlock(&inUnit->lock);
			return noErr;
		}
	}
	pthread_mutex_unlock(&inUnit->lock);
	*outValue = 0.0f;
	return noErr;
}

OSStatus
AudioUnitSetParameter(AudioUnit inUnit,
    AudioUnitParameterID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    AudioUnitParameterValue inValue,
    UInt32 inBufferOffsetInFrames)
{
	(void)inBufferOffsetInFrames;
	if (inUnit == NULL)
		return paramErr;

	pthread_mutex_lock(&inUnit->lock);
	if (inID == kHALOutputParam_Volume && inScope == kAudioUnitScope_Global) {
		if (inValue < 0.0f)
			inValue = 0.0f;
		else if (inValue > 1.0f)
			inValue = 1.0f;
		inUnit->volume = inValue;
		pthread_mutex_unlock(&inUnit->lock);
		return noErr;
	}
	for (size_t i = 0; i < AU_MAX_PARAMS; i++) {
		if (inUnit->params[i].used &&
		    inUnit->params[i].id == inID &&
		    inUnit->params[i].scope == inScope &&
		    inUnit->params[i].element == inElement) {
			inUnit->params[i].value = inValue;
			pthread_mutex_unlock(&inUnit->lock);
			return noErr;
		}
	}
	for (size_t i = 0; i < AU_MAX_PARAMS; i++) {
		if (!inUnit->params[i].used) {
			inUnit->params[i].used = true;
			inUnit->params[i].id = inID;
			inUnit->params[i].scope = inScope;
			inUnit->params[i].element = inElement;
			inUnit->params[i].value = inValue;
			pthread_mutex_unlock(&inUnit->lock);
			return noErr;
		}
	}
	pthread_mutex_unlock(&inUnit->lock);
	return kAudioUnitErr_InvalidParameter;
}

OSStatus
AudioUnitRender(AudioUnit inUnit,
    AudioUnitRenderActionFlags *ioActionFlags,
    const AudioTimeStamp *inTimeStamp,
    UInt32 inOutputBusNumber,
    UInt32 inNumberFrames,
    AudioBufferList *ioData)
{
	if (inUnit == NULL || ioData == NULL)
		return paramErr;

	pthread_mutex_lock(&inUnit->lock);
	if (!inUnit->initialized) {
		pthread_mutex_unlock(&inUnit->lock);
		return kAudioUnitErr_Uninitialized;
	}
	AURenderCallbackStruct cb = inUnit->renderCallback;
	pthread_mutex_unlock(&inUnit->lock);

	for (UInt32 i = 0; i < ioData->mNumberBuffers; i++) {
		if (ioData->mBuffers[i].mData != NULL && ioData->mBuffers[i].mDataByteSize > 0)
			memset(ioData->mBuffers[i].mData, 0, ioData->mBuffers[i].mDataByteSize);
	}

	if (cb.inputProc != NULL) {
		AudioUnitRenderActionFlags localFlags = 0;
		AudioUnitRenderActionFlags *flagsPtr = ioActionFlags ? ioActionFlags : &localFlags;
		AudioTimeStamp localTS;
		if (inTimeStamp == NULL) {
			memset(&localTS, 0, sizeof(localTS));
			localTS.mHostTime = mach_absolute_time();
			localTS.mFlags = kAudioTimeStampHostTimeValid;
			inTimeStamp = &localTS;
		}
		return cb.inputProc(cb.inputProcRefCon, flagsPtr, inTimeStamp,
		    inOutputBusNumber, inNumberFrames, ioData);
	}
	return noErr;
}
