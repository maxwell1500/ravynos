/*
 * ImageIO -- CGImageSource implementation backed by Onyx2D's O2ImageSource.
 */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <Onyx2D/O2BitmapContext.h>
#import <Onyx2D/O2ColorSpace.h>
#import <Onyx2D/O2Context.h>
#import <Onyx2D/O2DataConsumer.h>
#import <Onyx2D/O2DataProvider.h>
#import <Onyx2D/O2Image.h>
#import <Onyx2D/O2ImageDestination.h>
#import <Onyx2D/O2ImageSource.h>

typedef O2ImageSourceRef CGImageSourceRef;
typedef O2ImageDestinationRef CGImageDestinationRef;
typedef O2ImageRef CGImageRef;
typedef O2DataProviderRef CGDataProviderRef;
typedef O2DataConsumerRef CGDataConsumerRef;

typedef enum {
    kCGImageStatusUnexpectedEOF = -5,
    kCGImageStatusInvalidData = -4,
    kCGImageStatusUnknownType = -3,
    kCGImageStatusReadingHeader = -2,
    kCGImageStatusIncomplete = -1,
    kCGImageStatusComplete = 0
} CGImageSourceStatus;

const CFStringRef kCGImageSourceTypeIdentifierHint __attribute__((visibility("default"))) =
    CFSTR("kCGImageSourceTypeIdentifierHint");
const CFStringRef kCGImageSourceShouldAllowFloat __attribute__((visibility("default"))) =
    CFSTR("kCGImageSourceShouldAllowFloat");
const CFStringRef kCGImageSourceShouldCache __attribute__((visibility("default"))) =
    CFSTR("kCGImageSourceShouldCache");
const CFStringRef kCGImageSourceShouldCacheImmediately __attribute__((visibility("default"))) =
    CFSTR("kCGImageSourceShouldCacheImmediately");
const CFStringRef kCGImageSourceCreateThumbnailFromImageIfAbsent __attribute__((visibility("default"))) =
    CFSTR("kCGImageSourceCreateThumbnailFromImageIfAbsent");
const CFStringRef kCGImageSourceCreateThumbnailFromImageAlways __attribute__((visibility("default"))) =
    CFSTR("kCGImageSourceCreateThumbnailFromImageAlways");
const CFStringRef kCGImageSourceThumbnailMaxPixelSize __attribute__((visibility("default"))) =
    CFSTR("kCGImageSourceThumbnailMaxPixelSize");
const CFStringRef kCGImageSourceCreateThumbnailWithTransform __attribute__((visibility("default"))) =
    CFSTR("kCGImageSourceCreateThumbnailWithTransform");

const CFStringRef kCGImagePropertyPixelWidth __attribute__((visibility("default"))) =
    CFSTR("PixelWidth");
const CFStringRef kCGImagePropertyPixelHeight __attribute__((visibility("default"))) =
    CFSTR("PixelHeight");
const CFStringRef kCGImagePropertyDPIWidth __attribute__((visibility("default"))) =
    CFSTR("DPIWidth");
const CFStringRef kCGImagePropertyDPIHeight __attribute__((visibility("default"))) =
    CFSTR("DPIHeight");
const CFStringRef kCGImagePropertyOrientation __attribute__((visibility("default"))) =
    CFSTR("Orientation");
const CFStringRef kCGImagePropertyTIFFDictionary __attribute__((visibility("default"))) =
    CFSTR("{TIFF}");
const CFStringRef kCGImagePropertyExifDictionary __attribute__((visibility("default"))) =
    CFSTR("{Exif}");

const CFStringRef kCGImageDestinationLossyCompressionQuality __attribute__((visibility("default"))) =
    CFSTR("kCGImageDestinationLossyCompressionQuality");
const CFStringRef kCGImageDestinationBackgroundColor __attribute__((visibility("default"))) =
    CFSTR("kCGImageDestinationBackgroundColor");
const CFStringRef kCGImageDestinationDPI __attribute__((visibility("default"))) =
    CFSTR("kCGImageDestinationDPI");

CFTypeID CGImageSourceGetTypeID(void)
{
    return 0;
}

CFArrayRef CGImageSourceCopyTypeIdentifiers(void)
{
    NSArray *types = [[NSArray alloc] initWithObjects:
        @"public.png",
        @"public.tiff",
        @"public.jpeg",
        @"com.microsoft.bmp",
        @"com.compuserve.gif",
        @"com.apple.icns",
        nil];
    return (CFArrayRef)types;
}

CGImageSourceRef CGImageSourceCreateWithDataProvider(CGDataProviderRef provider,
    CFDictionaryRef options)
{
    if (provider == NULL)
        return NULL;
    return [O2ImageSource newImageSourceWithDataProvider:provider options:options];
}

CGImageSourceRef CGImageSourceCreateWithData(CFDataRef data, CFDictionaryRef options)
{
    if (data == NULL)
        return NULL;
    return [O2ImageSource newImageSourceWithData:data options:options];
}

CGImageSourceRef CGImageSourceCreateWithURL(CFURLRef url, CFDictionaryRef options)
{
    if (url == NULL)
        return NULL;
    return [O2ImageSource newImageSourceWithURL:(NSURL *)url options:options];
}

size_t CGImageSourceGetCount(CGImageSourceRef isrc)
{
    if (isrc == NULL)
        return 0;
    return (size_t)[isrc count];
}

