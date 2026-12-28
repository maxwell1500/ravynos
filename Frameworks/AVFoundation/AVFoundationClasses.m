/*
 * AVFoundation -- Objective-C classes and honest runtime behaviour for ravynOS.
 */

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <dispatch/dispatch.h>
#include <stdint.h>

extern NSString * const AVFoundationErrorDomain;
extern NSString * const AVCaptureSessionPresetHigh;
extern NSString * const AVLayerVideoGravityResizeAspect;

#pragma pack(push, 4)

typedef struct {
	int64_t value;
	int32_t timescale;
	uint32_t flags;
	int64_t epoch;
} AVCMTime;

typedef struct {
	AVCMTime start;
	AVCMTime duration;
} AVCMTimeRange;

#pragma pack(pop)

static inline AVCMTime
av_cmtime_zero(void)
{
	AVCMTime t = { 0, 1, 1U, 0 };
	return t;
}

static inline AVCMTime
av_cmtime_invalid(void)
{
	AVCMTime t = { 0, 0, 0U, 0 };
	return t;
}

static inline AVCMTimeRange
av_cmtime_range_invalid(void)
{
	AVCMTimeRange r = { { 0, 0, 0U, 0 }, { 0, 0, 0U, 0 } };
	return r;
}

static NSError *
avf_unavailable_error(NSString *description)
{
	NSString *domain = AVFoundationErrorDomain ?: @"AVFoundationErrorDomain";
	NSDictionary *info = description ? @{ NSLocalizedDescriptionKey: description } : nil;
	return [NSError errorWithDomain:domain code:-11800 userInfo:info];
}

typedef NS_ENUM(NSInteger, AVAuthorizationStatus) {
	AVAuthorizationStatusNotDetermined = 0,
	AVAuthorizationStatusRestricted = 1,
	AVAuthorizationStatusDenied = 2,
	AVAuthorizationStatusAuthorized = 3,
};

typedef NS_ENUM(NSInteger, AVAssetReaderStatus) {
	AVAssetReaderStatusUnknown = 0,
	AVAssetReaderStatusReading = 1,
	AVAssetReaderStatusCompleted = 2,
	AVAssetReaderStatusFailed = 3,
	AVAssetReaderStatusCancelled = 4,
};

typedef NS_ENUM(NSInteger, AVPlayerStatus) {
	AVPlayerStatusUnknown = 0,
	AVPlayerStatusReadyToPlay = 1,
	AVPlayerStatusFailed = 2,
};

typedef NS_ENUM(NSInteger, AVQueuedSampleBufferRenderingStatus) {
	AVQueuedSampleBufferRenderingStatusUnknown = 0,
	AVQueuedSampleBufferRenderingStatusRendering = 1,
	AVQueuedSampleBufferRenderingStatusFailed = 2,
};

typedef NS_ENUM(NSInteger, AVKeyValueStatus) {
	AVKeyValueStatusUnknown = 0,
	AVKeyValueStatusLoading = 1,
	AVKeyValueStatusLoaded = 2,
	AVKeyValueStatusFailed = 3,
	AVKeyValueStatusCancelled = 4,
};

/* ------------------------------------------------------------------ */
/* AVAsset & AVURLAsset                                                */
/* ------------------------------------------------------------------ */

@class AVURLAsset;

@interface AVAsset : NSObject <NSCopying>
+ (instancetype)assetWithURL:(NSURL *)URL;
@property (nonatomic, readonly) AVCMTime duration;
@property (nonatomic, readonly) float preferredRate;
@property (nonatomic, readonly) float preferredVolume;
@property (nonatomic, readonly) CGAffineTransform preferredTransform;
@property (nonatomic, readonly) CGSize naturalSize;
@property (nonatomic, readonly) BOOL providesPreciseDurationAndTiming;
@property (nonatomic, readonly) NSArray *tracks;
@property (nonatomic, readonly, getter=isPlayable) BOOL playable;
@property (nonatomic, readonly, getter=isReadable) BOOL readable;
- (NSArray *)tracksWithMediaType:(NSString *)mediaType;
- (NSArray *)tracksWithMediaCharacteristic:(NSString *)mediaCharacteristic;
- (id)trackWithTrackID:(int32_t)trackID;
- (void)cancelLoading;
- (AVKeyValueStatus)statusOfValueForKey:(NSString *)key error:(NSError * _Nullable * _Nullable)outError;
- (void)loadValuesAsynchronouslyForKeys:(NSArray *)keys completionHandler:(void (^ _Nullable)(void))handler;
@end

