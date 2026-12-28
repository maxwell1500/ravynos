/*
 * AVFoundation -- exported CoreFoundation/Foundation string constants for ravynOS.
 */

#include <CoreFoundation/CoreFoundation.h>
#include <pthread.h>
#include <stddef.h>

#define AVF_EXPORT __attribute__((visibility("default")))

AVF_EXPORT CFStringRef AVFoundationErrorDomain = NULL;
AVF_EXPORT CFStringRef AVCaptureDeviceWasConnectedNotification = NULL;
AVF_EXPORT CFStringRef AVCaptureDeviceWasDisconnectedNotification = NULL;
AVF_EXPORT CFStringRef AVCaptureSessionDidStartRunningNotification = NULL;
AVF_EXPORT CFStringRef AVCaptureSessionDidStopRunningNotification = NULL;
AVF_EXPORT CFStringRef AVCaptureSessionErrorKey = NULL;
AVF_EXPORT CFStringRef AVCaptureSessionPreset1280x720 = NULL;
AVF_EXPORT CFStringRef AVCaptureSessionPreset352x288 = NULL;
AVF_EXPORT CFStringRef AVCaptureSessionPreset640x480 = NULL;
AVF_EXPORT CFStringRef AVCaptureSessionPresetLow = NULL;
AVF_EXPORT CFStringRef AVCaptureSessionPresetHigh = NULL;
AVF_EXPORT CFStringRef AVCaptureSessionRuntimeErrorNotification = NULL;
AVF_EXPORT CFStringRef AVMediaTypeAudio = NULL;
AVF_EXPORT CFStringRef AVMediaTypeVideo = NULL;
AVF_EXPORT CFStringRef AVLayerVideoGravityResizeAspect = NULL;

static pthread_once_t sAVFInitConstantsOnce = PTHREAD_ONCE_INIT;

static void
avf_init_constants(void)
{
	struct {
		CFStringRef *slot;
		const char *text;
	} table[] = {
		{ &AVFoundationErrorDomain, "AVFoundationErrorDomain" },
		{ &AVCaptureDeviceWasConnectedNotification, "AVCaptureDeviceWasConnectedNotification" },
		{ &AVCaptureDeviceWasDisconnectedNotification, "AVCaptureDeviceWasDisconnectedNotification" },
		{ &AVCaptureSessionDidStartRunningNotification, "AVCaptureSessionDidStartRunningNotification" },
		{ &AVCaptureSessionDidStopRunningNotification, "AVCaptureSessionDidStopRunningNotification" },
		{ &AVCaptureSessionErrorKey, "AVCaptureSessionErrorKey" },
		{ &AVCaptureSessionPreset1280x720, "AVCaptureSessionPreset1280x720" },
		{ &AVCaptureSessionPreset352x288, "AVCaptureSessionPreset352x288" },
		{ &AVCaptureSessionPreset640x480, "AVCaptureSessionPreset640x480" },
		{ &AVCaptureSessionPresetLow, "AVCaptureSessionPresetLow" },
		{ &AVCaptureSessionPresetHigh, "AVCaptureSessionPresetHigh" },
		{ &AVCaptureSessionRuntimeErrorNotification, "AVCaptureSessionRuntimeErrorNotification" },
		{ &AVMediaTypeAudio, "soun" },
		{ &AVMediaTypeVideo, "vide" },
		{ &AVLayerVideoGravityResizeAspect, "AVLayerVideoGravityResizeAspect" },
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
avf_module_init(void)
{
	pthread_once(&sAVFInitConstantsOnce, avf_init_constants);
}
