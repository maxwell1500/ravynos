/*
 * Vision -- Objective-C classes for ravynOS.
 */
#import <Foundation/Foundation.h>

NSString *const VNErrorDomain __attribute__((visibility("default"))) = @"com.apple.Vision";

enum {
	VNErrorOperationFailed = 9,
	VNErrorUnsupportedRevision = 16
};

typedef NSInteger VNRequestTextRecognitionLevel;
enum {
	VNRequestTextRecognitionLevelAccurate = 0,
	VNRequestTextRecognitionLevelFast = 1
};

__attribute__((visibility("default")))
@interface VNRequest : NSObject <NSCopying>
@property (nonatomic, copy) void (^completionHandler)(VNRequest *request, NSError *error);
@property (nonatomic, copy) NSArray *results;
@property (nonatomic, assign) BOOL preferBackgroundProcessing;
@property (nonatomic, assign) BOOL usesCPUOnly;
@property (nonatomic, assign) NSUInteger revision;

- (instancetype)initWithCompletionHandler:(void (^)(VNRequest *request, NSError *error))completionHandler;
- (void)cancel;
@end

@implementation VNRequest

- (instancetype)init
{
	return [self initWithCompletionHandler:nil];
}

- (instancetype)initWithCompletionHandler:(void (^)(VNRequest *request, NSError *error))completionHandler
{
	self = [super init];
	if (self) {
		_completionHandler = [completionHandler copy];
		_results = @[];
		_revision = 1;
	}
	return self;
}

- (id)copyWithZone:(NSZone *)zone
{
	VNRequest *copy = [[[self class] allocWithZone:zone] initWithCompletionHandler:_completionHandler];
	copy.preferBackgroundProcessing = _preferBackgroundProcessing;
	copy.usesCPUOnly = _usesCPUOnly;
	copy.revision = _revision;
	return copy;
}

- (void)cancel
{
}

@end

__attribute__((visibility("default")))
@interface VNImageBasedRequest : VNRequest
@property (nonatomic, assign) NSRect regionOfInterest;
@end

@implementation VNImageBasedRequest

- (instancetype)initWithCompletionHandler:(void (^)(VNRequest *request, NSError *error))completionHandler
{
	self = [super initWithCompletionHandler:completionHandler];
	if (self) {
		_regionOfInterest = NSMakeRect(0.0, 0.0, 1.0, 1.0);
	}
	return self;
}

- (id)copyWithZone:(NSZone *)zone
{
	VNImageBasedRequest *copy = [super copyWithZone:zone];
	copy.regionOfInterest = _regionOfInterest;
	return copy;
}

@end

__attribute__((visibility("default")))
@interface VNRecognizeTextRequest : VNImageBasedRequest
@property (nonatomic, copy) NSArray *recognitionLanguages;
@property (nonatomic, copy) NSArray *customWords;
@property (nonatomic, assign) VNRequestTextRecognitionLevel recognitionLevel;
@property (nonatomic, assign) BOOL usesLanguageCorrection;
@property (nonatomic, assign) float minimumTextHeight;

+ (NSArray *)supportedRecognitionLanguagesForTextRecognitionLevel:(VNRequestTextRecognitionLevel)recognitionLevel
                                                                 revision:(NSUInteger)requestRevision
                                                                    error:(NSError **)error;
@end

@implementation VNRecognizeTextRequest

- (instancetype)initWithCompletionHandler:(void (^)(VNRequest *request, NSError *error))completionHandler
{
	self = [super initWithCompletionHandler:completionHandler];
	if (self) {
		_recognitionLanguages = @[];
		_customWords = @[];
		_recognitionLevel = VNRequestTextRecognitionLevelAccurate;
		_usesLanguageCorrection = YES;
	}
	return self;
}

- (id)copyWithZone:(NSZone *)zone
{
	VNRecognizeTextRequest *copy = [super copyWithZone:zone];
	copy.recognitionLanguages = _recognitionLanguages;
	copy.customWords = _customWords;
	copy.recognitionLevel = _recognitionLevel;
	copy.usesLanguageCorrection = _usesLanguageCorrection;
	copy.minimumTextHeight = _minimumTextHeight;
	return copy;
}

+ (NSArray *)supportedRecognitionLanguagesForTextRecognitionLevel:(VNRequestTextRecognitionLevel)recognitionLevel
                                                                 revision:(NSUInteger)requestRevision
                                                                    error:(NSError **)error
{
	(void)recognitionLevel;
	(void)requestRevision;
	if (error)
		*error = nil;
	return @[];
}

@end