@interface AVURLAsset : AVAsset {
@private
	NSURL *_url;
	NSDictionary *_options;
}
+ (instancetype)URLAssetWithURL:(NSURL *)URL options:(NSDictionary * _Nullable)options;
- (instancetype)initWithURL:(NSURL *)URL options:(NSDictionary * _Nullable)options;
@property (nonatomic, readonly, copy) NSURL *URL;
@property (nonatomic, readonly, copy, nullable) NSDictionary *options;
+ (NSArray *)audiovisualTypes;
+ (NSArray *)audiovisualMIMETypes;
+ (BOOL)isPlayableExtendedMIMEType:(NSString *)extendedMIMEType;
@end

@implementation AVAsset

+ (instancetype)assetWithURL:(NSURL *)URL
{
	return [[AVURLAsset alloc] initWithURL:URL options:nil];
}

- (id)copyWithZone:(NSZone *)zone
{
	(void)zone;
	return self;
}

- (AVCMTime)duration
{
	return av_cmtime_invalid();
}

- (float)preferredRate
{
	return 1.0f;
}

- (float)preferredVolume
{
	return 1.0f;
}

- (CGAffineTransform)preferredTransform
{
	return CGAffineTransformIdentity;
}

- (CGSize)naturalSize
{
	return CGSizeZero;
}

- (BOOL)providesPreciseDurationAndTiming
{
	return NO;
}

- (NSArray *)tracks
{
	return @[];
}

- (BOOL)isPlayable
{
	return NO;
}

- (BOOL)isReadable
{
	return NO;
}

- (NSArray *)tracksWithMediaType:(NSString *)mediaType
{
	(void)mediaType;
	return @[];
}

- (NSArray *)tracksWithMediaCharacteristic:(NSString *)mediaCharacteristic
{
	(void)mediaCharacteristic;
	return @[];
}

- (id)trackWithTrackID:(int32_t)trackID
{
	(void)trackID;
	return nil;
}

- (void)cancelLoading
{
}

- (AVKeyValueStatus)statusOfValueForKey:(NSString *)key error:(NSError * _Nullable * _Nullable)outError
{
	(void)key;
	if (outError) {
		*outError = avf_unavailable_error(@"Asset decoding is not available on this platform.");
	}
	return AVKeyValueStatusFailed;
}

- (void)loadValuesAsynchronouslyForKeys:(NSArray *)keys completionHandler:(void (^ _Nullable)(void))handler
{
	(void)keys;
	if (handler) {
		handler();
	}
}

@end

@implementation AVURLAsset

+ (instancetype)URLAssetWithURL:(NSURL *)URL options:(NSDictionary * _Nullable)options
{
	return [[self alloc] initWithURL:URL options:options];
}

- (instancetype)init
{
	return [self initWithURL:nil options:nil];
}

- (instancetype)initWithURL:(NSURL *)URL options:(NSDictionary * _Nullable)options
{
	self = [super init];
	if (self) {
		_url = [URL copy];
		_options = [options copy];
	}
	return self;
}

- (NSURL *)URL
{
	return _url;
}

- (NSDictionary *)options
{
	return _options;
}

+ (NSArray *)audiovisualTypes
{
	return @[];
}

+ (NSArray *)audiovisualMIMETypes
{
	return @[];
}

+ (BOOL)isPlayableExtendedMIMEType:(NSString *)extendedMIMEType
{
	(void)extendedMIMEType;
	return NO;
}

@end

/* ------------------------------------------------------------------ */
/* AVAssetReader & AVAssetReaderOutput                                 */
/* ------------------------------------------------------------------ */

@interface AVAssetReaderOutput : NSObject {
@private
	BOOL _alwaysCopiesSampleData;
}
@property (nonatomic, readonly, nullable) NSString *mediaType;
@property (nonatomic) BOOL alwaysCopiesSampleData;
- (void * _Nullable)copyNextSampleBuffer;
- (void)markConfigurationAsFinal;
@end

@implementation AVAssetReaderOutput

@synthesize alwaysCopiesSampleData = _alwaysCopiesSampleData;

- (instancetype)init
{
	self = [super init];
	if (self) {
		_alwaysCopiesSampleData = YES;
	}
	return self;
}

- (NSString *)mediaType
{
	return nil;
}

- (void *)copyNextSampleBuffer
{
	return NULL;
}

- (void)markConfigurationAsFinal
{
}

@end