CFStringRef CGImageSourceGetType(CGImageSourceRef isrc)
{
    if (isrc == NULL)
        return NULL;
    return [isrc type];
}

CFDictionaryRef CGImageSourceCopyProperties(CGImageSourceRef isrc, CFDictionaryRef options)
{
    if (isrc == NULL)
        return NULL;
    return [isrc copyPropertiesAtIndex:0 options:options];
}

CFDictionaryRef CGImageSourceCopyPropertiesAtIndex(CGImageSourceRef isrc, size_t index,
    CFDictionaryRef options)
{
    if (isrc == NULL)
        return NULL;
    return [isrc copyPropertiesAtIndex:(unsigned)index options:options];
}

CGImageRef CGImageSourceCreateImageAtIndex(CGImageSourceRef isrc, size_t index,
    CFDictionaryRef options)
{
    if (isrc == NULL)
        return NULL;
    return O2ImageSourceCreateImageAtIndex(isrc, index, options);
}

CGImageRef CGImageSourceCreateThumbnailAtIndex(CGImageSourceRef isrc, size_t index,
    CFDictionaryRef options)
{
    CGImageRef full = CGImageSourceCreateImageAtIndex(isrc, index, options);
    if (full == NULL || options == NULL)
        return full;

    CFNumberRef maxNum = (CFNumberRef)CFDictionaryGetValue(options, kCGImageSourceThumbnailMaxPixelSize);
    double maxPixel = 0.0;
    if (maxNum != NULL && CFGetTypeID(maxNum) == CFNumberGetTypeID())
        CFNumberGetValue(maxNum, kCFNumberDoubleType, &maxPixel);

    size_t w = O2ImageGetWidth(full);
    size_t h = O2ImageGetHeight(full);
    if (maxPixel <= 0.0 || (w <= (size_t)maxPixel && h <= (size_t)maxPixel) || w == 0 || h == 0)
        return full;

    size_t dstW = (w >= h) ? (size_t)maxPixel : (size_t)((double)w * maxPixel / (double)h + 0.5);
    size_t dstH = (h >= w) ? (size_t)maxPixel : (size_t)((double)h * maxPixel / (double)w + 0.5);
    if (dstW < 1) dstW = 1;
    if (dstH < 1) dstH = 1;

    O2ColorSpaceRef cs = O2ColorSpaceCreateDeviceRGB();
    O2ContextRef ctx = O2BitmapContextCreate(NULL, dstW, dstH, 8, dstW * 4, cs,
        kO2ImageAlphaPremultipliedLast | kO2BitmapByteOrder32Big);
    O2ColorSpaceRelease(cs);
    if (ctx == NULL)
        return full;

    O2ContextSetInterpolationQuality(ctx, kO2InterpolationHigh);
    O2ContextDrawImage(ctx, O2RectMake(0, 0, (O2Float)dstW, (O2Float)dstH), full);
    CGImageRef thumb = O2BitmapContextCreateImage(ctx);
    O2ContextRelease(ctx);
    if (thumb != NULL) {
        O2ImageRelease(full);
        return thumb;
    }
    return full;
}

CGImageSourceStatus CGImageSourceGetStatus(CGImageSourceRef isrc)
{
    if (isrc == NULL)
        return kCGImageStatusInvalidData;
    return ([isrc count] > 0) ? kCGImageStatusComplete : kCGImageStatusUnknownType;
}

CGImageSourceStatus CGImageSourceGetStatusAtIndex(CGImageSourceRef isrc, size_t index)
{
    if (isrc == NULL)
        return kCGImageStatusInvalidData;
    return (index < (size_t)[isrc count]) ? kCGImageStatusComplete : kCGImageStatusInvalidData;
}

CFTypeID CGImageDestinationGetTypeID(void)
{
    return O2ImageDestinationGetTypeID();
}

CFArrayRef CGImageDestinationCopyTypeIdentifiers(void)
{
    return O2ImageDestinationCopyTypeIdentifiers();
}

CGImageDestinationRef CGImageDestinationCreateWithData(CFMutableDataRef data,
    CFStringRef type, size_t imageCount, CFDictionaryRef options)
{
    return O2ImageDestinationCreateWithData(data, type, imageCount, options);
}

CGImageDestinationRef CGImageDestinationCreateWithDataConsumer(CGDataConsumerRef dataConsumer,
    CFStringRef type, size_t imageCount, CFDictionaryRef options)
{
    return O2ImageDestinationCreateWithDataConsumer(dataConsumer, type, imageCount, options);
}

CGImageDestinationRef CGImageDestinationCreateWithURL(CFURLRef url,
    CFStringRef type, size_t imageCount, CFDictionaryRef options)
{
    return O2ImageDestinationCreateWithURL(url, type, imageCount, options);
}

void CGImageDestinationSetProperties(CGImageDestinationRef idst, CFDictionaryRef properties)
{
    O2ImageDestinationSetProperties(idst, properties);
}

void CGImageDestinationAddImage(CGImageDestinationRef idst, CGImageRef image,
    CFDictionaryRef properties)
{
    O2ImageDestinationAddImage(idst, image, properties);
}

void CGImageDestinationAddImageFromSource(CGImageDestinationRef idst,
    CGImageSourceRef isrc, size_t index, CFDictionaryRef properties)
{
    O2ImageDestinationAddImageFromSource(idst, isrc, index, properties);
}

bool CGImageDestinationFinalize(CGImageDestinationRef idst)
{
    return O2ImageDestinationFinalize(idst);
}
