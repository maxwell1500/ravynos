/*
 * MediaPlayer -- Objective-C classes for ravynOS.
 */
#import <Foundation/Foundation.h>

typedef NSInteger MPRemoteCommandHandlerStatus;
enum {
	MPRemoteCommandHandlerStatusSuccess = 0,
	MPRemoteCommandHandlerStatusNoSuchContent = 100,
	MPRemoteCommandHandlerStatusNoActionableNowPlayingItem = 110,
	MPRemoteCommandHandlerStatusDeviceNotFound = 120,
	MPRemoteCommandHandlerStatusCommandFailed = 200
};

typedef NSUInteger MPNowPlayingPlaybackState;
enum {
	MPNowPlayingPlaybackStateUnknown = 0,
	MPNowPlayingPlaybackStatePlaying = 1,
	MPNowPlayingPlaybackStatePaused = 2,
	MPNowPlayingPlaybackStateStopped = 3,
	MPNowPlayingPlaybackStateInterrupted = 4
};

@class MPRemoteCommand;

__attribute__((visibility("default")))
@interface MPRemoteCommandEvent : NSObject
@property (nonatomic, readonly) MPRemoteCommand *command;
@property (nonatomic, readonly) NSTimeInterval timestamp;
- (instancetype)initWithCommand:(MPRemoteCommand *)command
                      timestamp:(NSTimeInterval)timestamp;
@end

@implementation MPRemoteCommandEvent

- (instancetype)initWithCommand:(MPRemoteCommand *)command
                      timestamp:(NSTimeInterval)timestamp
{
	self = [super init];
	if (self) {
		_command = command;
		_timestamp = timestamp;
	}
	return self;
}

@end

@interface _MPRemoteCommandTargetEntry : NSObject
@property (nonatomic, weak) id target;
@property (nonatomic, assign) SEL action;
@property (nonatomic, copy) MPRemoteCommandHandlerStatus (^handler)(MPRemoteCommandEvent *);
@end

@implementation _MPRemoteCommandTargetEntry
@end

__attribute__((visibility("default")))
@interface MPRemoteCommand : NSObject {
	NSMutableArray *_targets;
}
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;

- (void)addTarget:(id)target action:(SEL)action;
- (void)removeTarget:(id)target action:(SEL)action;
- (void)removeTarget:(id)target;
- (id)addTargetWithHandler:(MPRemoteCommandHandlerStatus (^)(MPRemoteCommandEvent *event))handler;
@end

@implementation MPRemoteCommand

- (instancetype)init
{
	self = [super init];
	if (self) {
		_enabled = YES;
		_targets = [[NSMutableArray alloc] init];
	}
	return self;
}

- (void)addTarget:(id)target action:(SEL)action
{
	if (!target || !action)
		return;
	@synchronized (self) {
		_MPRemoteCommandTargetEntry *entry = [[_MPRemoteCommandTargetEntry alloc] init];
		entry.target = target;
		entry.action = action;
		[_targets addObject:entry];
	}
}

- (void)removeTarget:(id)target action:(SEL)action
{
	@synchronized (self) {
		NSMutableIndexSet *toRemove = [NSMutableIndexSet indexSet];
		for (NSUInteger i = 0; i < [_targets count]; i++) {
			_MPRemoteCommandTargetEntry *entry = _targets[i];
			if (entry.target == target && (action == NULL || entry.action == action))
				[toRemove addIndex:i];
		}
		[_targets removeObjectsAtIndexes:toRemove];
	}
}

- (void)removeTarget:(id)target
{
	@synchronized (self) {
		NSMutableIndexSet *toRemove = [NSMutableIndexSet indexSet];
		for (NSUInteger i = 0; i < [_targets count]; i++) {
			_MPRemoteCommandTargetEntry *entry = _targets[i];
			if (entry.target == target || entry == target)
				[toRemove addIndex:i];
		}
		[_targets removeObjectsAtIndexes:toRemove];
	}
}

- (id)addTargetWithHandler:(MPRemoteCommandHandlerStatus (^)(MPRemoteCommandEvent *event))handler
{
	if (!handler)
		return nil;
	_MPRemoteCommandTargetEntry *entry = [[_MPRemoteCommandTargetEntry alloc] init];
	entry.handler = handler;
	@synchronized (self) {
		[_targets addObject:entry];
	}
	return entry;
}

@end

__attribute__((visibility("default")))
@interface MPSkipIntervalCommand : MPRemoteCommand
@property (nonatomic, copy) NSArray *preferredIntervals;
@end

@implementation MPSkipIntervalCommand
- (instancetype)init
{
	self = [super init];
	if (self) {
		_preferredIntervals = @[@15];
	}
	return self;
}
@end

__attribute__((visibility("default")))
@interface MPChangePlaybackPositionCommand : MPRemoteCommand
@end

@implementation MPChangePlaybackPositionCommand
@end

__attribute__((visibility("default")))
@interface MPChangePlaybackRateCommand : MPRemoteCommand
@property (nonatomic, copy) NSArray *supportedPlaybackRates;
@end

@implementation MPChangePlaybackRateCommand
- (instancetype)init
{
	self = [super init];
	if (self) {
		_supportedPlaybackRates = @[@1.0];
	}
	return self;
}
@end

__attribute__((visibility("default")))
@interface MPRatingCommand : MPRemoteCommand
@property (nonatomic, assign) float minimumRating;
@property (nonatomic, assign) float maximumRating;
@end