@interface AVAssetReaderTrackOutput : AVAssetReaderOutput {
@private
	id _track;
	NSDictionary *_outputSettings;
}
+ (instancetype)assetReaderTrackOutputWithTrack:(id)track outputSettings:(NSDictionary * _Nullable)outputSettings;
- (instancetype)initWithTrack:(id)track outputSettings:(NSDictionary * _Nullable)outputSettings;
@property (nonatomic, readonly, nullable) id track;
@property (nonatomic, readonly, nullable) NSDictionary *outputSettings;
@end

@implementation AVAssetReaderTrackOutput

+ (instancetype)assetReaderTrackOutputWithTrack:(id)track outputSettings:(NSDictionary * _Nullable)outputSettings
{
	return [[self alloc] initWithTrack:track outputSettings:outputSettings];
}

- (instancetype)init
{
	return [self initWithTrack:nil outputSettings:nil];
}

- (instancetype)initWithTrack:(id)track outputSettings:(NSDictionary * _Nullable)outputSettings
{
	self = [super init];
	if (self) {
		_track = track;
		_outputSettings = [outputSettings copy];
	}
	return self;
}

- (id)track
{
	return _track;
}

- (NSDictionary *)outputSettings
{
	return _outputSettings;
}

@end

@interface AVAssetReader : NSObject {
@private
	AVAsset *_asset;
	AVAssetReaderStatus _status;
	NSError *_error;
	NSMutableArray *_outputs;
	AVCMTimeRange _timeRange;
}
+ (nullable instancetype)assetReaderWithAsset:(AVAsset *)asset error:(NSError * _Nullable * _Nullable)outError;
- (nullable instancetype)initWithAsset:(AVAsset *)asset error:(NSError * _Nullable * _Nullable)outError;
@property (nonatomic, readonly, retain) AVAsset *asset;
@property (readonly) AVAssetReaderStatus status;
@property (readonly, nullable) NSError *error;
@property (readonly) NSArray *outputs;
@property (nonatomic) AVCMTimeRange timeRange;
- (BOOL)canAddOutput:(AVAssetReaderOutput *)output;
- (void)addOutput:(AVAssetReaderOutput *)output;
- (BOOL)startReading;
- (void)cancelReading;
@end

@implementation AVAssetReader

@synthesize timeRange = _timeRange;

+ (nullable instancetype)assetReaderWithAsset:(AVAsset *)asset error:(NSError * _Nullable * _Nullable)outError
{
	return [[self alloc] initWithAsset:asset error:outError];
}

- (instancetype)init
{
	return [self initWithAsset:nil error:nil];
}

- (nullable instancetype)initWithAsset:(AVAsset *)asset error:(NSError * _Nullable * _Nullable)outError
{
	if (!asset) {
		if (outError) {
			*outError = avf_unavailable_error(@"AVAssetReader requires a non-nil AVAsset.");
		}
		return nil;
	}
	self = [super init];
	if (self) {
		_asset = asset;
		_status = AVAssetReaderStatusUnknown;
		_outputs = [[NSMutableArray alloc] init];
		_timeRange = av_cmtime_range_invalid();
	}
	return self;
}

- (AVAsset *)asset
{
	return _asset;
}

- (AVAssetReaderStatus)status
{
	return _status;
}

- (NSError *)error
{
	return _error;
}

- (NSArray *)outputs
{
	return [_outputs copy];
}

- (BOOL)canAddOutput:(AVAssetReaderOutput *)output
{
	return output != nil && _status == AVAssetReaderStatusUnknown && ![_outputs containsObject:output];
}

- (void)addOutput:(AVAssetReaderOutput *)output
{
	if ([self canAddOutput:output]) {
		[_outputs addObject:output];
	}
}

- (BOOL)startReading
{
	if (_status == AVAssetReaderStatusUnknown) {
		_status = AVAssetReaderStatusFailed;
		_error = avf_unavailable_error(@"Media reading is not supported on this platform.");
	}
	return NO;
}

- (void)cancelReading
{
	if (_status == AVAssetReaderStatusUnknown || _status == AVAssetReaderStatusReading) {
		_status = AVAssetReaderStatusCancelled;
	}
}

@end

/* ------------------------------------------------------------------ */
/* AVCaptureDevice, AVCaptureInput, AVCaptureOutput, AVCaptureSession  */
/* ------------------------------------------------------------------ */