__attribute__((visibility("default")))
@interface VNImageRequestHandler : NSObject {
	NSDictionary *_options;
	NSData *_imageData;
	NSURL *_imageURL;
	void *_imageRef;
	id _ciImage;
	NSUInteger _orientation;
}
@property (nonatomic, readonly, copy) NSDictionary *options;

- (instancetype)initWithCGImage:(void *)image options:(NSDictionary *)options;
- (instancetype)initWithCGImage:(void *)image orientation:(NSUInteger)orientation options:(NSDictionary *)options;
- (instancetype)initWithCIImage:(id)image options:(NSDictionary *)options;
- (instancetype)initWithCIImage:(id)image orientation:(NSUInteger)orientation options:(NSDictionary *)options;
- (instancetype)initWithCVPixelBuffer:(void *)pixelBuffer options:(NSDictionary *)options;
- (instancetype)initWithCVPixelBuffer:(void *)pixelBuffer orientation:(NSUInteger)orientation options:(NSDictionary *)options;
- (instancetype)initWithData:(NSData *)imageData options:(NSDictionary *)options;
- (instancetype)initWithData:(NSData *)imageData orientation:(NSUInteger)orientation options:(NSDictionary *)options;
- (instancetype)initWithURL:(NSURL *)imageURL options:(NSDictionary *)options;
- (instancetype)initWithURL:(NSURL *)imageURL orientation:(NSUInteger)orientation options:(NSDictionary *)options;
- (BOOL)performRequests:(NSArray *)requests error:(NSError **)error;
@end

@implementation VNImageRequestHandler

- (instancetype)init
{
	return [self initWithData:nil orientation:1 options:nil];
}

- (instancetype)initWithCGImage:(void *)image options:(NSDictionary *)options
{
	return [self initWithCGImage:image orientation:1 options:options];
}

- (instancetype)initWithCGImage:(void *)image orientation:(NSUInteger)orientation options:(NSDictionary *)options
{
	self = [super init];
	if (self) {
		_imageRef = image;
		_orientation = orientation;
		_options = options ? [options copy] : @{};
	}
	return self;
}

- (instancetype)initWithCIImage:(id)image options:(NSDictionary *)options
{
	return [self initWithCIImage:image orientation:1 options:options];
}

- (instancetype)initWithCIImage:(id)image orientation:(NSUInteger)orientation options:(NSDictionary *)options
{
	self = [super init];
	if (self) {
		_ciImage = image;
		_orientation = orientation;
		_options = options ? [options copy] : @{};
	}
	return self;
}

- (instancetype)initWithCVPixelBuffer:(void *)pixelBuffer options:(NSDictionary *)options
{
	return [self initWithCVPixelBuffer:pixelBuffer orientation:1 options:options];
}

- (instancetype)initWithCVPixelBuffer:(void *)pixelBuffer orientation:(NSUInteger)orientation options:(NSDictionary *)options
{
	self = [super init];
	if (self) {
		_imageRef = pixelBuffer;
		_orientation = orientation;
		_options = options ? [options copy] : @{};
	}
	return self;
}

- (instancetype)initWithData:(NSData *)imageData options:(NSDictionary *)options
{
	return [self initWithData:imageData orientation:1 options:options];
}

- (instancetype)initWithData:(NSData *)imageData orientation:(NSUInteger)orientation options:(NSDictionary *)options
{
	self = [super init];
	if (self) {
		_imageData = [imageData copy];
		_orientation = orientation;
		_options = options ? [options copy] : @{};
	}
	return self;
}

- (instancetype)initWithURL:(NSURL *)imageURL options:(NSDictionary *)options
{
	return [self initWithURL:imageURL orientation:1 options:options];
}

- (instancetype)initWithURL:(NSURL *)imageURL orientation:(NSUInteger)orientation options:(NSDictionary *)options
{
	self = [super init];
	if (self) {
		_imageURL = [imageURL copy];
		_orientation = orientation;
		_options = options ? [options copy] : @{};
	}
	return self;
}

- (BOOL)performRequests:(NSArray *)requests error:(NSError **)error
{
	if ([requests count] == 0)
		return YES;

	NSError *err = [NSError errorWithDomain:VNErrorDomain
	                                   code:VNErrorOperationFailed
	                               userInfo:@{
		NSLocalizedDescriptionKey: @"Vision text/image analysis is not available."
	}];
	for (VNRequest *req in requests) {
		if ([req isKindOfClass:[VNRequest class]]) {
			req.results = @[];
			if (req.completionHandler)
				req.completionHandler(req, err);
		}
	}
	if (error)
		*error = err;
	return NO;
}

@end