@implementation MPRatingCommand
@end

__attribute__((visibility("default")))
@interface MPFeedbackCommand : MPRemoteCommand
@property (nonatomic, assign, getter=isActive) BOOL active;
@property (nonatomic, copy) NSString *localizedTitle;
@property (nonatomic, copy) NSString *localizedShortTitle;
@end

@implementation MPFeedbackCommand
@end

__attribute__((visibility("default")))
@interface MPNowPlayingInfoCenter : NSObject {
	NSDictionary *_nowPlayingInfo;
	MPNowPlayingPlaybackState _playbackState;
}
@property (nonatomic, copy) NSDictionary *nowPlayingInfo;
@property (nonatomic, assign) MPNowPlayingPlaybackState playbackState;

+ (MPNowPlayingInfoCenter *)defaultCenter;
@end

@implementation MPNowPlayingInfoCenter

+ (MPNowPlayingInfoCenter *)defaultCenter
{
	static MPNowPlayingInfoCenter *center = nil;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		center = [[MPNowPlayingInfoCenter alloc] init];
	});
	return center;
}

- (NSDictionary *)nowPlayingInfo
{
	@synchronized (self) {
		return _nowPlayingInfo;
	}
}

- (void)setNowPlayingInfo:(NSDictionary *)nowPlayingInfo
{
	@synchronized (self) {
		_nowPlayingInfo = [nowPlayingInfo copy];
	}
}

- (MPNowPlayingPlaybackState)playbackState
{
	@synchronized (self) {
		return _playbackState;
	}
}

- (void)setPlaybackState:(MPNowPlayingPlaybackState)playbackState
{
	@synchronized (self) {
		_playbackState = playbackState;
	}
}

@end

__attribute__((visibility("default")))
@interface MPRemoteCommandCenter : NSObject
@property (nonatomic, readonly) MPRemoteCommand *pauseCommand;
@property (nonatomic, readonly) MPRemoteCommand *playCommand;
@property (nonatomic, readonly) MPRemoteCommand *stopCommand;
@property (nonatomic, readonly) MPRemoteCommand *togglePlayPauseCommand;
@property (nonatomic, readonly) MPRemoteCommand *enableLanguageOptionCommand;
@property (nonatomic, readonly) MPRemoteCommand *disableLanguageOptionCommand;
@property (nonatomic, readonly) MPChangePlaybackRateCommand *changePlaybackRateCommand;
@property (nonatomic, readonly) MPRemoteCommand *changeRepeatModeCommand;
@property (nonatomic, readonly) MPRemoteCommand *changeShuffleModeCommand;
@property (nonatomic, readonly) MPRemoteCommand *nextTrackCommand;
@property (nonatomic, readonly) MPRemoteCommand *previousTrackCommand;
@property (nonatomic, readonly) MPSkipIntervalCommand *skipForwardCommand;
@property (nonatomic, readonly) MPSkipIntervalCommand *skipBackwardCommand;
@property (nonatomic, readonly) MPRemoteCommand *seekForwardCommand;
@property (nonatomic, readonly) MPRemoteCommand *seekBackwardCommand;
@property (nonatomic, readonly) MPChangePlaybackPositionCommand *changePlaybackPositionCommand;
@property (nonatomic, readonly) MPRatingCommand *ratingCommand;
@property (nonatomic, readonly) MPFeedbackCommand *likeCommand;
@property (nonatomic, readonly) MPFeedbackCommand *dislikeCommand;
@property (nonatomic, readonly) MPFeedbackCommand *bookmarkCommand;

+ (MPRemoteCommandCenter *)sharedCommandCenter;
@end

@implementation MPRemoteCommandCenter

+ (MPRemoteCommandCenter *)sharedCommandCenter
{
	static MPRemoteCommandCenter *center = nil;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		center = [[MPRemoteCommandCenter alloc] init];
	});
	return center;
}

- (instancetype)init
{
	self = [super init];
	if (self) {
		_pauseCommand = [[MPRemoteCommand alloc] init];
		_playCommand = [[MPRemoteCommand alloc] init];
		_stopCommand = [[MPRemoteCommand alloc] init];
		_togglePlayPauseCommand = [[MPRemoteCommand alloc] init];
		_enableLanguageOptionCommand = [[MPRemoteCommand alloc] init];
		_disableLanguageOptionCommand = [[MPRemoteCommand alloc] init];
		_changePlaybackRateCommand = [[MPChangePlaybackRateCommand alloc] init];
		_changeRepeatModeCommand = [[MPRemoteCommand alloc] init];
		_changeShuffleModeCommand = [[MPRemoteCommand alloc] init];
		_nextTrackCommand = [[MPRemoteCommand alloc] init];
		_previousTrackCommand = [[MPRemoteCommand alloc] init];
		_skipForwardCommand = [[MPSkipIntervalCommand alloc] init];
		_skipBackwardCommand = [[MPSkipIntervalCommand alloc] init];
		_seekForwardCommand = [[MPRemoteCommand alloc] init];
		_seekBackwardCommand = [[MPRemoteCommand alloc] init];
		_changePlaybackPositionCommand = [[MPChangePlaybackPositionCommand alloc] init];
		_ratingCommand = [[MPRatingCommand alloc] init];
		_likeCommand = [[MPFeedbackCommand alloc] init];
		_dislikeCommand = [[MPFeedbackCommand alloc] init];
		_bookmarkCommand = [[MPFeedbackCommand alloc] init];
	}
	return self;
}

@end