@interface AVCaptureDevice : NSObject
+ (NSArray *)devices;
+ (NSArray *)devicesWithMediaType:(NSString *)mediaType;
+ (nullable instancetype)defaultDeviceWithMediaType:(NSString *)mediaType;
+ (nullable instancetype)deviceWithUniqueID:(NSString *)deviceUniqueID;
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(NSString *)mediaType;
+ (void)requestAccessForMediaType:(NSString *)mediaType completionHandler:(void (^)(BOOL granted))handler;
@property (nonatomic, readonly) NSString *uniqueID;
@property (nonatomic, readonly) NSString *modelID;
@property (nonatomic, readonly) NSString *localizedName;
@property (nonatomic, readonly, getter=isConnected) BOOL connected;
@property (nonatomic, readonly) NSArray *formats;
@property (nonatomic, readonly, nullable) id activeFormat;
- (BOOL)hasMediaType:(NSString *)mediaType;
- (BOOL)supportsAVCaptureSessionPreset:(NSString *)preset;
- (BOOL)lockForConfiguration:(NSError * _Nullable * _Nullable)outError;
- (void)unlockForConfiguration;
@end

@implementation AVCaptureDevice

+ (NSArray *)devices
{
	return @[];
}

+ (NSArray *)devicesWithMediaType:(NSString *)mediaType
{
	(void)mediaType;
	return @[];
}

+ (nullable instancetype)defaultDeviceWithMediaType:(NSString *)mediaType
{
	(void)mediaType;
	return nil;
}

+ (nullable instancetype)deviceWithUniqueID:(NSString *)deviceUniqueID
{
	(void)deviceUniqueID;
	return nil;
}

+ (AVAuthorizationStatus)authorizationStatusForMediaType:(NSString *)mediaType
{
	(void)mediaType;
	return AVAuthorizationStatusDenied;
}

+ (void)requestAccessForMediaType:(NSString *)mediaType completionHandler:(void (^)(BOOL granted))handler
{
	(void)mediaType;
	if (handler) {
		handler(NO);
	}
}

- (NSString *)uniqueID
{
	return @"";
}

- (NSString *)modelID
{
	return @"";
}

- (NSString *)localizedName
{
	return @"";
}

- (BOOL)isConnected
{
	return NO;
}

- (NSArray *)formats
{
	return @[];
}

- (id)activeFormat
{
	return nil;
}

- (BOOL)hasMediaType:(NSString *)mediaType
{
	(void)mediaType;
	return NO;
}

- (BOOL)supportsAVCaptureSessionPreset:(NSString *)preset
{
	(void)preset;
	return NO;
}

- (BOOL)lockForConfiguration:(NSError * _Nullable * _Nullable)outError
{
	if (outError) {
		*outError = avf_unavailable_error(@"No capture device is available.");
	}
	return NO;
}

- (void)unlockForConfiguration
{
}

@end

@interface AVCaptureInput : NSObject
@property (nonatomic, readonly) NSArray *ports;
@end

@implementation AVCaptureInput

- (NSArray *)ports
{
	return @[];
}

@end

@interface AVCaptureDeviceInput : AVCaptureInput {
@private
	AVCaptureDevice *_device;
}
+ (nullable instancetype)deviceInputWithDevice:(AVCaptureDevice *)device error:(NSError * _Nullable * _Nullable)outError;
- (nullable instancetype)initWithDevice:(AVCaptureDevice *)device error:(NSError * _Nullable * _Nullable)outError;
@property (nonatomic, readonly) AVCaptureDevice *device;
@end

@implementation AVCaptureDeviceInput

+ (nullable instancetype)deviceInputWithDevice:(AVCaptureDevice *)device error:(NSError * _Nullable * _Nullable)outError
{
	return [[self alloc] initWithDevice:device error:outError];
}

- (instancetype)init
{
	return [self initWithDevice:nil error:nil];
}

- (nullable instancetype)initWithDevice:(AVCaptureDevice *)device error:(NSError * _Nullable * _Nullable)outError
{
	if (!device) {
		if (outError) {
			*outError = avf_unavailable_error(@"Cannot create AVCaptureDeviceInput without a capture device.");
		}
		return nil;
	}
	self = [super init];
	if (self) {
		_device = device;
	}
	return self;
}

- (AVCaptureDevice *)device
{
	return _device;
}

@end

@interface AVCaptureOutput : NSObject
@property (nonatomic, readonly) NSArray *connections;
- (nullable id)connectionWithMediaType:(NSString *)mediaType;
@end

@implementation AVCaptureOutput

- (NSArray *)connections
{
	return @[];
}

- (nullable id)connectionWithMediaType:(NSString *)mediaType
{
	(void)mediaType;
	return nil;
}

@end

