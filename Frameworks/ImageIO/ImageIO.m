/*
 * ImageIO -- CGImageSource implementation backed by Onyx2D's O2ImageSource.
 */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <Onyx2D/O2DataProvider.h>
#import <Onyx2D/O2Image.h>
#import <Onyx2D/O2ImageSource.h>

typedef O2ImageSourceRef CGImageSourceRef;
typedef O2ImageRef CGImageRef;
typedef O2DataProviderRef CGDataProviderRef;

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
    return CGImageSourceCreateImageAtIndex(isrc, index, options);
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