@interface AVCaptureVideoDataOutput : AVCaptureOutput {
@private
	NSDictionary *_videoSettings;
	BOOL _alwaysDiscardsLateVideoFrames;
	__weak id _sampleBufferDelegate;
	dispatch_queue_t _sampleBufferCallbackQueue;
}
@property (nonatomic, copy, nullable) NSDictionary *videoSettings;
@property (nonatomic) BOOL alwaysDiscardsLateVideoFrames;
@property (nonatomic, readonly, weak, nullable) id sampleBufferDelegate;
@property (nonatomic, readonly, nullable) dispatch_queue_t sampleBufferCallbackQueue;
@property (nonatomic, readonly) NSArray *availableVideoCVPixelFormatTypes;
@property (nonatomic, readonly) NSArray *availableVideoCodecTypes;
- (void)setSampleBufferDelegate:(nullable id)sampleBufferDelegate queue:(nullable dispatch_queue_t)sampleBufferCallbackQueue;
@end

@implementation AVCaptureVideoDataOutput

@synthesize videoSettings = _videoSettings;
@synthesize alwaysDiscardsLateVideoFrames = _alwaysDiscardsLateVideoFrames;

- (instancetype)init
{
	self = [super init];
	if (self) {
		_alwaysDiscardsLateVideoFrames = YES;
	}
	return self;
}

- (id)sampleBufferDelegate
{
	return _sampleBufferDelegate;
}

- (dispatch_queue_t)sampleBufferCallbackQueue
{
	return _sampleBufferCallbackQueue;
}

- (NSArray *)availableVideoCVPixelFormatTypes
{
	return @[];
}

- (NSArray *)availableVideoCodecTypes
{
	return @[];
}

- (void)setSampleBufferDelegate:(nullable id)sampleBufferDelegate queue:(nullable dispatch_queue_t)sampleBufferCallbackQueue
{
	_sampleBufferDelegate = sampleBufferDelegate;
	_sampleBufferCallbackQueue = sampleBufferCallbackQueue;
}

@end

@interface AVCaptureSession : NSObject {
@private
	NSString *_sessionPreset;
	NSMutableArray *_inputs;
	NSMutableArray *_outputs;
	BOOL _running;
	NSInteger _configDepth;
}
@property (nonatomic, copy) NSString *sessionPreset;
@property (nonatomic, readonly) NSArray *inputs;
@property (nonatomic, readonly) NSArray *outputs;
@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly, getter=isInterrupted) BOOL interrupted;
- (BOOL)canSetSessionPreset:(NSString *)preset;
- (BOOL)canAddInput:(AVCaptureInput *)input;
- (void)addInput:(AVCaptureInput *)input;
- (void)removeInput:(AVCaptureInput *)input;
- (BOOL)canAddOutput:(AVCaptureOutput *)output;
- (void)addOutput:(AVCaptureOutput *)output;
- (void)removeOutput:(AVCaptureOutput *)output;
- (void)beginConfiguration;
- (void)commitConfiguration;
- (void)startRunning;
- (void)stopRunning;
@end

@implementation AVCaptureSession

- (instancetype)init
{
	self = [super init];
	if (self) {
		_sessionPreset = [AVCaptureSessionPresetHigh ?: @"AVCaptureSessionPresetHigh" copy];
		_inputs = [[NSMutableArray alloc] init];
		_outputs = [[NSMutableArray alloc] init];
	}
	return self;
}

- (NSString *)sessionPreset
{
	return _sessionPreset;
}

- (void)setSessionPreset:(NSString *)sessionPreset
{
	if (sessionPreset) {
		_sessionPreset = [sessionPreset copy];
	}
}

- (NSArray *)inputs
{
	return [_inputs copy];
}

- (NSArray *)outputs
{
	return [_outputs copy];
}

- (BOOL)isRunning
{
	return _running;
}

- (BOOL)isInterrupted
{
	return NO;
}

- (BOOL)canSetSessionPreset:(NSString *)preset
{
	return preset != nil;
}

- (BOOL)canAddInput:(AVCaptureInput *)input
{
	return input != nil && ![_inputs containsObject:input];
}

- (void)addInput:(AVCaptureInput *)input
{
	if ([self canAddInput:input]) {
		[_inputs addObject:input];
	}
}

- (void)removeInput:(AVCaptureInput *)input
{
	if (input) {
		[_inputs removeObject:input];
	}
}

- (BOOL)canAddOutput:(AVCaptureOutput *)output
{
	return output != nil && ![_outputs containsObject:output];
}

- (void)addOutput:(AVCaptureOutput *)output
{
	if ([self canAddOutput:output]) {
		[_outputs addObject:output];
	}
}

- (void)removeOutput:(AVCaptureOutput *)output
{
	if (output) {
		[_outputs removeObject:output];
	}
}

- (void)beginConfiguration
{
	_configDepth++;
}

- (void)commitConfiguration
{
	if (_configDepth > 0) {
		_configDepth--;
	}
}

- (void)startRunning
{
	_running = NO;
}

- (void)stopRunning
{
	_running = NO;
}

@end

/* ------------------------------------------------------------------ */
/* AVSampleBufferDisplayLayer                                          */
/* ------------------------------------------------------------------ */

@interface AVSampleBufferDisplayLayer : CALayer {
@private
	CFTypeRef _controlTimebase;
	NSString *_videoGravity;
	AVQueuedSampleBufferRenderingStatus _status;
	NSError *_error;
}
@property (nonatomic, nullable) void *controlTimebase;
@property (copy) NSString *videoGravity;
@property (nonatomic, readonly, getter=isReadyForDisplay) BOOL readyForDisplay;
@property (nonatomic, readonly) AVQueuedSampleBufferRenderingStatus status;
@property (nonatomic, readonly, nullable) NSError *error;
@property (readonly, getter=isReadyForMoreMediaData) BOOL readyForMoreMediaData;
- (void)enqueueSampleBuffer:(void *)sampleBuffer;
- (void)flush;
- (void)flushAndRemoveImage;
- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block;
- (void)stopRequestingMediaData;
@end

@implementation AVSampleBufferDisplayLayer

- (instancetype)init
{
	self = [super init];
	if (self) {
		_videoGravity = [AVLayerVideoGravityResizeAspect ?: @"AVLayerVideoGravityResizeAspect" copy];
		_status = AVQueuedSampleBufferRenderingStatusUnknown;
	}
	return self;
}

- (void)dealloc
{
	if (_controlTimebase) {
		CFRelease(_controlTimebase);
		_controlTimebase = NULL;
	}
}

- (void *)controlTimebase
{
	return (void *)_controlTimebase;
}

- (void)setControlTimebase:(void *)controlTimebase
{
	if (_controlTimebase == controlTimebase) {
		return;
	}
	if (_controlTimebase) {
		CFRelease(_controlTimebase);
		_controlTimebase = NULL;
	}
	if (controlTimebase) {
		_controlTimebase = CFRetain(controlTimebase);
	}
}

- (NSString *)videoGravity
{
	return _videoGravity;
}

- (void)setVideoGravity:(NSString *)videoGravity
{
	if (videoGravity) {
		_videoGravity = [videoGravity copy];
	}
}

- (BOOL)isReadyForDisplay
{
	return NO;
}

- (AVQueuedSampleBufferRenderingStatus)status
{
	return _status;
}

- (NSError *)error
{
	return _error;
}

- (BOOL)isReadyForMoreMediaData
{
	return NO;
}

- (void)enqueueSampleBuffer:(void *)sampleBuffer
{
	(void)sampleBuffer;
}

- (void)flush
{
	_status = AVQueuedSampleBufferRenderingStatusUnknown;
	_error = nil;
}

- (void)flushAndRemoveImage
{
	[self flush];
}

- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block
{
	(void)queue;
	(void)block;
}

- (void)stopRequestingMediaData
{
}

@end

/* ------------------------------------------------------------------ */
/* AVAudioPlayer                                                       */
/* ------------------------------------------------------------------ */

@interface AVAudioPlayer : NSObject {
@private
	NSURL *_url;
	NSData *_data;
	BOOL _playing;
	float _pan;
	float _volume;
	BOOL _enableRate;
	float _rate;
	NSTimeInterval _currentTime;
	NSInteger _numberOfLoops;
	BOOL _meteringEnabled;
	NSString *_currentDevice;
	__weak id _delegate;
}
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)outError;
- (nullable instancetype)initWithData:(NSData *)data error:(NSError * _Nullable * _Nullable)outError;
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url fileTypeHint:(NSString * _Nullable)utiString error:(NSError * _Nullable * _Nullable)outError;
- (nullable instancetype)initWithData:(NSData *)data fileTypeHint:(NSString * _Nullable)utiString error:(NSError * _Nullable * _Nullable)outError;
- (BOOL)prepareToPlay;
- (BOOL)play;
- (BOOL)playAtTime:(NSTimeInterval)time;
- (void)pause;
- (void)stop;
@property (readonly, getter=isPlaying) BOOL playing;
@property (readonly) NSUInteger numberOfChannels;
@property (readonly) NSTimeInterval duration;
@property (copy, nullable) NSString *currentDevice;
@property (weak, nullable) id delegate;
@property (readonly, nullable) NSURL *url;
@property (readonly, nullable) NSData *data;
@property float pan;
@property float volume;
- (void)setVolume:(float)volume fadeDuration:(NSTimeInterval)duration;
@property BOOL enableRate;
@property float rate;
@property NSTimeInterval currentTime;
@property (readonly) NSTimeInterval deviceCurrentTime;
@property NSInteger numberOfLoops;
@property (readonly) NSDictionary *settings;
@property (getter=isMeteringEnabled) BOOL meteringEnabled;
- (void)updateMeters;
- (float)peakPowerForChannel:(NSUInteger)channelNumber;
- (float)averagePowerForChannel:(NSUInteger)channelNumber;
@end

@implementation AVAudioPlayer

@synthesize playing = _playing;
@synthesize currentDevice = _currentDevice;
@synthesize delegate = _delegate;
@synthesize pan = _pan;
@synthesize volume = _volume;
@synthesize enableRate = _enableRate;
@synthesize rate = _rate;
@synthesize currentTime = _currentTime;
@synthesize numberOfLoops = _numberOfLoops;
@synthesize meteringEnabled = _meteringEnabled;

- (instancetype)init
{
	self = [super init];
	if (self) {
		_volume = 1.0f;
		_rate = 1.0f;
	}
	return self;
}

- (nullable instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)outError
{
	return [self initWithContentsOfURL:url fileTypeHint:nil error:outError];
}

- (nullable instancetype)initWithData:(NSData *)data error:(NSError * _Nullable * _Nullable)outError
{
	return [self initWithData:data fileTypeHint:nil error:outError];
}

- (nullable instancetype)initWithContentsOfURL:(NSURL *)url fileTypeHint:(NSString * _Nullable)utiString error:(NSError * _Nullable * _Nullable)outError
{
	(void)utiString;
	if (!url) {
		if (outError) {
			*outError = avf_unavailable_error(@"AVAudioPlayer requires a non-nil URL.");
		}
		return nil;
	}
	self = [self init];
	if (self) {
		_url = [url copy];
	}
	return self;
}

- (nullable instancetype)initWithData:(NSData *)data fileTypeHint:(NSString * _Nullable)utiString error:(NSError * _Nullable * _Nullable)outError
{
	(void)utiString;
	if (!data) {
		if (outError) {
			*outError = avf_unavailable_error(@"AVAudioPlayer requires non-nil audio data.");
		}
		return nil;
	}
	self = [self init];
	if (self) {
		_data = [data copy];
	}
	return self;
}

- (NSURL *)url
{
	return _url;
}

- (NSData *)data
{
	return _data;
}

- (NSUInteger)numberOfChannels
{
	return 0;
}

- (NSTimeInterval)duration
{
	return 0.0;
}

- (NSTimeInterval)deviceCurrentTime
{
	return 0.0;
}

- (NSDictionary *)settings
{
	return @{};
}

- (BOOL)prepareToPlay
{
	return NO;
}

- (BOOL)play
{
	_playing = NO;
	return NO;
}

- (BOOL)playAtTime:(NSTimeInterval)time
{
	(void)time;
	_playing = NO;
	return NO;
}

- (void)pause
{
	_playing = NO;
}

- (void)stop
{
	_playing = NO;
	_currentTime = 0.0;
}

- (void)setVolume:(float)volume fadeDuration:(NSTimeInterval)duration
{
	(void)duration;
	_volume = volume;
}

- (void)updateMeters
{
}

- (float)peakPowerForChannel:(NSUInteger)channelNumber
{
	(void)channelNumber;
	return -160.0f;
}

- (float)averagePowerForChannel:(NSUInteger)channelNumber
{
	(void)channelNumber;
	return -160.0f;
}

@end

/* ------------------------------------------------------------------ */
/* AVPlayerItem & AVPlayer                                             */
/* ------------------------------------------------------------------ */

@interface AVPlayerItem : NSObject <NSCopying> {
@private
	AVAsset *_asset;
}
+ (instancetype)playerItemWithURL:(NSURL *)URL;
+ (instancetype)playerItemWithAsset:(AVAsset *)asset;
- (instancetype)initWithURL:(NSURL *)URL;
- (instancetype)initWithAsset:(AVAsset *)asset;
@property (nonatomic, readonly) AVAsset *asset;
@property (nonatomic, readonly) AVCMTime duration;
@end

@implementation AVPlayerItem

+ (instancetype)playerItemWithURL:(NSURL *)URL
{
	return [[self alloc] initWithURL:URL];
}

+ (instancetype)playerItemWithAsset:(AVAsset *)asset
{
	return [[self alloc] initWithAsset:asset];
}

- (instancetype)init
{
	return [self initWithAsset:nil];
}

- (instancetype)initWithURL:(NSURL *)URL
{
	return [self initWithAsset:[AVAsset assetWithURL:URL]];
}

- (instancetype)initWithAsset:(AVAsset *)asset
{
	self = [super init];
	if (self) {
		_asset = asset;
	}
	return self;
}

- (id)copyWithZone:(NSZone *)zone
{
	(void)zone;
	return [[AVPlayerItem alloc] initWithAsset:_asset];
}

- (AVAsset *)asset
{
	return _asset;
}

- (AVCMTime)duration
{
	return _asset ? [_asset duration] : av_cmtime_invalid();
}

@end

@interface AVPlayer : NSObject {
@private
	AVPlayerItem *_currentItem;
	AVPlayerStatus _status;
	NSError *_error;
	float _rate;
	float _volume;
	BOOL _muted;
}
+ (instancetype)playerWithURL:(NSURL *)URL;
+ (instancetype)playerWithPlayerItem:(nullable AVPlayerItem *)item;
- (instancetype)initWithURL:(NSURL *)URL;
- (instancetype)initWithPlayerItem:(nullable AVPlayerItem *)item;
@property (readonly) AVPlayerStatus status;
@property (readonly, nullable) NSError *error;
@property float rate;
@property float volume;
@property (getter=isMuted) BOOL muted;
@property (readonly, nullable) AVPlayerItem *currentItem;
- (void)play;
- (void)pause;
- (void)replaceCurrentItemWithPlayerItem:(nullable AVPlayerItem *)item;
- (AVCMTime)currentTime;
- (void)seekToTime:(AVCMTime)time;
- (void)seekToTime:(AVCMTime)time completionHandler:(void (^ _Nullable)(BOOL finished))completionHandler;
- (id)addPeriodicTimeObserverForInterval:(AVCMTime)interval queue:(nullable dispatch_queue_t)queue usingBlock:(void (^)(AVCMTime time))block;
- (void)removeTimeObserver:(id)observer;
@end

@implementation AVPlayer

@synthesize rate = _rate;
@synthesize volume = _volume;
@synthesize muted = _muted;

+ (instancetype)playerWithURL:(NSURL *)URL
{
	return [[self alloc] initWithURL:URL];
}

+ (instancetype)playerWithPlayerItem:(nullable AVPlayerItem *)item
{
	return [[self alloc] initWithPlayerItem:item];
}

- (instancetype)init
{
	return [self initWithPlayerItem:nil];
}

- (instancetype)initWithURL:(NSURL *)URL
{
	AVPlayerItem *item = URL ? [AVPlayerItem playerItemWithURL:URL] : nil;
	return [self initWithPlayerItem:item];
}

- (instancetype)initWithPlayerItem:(nullable AVPlayerItem *)item
{
	self = [super init];
	if (self) {
		_currentItem = item;
		_status = AVPlayerStatusUnknown;
		_rate = 0.0f;
		_volume = 1.0f;
	}
	return self;
}

- (AVPlayerStatus)status
{
	return _status;
}

- (NSError *)error
{
	return _error;
}

- (AVPlayerItem *)currentItem
{
	return _currentItem;
}

- (void)play
{
	_rate = 0.0f;
}

- (void)pause
{
	_rate = 0.0f;
}

- (void)replaceCurrentItemWithPlayerItem:(nullable AVPlayerItem *)item
{
	_currentItem = item;
}

- (AVCMTime)currentTime
{
	return av_cmtime_zero();
}

- (void)seekToTime:(AVCMTime)time
{
	(void)time;
}

- (void)seekToTime:(AVCMTime)time completionHandler:(void (^ _Nullable)(BOOL finished))completionHandler
{
	(void)time;
	if (completionHandler) {
		completionHandler(NO);
	}
}

- (id)addPeriodicTimeObserverForInterval:(AVCMTime)interval queue:(nullable dispatch_queue_t)queue usingBlock:(void (^)(AVCMTime time))block
{
	(void)interval;
	(void)queue;
	(void)block;
	return [[NSObject alloc] init];
}

- (void)removeTimeObserver:(id)observer
{
	(void)observer;
}

@end
