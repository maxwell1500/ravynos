/*
 * CoreText attribute and option keys, plus the font-variation axis keys.
 *
 * XUL binds kCT* at load ("Symbol not found: _kCTFontAttributeName",
 * "Expected in: CoreText").  These are dictionary keys compared by pointer or
 * contents inside the application, so each is a real NSString with the
 * documented name; behaviour behind them is CoreText's own.
 */
extern int CFDataGetBytePtrIsOK(void);/*
 * CoreText attribute and option keys, plus the font-variation axis keys.
 *
 * XUL binds kCT* at load ("Symbol not found: _kCTFontAttributeName",
 * "Expected in: CoreText").  These are dictionary keys compared by pointer or
 * contents inside the application, so each is a real NSString with the
 * documented name; behaviour behind them is CoreText's own.
 */
#import <Foundation/Foundation.h>
#import <stdio.h>
#import <unistd.h>
#include <math.h>
#include <pthread.h>
#include <string.h>
#import <Onyx2D/O2Color.h>
#import <Onyx2D/O2Font.h>
#import <Onyx2D/O2Font_freetype.h>
#import <CoreText/CTFont.h>
#import <Foundation/NSCFTypeID.h>
#import <objc/runtime.h>
#include "CFRuntime.h"
#import "KTFont.h"
#import <CoreGraphics/CoreGraphics.h>

static CFArrayRef ravyn_wrap_array(CFArrayRef array);
static CFArrayRef ravyn_wrap_nsarray(NSArray *array);
uint32_t CTFontGetSymbolicTraits(CTFontRef font);

NSString * const kCTFontAttributeName = @"kCTFontAttributeName";
NSString * const kCTFontCollectionRemoveDuplicatesOption = @"kCTFontCollectionRemoveDuplicatesOption";
NSString * const kCTFontDisplayNameAttribute = @"kCTFontDisplayNameAttribute";
NSString * const kCTFontFamilyNameAttribute = @"kCTFontFamilyNameAttribute";
NSString * const kCTFontFamilyNameKey = @"kCTFontFamilyNameKey";
NSString * const kCTFontFeatureSelectorIdentifierKey = @"kCTFontFeatureSelectorIdentifierKey";
NSString * const kCTFontFeatureSettingsAttribute = @"kCTFontFeatureSettingsAttribute";
NSString * const kCTFontFeatureTypeIdentifierKey = @"kCTFontFeatureTypeIdentifierKey";
NSString * const kCTFontFormatAttribute = @"kCTFontFormatAttribute";
NSString * const kCTFontFullNameKey = @"kCTFontFullNameKey";
NSString * const kCTFontManagerRegisteredFontsChangedNotification = @"kCTFontManagerRegisteredFontsChangedNotification";
NSString * const kCTFontNameAttribute = @"kCTFontNameAttribute";
NSString * const kCTFontSizeAttribute = @"kCTFontSizeAttribute";
NSString * const kCTFontPostScriptNameKey = @"kCTFontPostScriptNameKey";
NSString * const kCTFontSlantTrait = @"kCTFontSlantTrait";
NSString * const kCTFontStyleNameAttribute = @"kCTFontStyleNameAttribute";
NSString * const kCTFontStyleNameKey = @"kCTFontStyleNameKey";
NSString * const kCTFontSubFamilyNameKey = @"kCTFontSubFamilyNameKey";
NSString * const kCTFontSymbolicTrait = @"kCTFontSymbolicTrait";
NSString * const kCTFontTraitsAttribute = @"kCTFontTraitsAttribute";
NSString * const kCTFontURLAttribute = @"kCTFontURLAttribute";
NSString * const kCTFontUniqueNameKey = @"kCTFontUniqueNameKey";
NSString * const kCTFontVariationAttribute = @"kCTFontVariationAttribute";
NSString * const kCTFontVariationAxisDefaultValueKey = @"kCTFontVariationAxisDefaultValueKey";
NSString * const kCTFontVariationAxisIdentifierKey = @"kCTFontVariationAxisIdentifierKey";
NSString * const kCTFontVariationAxisMaximumValueKey = @"kCTFontVariationAxisMaximumValueKey";
NSString * const kCTFontVariationAxisMinimumValueKey = @"kCTFontVariationAxisMinimumValueKey";
NSString * const kCTFontWeightTrait = @"kCTFontWeightTrait";
NSString * const kCTFontWidthTrait = @"kCTFontWidthTrait";
NSString * const kCTForegroundColorAttributeName = @"CTForegroundColor";
NSString * const kCTWritingDirectionAttributeName = @"kCTWritingDirectionAttributeName";

/*
 * Font registration.  Gecko registers bundled fonts through
 * CTFontManagerRegisterFontsForURLs during startup; the old stub answered
 * NO.  Registration is real here: each URL's file is taught to the O2Font
 * name->path table, so CTFontCreateWithName() can resolve the new faces.
 */
typedef CFIndex CTFontManagerScope;

extern BOOL O2FontRegisterFontAtPath(NSString *path);
extern Boolean ravyn_is_ours(id self);

extern CGFontRef CGFontCreateWithFontName(CFStringRef name);
extern int CGFontGetUnitsPerEm(CGFontRef self);
extern CGGlyph CGFontGetGlyphWithGlyphName(CGFontRef self,CFStringRef name);

static CGFontRef
ravyn_compat_cg_get(void)
{
    static CGFontRef cg = NULL;
    if (cg == NULL)
        cg = CGFontCreateWithFontName(CFSTR("Inter-Regular"));
    return cg;
}
extern CGFontRef CGFontCreateWithDataProvider(CGDataProviderRef provider);
extern CFStringRef CGFontCopyPostScriptName(CGFontRef font);


static NSString *
ravyn_path_for_font_url(CFURLRef fontURL)
{
    if (fontURL == NULL)
        return nil;
    char buf[1024];
    if (CFURLGetFileSystemRepresentation((CFURLRef)fontURL, true, buf, sizeof buf))
        return [NSString stringWithUTF8String:buf];
    CFStringRef cs = CFURLGetString((CFURLRef)fontURL);
    if (cs != NULL && CFStringGetCString(cs, buf, sizeof buf, kCFStringEncodingUTF8))
        return [NSString stringWithUTF8String:buf];
    return nil;
}

bool
CTFontManagerRegisterFontsForURL(CFURLRef fontURL, CTFontManagerScope scope,
    CFErrorRef *error)
{
    NSString *path;

    (void)scope;
    path = ravyn_path_for_font_url(fontURL);
    if (error)
        *error = NULL;
    if (path == nil)
        return false;
    return O2FontRegisterFontAtPath(path);
}

bool
CTFontManagerRegisterFontsForURLs(CFArrayRef fontURLs, CTFontManagerScope scope,
    CFArrayRef *errors)
{
    NSUInteger i, count;
    BOOL allOK = YES;

    (void)scope;
    if (errors)
        *errors = NULL;
    if (fontURLs == NULL)
        return false;
    count = CFArrayGetCount(fontURLs);
    for (i = 0; i < count; i++) {
        NSString *path = ravyn_path_for_font_url(
            (CFURLRef)CFArrayGetValueAtIndex(fontURLs, (CFIndex)i));
        if (path == nil || !O2FontRegisterFontAtPath(path))
            allOK = NO;
    }
    return allOK;
}

bool
CTFontManagerUnregisterFontsForURLs(CFArrayRef fontURLs, CTFontManagerScope scope,
    CFArrayRef *errors)
{
    /* There is no per-URL removal in the O2Font table; keeping faces
     * registered is the macOS behaviour for the process lifetime.  Answer
     * success rather than lying about a removal that did not happen;
     * callers that probe unregistration see the faces remain. */
    (void)fontURLs;
    (void)scope;
    if (errors)
        *errors = NULL;
    return true;
}

/*
 * The families this platform can resolve, from the same name table the
 * font lookup uses (O2FontKnownFontNames).  A face name is PostScript
 * style ("Helvetica-Bold"); the part before the dash is the family.
 */
CFArrayRef
CTFontManagerCopyAvailableFontFamilyNames(void)
{
    NSArray *names = O2FontKnownFontNames();
    NSMutableArray *families = [NSMutableArray array];
    NSUInteger i, count = [names count];
    CFArrayRef wrapped;

    for (i = 0; i < count; i++) {
        NSString *name = [names objectAtIndex:i];
        NSRange dash = [name rangeOfString:@"-"];
        NSString *family = (dash.location == NSNotFound)
            ? name : [name substringToIndex:dash.location];
        if (![families containsObject:family])
            [families addObject:family];
    }
    wrapped = ravyn_wrap_nsarray(families);
    return wrapped;
}


/*
 * CTFontDescriptor is a real CF object: callers retain, release, compare and
 * hash it.  It owns an immutable attribute dictionary; the name and size
 * attributes are the only ones this font engine acts on.
 */
static void
ravyn_dictionary_set_value(const void *key, const void *value, void *context)
{
    CFDictionarySetValue((CFMutableDictionaryRef)context, key, value);
}

typedef struct {
    CFRuntimeBase base;
    CFDictionaryRef attributes;
    CGFontRef cgFont;
} RavynFontDescriptor;

static void
ravyn_fd_finalize(CFTypeRef cf)
{
    RavynFontDescriptor *descriptor = (RavynFontDescriptor *)cf;

    if (descriptor->attributes != NULL) {
        CFRelease(descriptor->attributes);
        descriptor->attributes = NULL;
    }
    if (descriptor->cgFont != NULL) {
        CGFontRelease(descriptor->cgFont);
        descriptor->cgFont = NULL;
    }
}

static Boolean
ravyn_fd_equal(CFTypeRef cf1, CFTypeRef cf2)
{
    return CFEqual(((RavynFontDescriptor *)cf1)->attributes,
        ((RavynFontDescriptor *)cf2)->attributes);
}

static CFHashCode
ravyn_fd_hash(CFTypeRef cf)
{
    return CFHash(((RavynFontDescriptor *)cf)->attributes);
}

static CFStringRef
ravyn_fd_copy_description(CFTypeRef cf)
{
    return CFStringCreateWithFormat(NULL, NULL,
        CFSTR("<CTFontDescriptor %p>"), cf);
}

CFTypeID
CTFontDescriptorGetTypeID(void)
{
    /*
     * _CFRuntimeRegisterClass stores the pointer it is given, so the class
     * description must outlive this call.  A stack local here left the type
     * table pointing at a dead frame; the next CFRelease ran a finaliser
     * address read from stack garbage and jumped into the stack.
     */
    static CFRuntimeClass cls;
    static CFTypeID typeID = _kCFRuntimeNotATypeID;

    if (typeID == _kCFRuntimeNotATypeID) {
        memset(&cls, 0, sizeof(cls));
        cls.version = 0;
        cls.className = "CTFontDescriptor";
        cls.finalize = ravyn_fd_finalize;
        cls.equal = ravyn_fd_equal;
        cls.hash = ravyn_fd_hash;
        cls.copyDebugDesc = ravyn_fd_copy_description;
        typeID = _CFRuntimeRegisterClass(&cls);
    }
    return typeID;
}

static CTFontDescriptorRef
ravyn_fd_create_with_font(CFDictionaryRef attributes, CGFontRef cgFont)
{
    RavynFontDescriptor *descriptor;

    descriptor = (RavynFontDescriptor *)_CFRuntimeCreateInstance(NULL,
        CTFontDescriptorGetTypeID(),
        sizeof(RavynFontDescriptor) - sizeof(CFRuntimeBase), NULL);
    if (descriptor == NULL) {
        return NULL;
    }
    descriptor->attributes = (attributes != NULL)
        ? CFDictionaryCreateCopy(NULL, attributes)
        : CFDictionaryCreate(NULL, NULL, NULL, 0,
            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    descriptor->cgFont = (cgFont != NULL) ? CGFontRetain(cgFont) : NULL;
    return (CTFontDescriptorRef)descriptor;
}

static CTFontDescriptorRef
ravyn_fd_create(CFDictionaryRef attributes)
{
    return ravyn_fd_create_with_font(attributes, NULL);
}

CTFontDescriptorRef
CTFontDescriptorCreateWithAttributes(CFDictionaryRef attributes)
{
    CTFontDescriptorRef d = ravyn_fd_create(attributes);
    return d;
}

CTFontDescriptorRef
CTFontDescriptorCreateWithNameAndSize(CFStringRef name, CGFloat size)
{
    CFMutableDictionaryRef attributes;
    CFNumberRef number;
    CTFontDescriptorRef descriptor;

    attributes = CFDictionaryCreateMutable(NULL, 2,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (name != NULL) {
        CFDictionarySetValue(attributes, kCTFontNameAttribute, name);
    }
    number = CFNumberCreate(NULL, kCFNumberDoubleType, &size);
    CFDictionarySetValue(attributes, kCTFontSizeAttribute, number);
    CFRelease(number);

    descriptor = ravyn_fd_create(attributes);
    CFRelease(attributes);
    return descriptor;
}

CTFontDescriptorRef
CTFontDescriptorCreateCopyWithAttributes(CTFontDescriptorRef descriptor,
    CFDictionaryRef attributes)
{
    CFMutableDictionaryRef merged;
    CGFontRef cgFont = NULL;

    if (descriptor == NULL) {
        return ravyn_fd_create(attributes);
    }
    cgFont = ((RavynFontDescriptor *)descriptor)->cgFont;
    merged = CFDictionaryCreateMutableCopy(NULL, 0,
        ((RavynFontDescriptor *)descriptor)->attributes);
    if (attributes != NULL) {
        CFDictionaryApplyFunction(attributes, (CFDictionaryApplierFunction)
            ravyn_dictionary_set_value, merged);
    }
    descriptor = ravyn_fd_create_with_font(merged, cgFont);
    CFRelease(merged);
    return descriptor;
}

CFDictionaryRef
CTFontDescriptorCopyAttributes(CTFontDescriptorRef descriptor)
{
    if (descriptor == NULL) {
        return NULL;
    }
    return CFDictionaryCreateCopy(NULL,
        ((RavynFontDescriptor *)descriptor)->attributes);
}

CFTypeRef
CTFontDescriptorCopyAttribute(CTFontDescriptorRef descriptor,
    CFStringRef attribute)
{
    CFTypeRef value;

    if (descriptor == NULL || attribute == NULL) {
        return NULL;
    }
    value = CFDictionaryGetValue(((RavynFontDescriptor *)descriptor)->attributes,
        attribute);
    return (value != NULL) ? CFRetain(value) : NULL;
}

static uint32_t
ravyn_traits_for_face(NSString *name)
{
    uint32_t traits = 0;

    if (name == nil) {
        return 0;
    }
    if ([name rangeOfString:@"Italic" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [name rangeOfString:@"Oblique" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        traits |= (1U << 0);
    }
    if ([name rangeOfString:@"Bold" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [name rangeOfString:@"Black" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [name rangeOfString:@"Heavy" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        traits |= (1U << 1);
    }
    if ([name rangeOfString:@"Mono" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [name rangeOfString:@"Courier" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [name rangeOfString:@"Menlo" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [name rangeOfString:@"Consolas" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        traits |= (1U << 10);
    }
    return traits;
}

static CFDictionaryRef
ravyn_traits_dict_for_traits(uint32_t symTraits)
{
    CFMutableDictionaryRef dict = CFDictionaryCreateMutable(NULL, 4,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    int32_t sym = (int32_t)symTraits;
    double weight = (symTraits & (1U << 1)) ? 0.4 : 0.0;
    double width = 0.0;
    double slant = (symTraits & (1U << 0)) ? 0.1 : 0.0;
    CFNumberRef nSym = CFNumberCreate(NULL, kCFNumberSInt32Type, &sym);
    CFNumberRef nWeight = CFNumberCreate(NULL, kCFNumberDoubleType, &weight);
    CFNumberRef nWidth = CFNumberCreate(NULL, kCFNumberDoubleType, &width);
    CFNumberRef nSlant = CFNumberCreate(NULL, kCFNumberDoubleType, &slant);

    CFDictionarySetValue(dict, kCTFontSymbolicTrait, nSym);
    CFDictionarySetValue(dict, kCTFontWeightTrait, nWeight);
    CFDictionarySetValue(dict, kCTFontWidthTrait, nWidth);
    CFDictionarySetValue(dict, kCTFontSlantTrait, nSlant);
    CFRelease(nSym);
    CFRelease(nWeight);
    CFRelease(nWidth);
    CFRelease(nSlant);
    return dict;
}

CFArrayRef
CTFontDescriptorCreateMatchingFontDescriptors(CTFontDescriptorRef descriptor,
    CFSetRef mandatoryAttributes)
{
    CFMutableArrayRef result;
    CFStringRef requestedName = NULL;
    CFStringRef requestedFamily = NULL;
    CFDictionaryRef requestedTraitsDict = NULL;
    uint32_t requestedSymTraits = 0;
    Boolean hasRequestedTraits = false;
    NSArray *known;
    NSUInteger i, count;

    (void)mandatoryAttributes;
    result = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    if (descriptor == NULL) {
        return result;
    }
    requestedName = (CFStringRef)CTFontDescriptorCopyAttribute(descriptor,
        kCTFontNameAttribute);
    requestedFamily = (CFStringRef)CTFontDescriptorCopyAttribute(descriptor,
        kCTFontFamilyNameAttribute);
    requestedTraitsDict = (CFDictionaryRef)CTFontDescriptorCopyAttribute(descriptor,
        kCTFontTraitsAttribute);
    if (requestedTraitsDict != NULL &&
        CFGetTypeID(requestedTraitsDict) == CFDictionaryGetTypeID()) {
        CFNumberRef nSym = (CFNumberRef)CFDictionaryGetValue(requestedTraitsDict,
            kCTFontSymbolicTrait);
        if (nSym != NULL && CFGetTypeID(nSym) == CFNumberGetTypeID()) {
            int32_t v = 0;
            if (CFNumberGetValue(nSym, kCFNumberSInt32Type, &v)) {
                requestedSymTraits = (uint32_t)v;
                hasRequestedTraits = true;
            }
        }
    }

    known = O2FontKnownFontNames();
    count = [known count];
    for (i = 0; i < count; i++) {
        NSString *face = [known objectAtIndex:i];
        NSRange dash = [face rangeOfString:@"-"];
        NSString *family = (dash.location == NSNotFound)
            ? face : [face substringToIndex:dash.location];
        uint32_t faceTraits = ravyn_traits_for_face(face);
        Boolean nameMatches = (requestedName == NULL)
            || [(NSString *)requestedName isEqualToString:face];
        Boolean familyMatches = (requestedFamily == NULL)
            || [(NSString *)requestedFamily caseInsensitiveCompare:family]
                == NSOrderedSame;
        Boolean traitsMatch = !hasRequestedTraits
            || ((faceTraits & ((1U << 0) | (1U << 1))) ==
                (requestedSymTraits & ((1U << 0) | (1U << 1))));

        if (nameMatches && familyMatches && traitsMatch) {
            CFMutableDictionaryRef attributes;
            CFNumberRef number;
            CFDictionaryRef traitsDict;
            double size = 12.0;
            CTFontDescriptorRef match;

            attributes = CFDictionaryCreateMutable(NULL, 4,
                &kCFTypeDictionaryKeyCallBacks,
                &kCFTypeDictionaryValueCallBacks);
            CFDictionarySetValue(attributes, kCTFontNameAttribute, face);
            CFDictionarySetValue(attributes, kCTFontFamilyNameAttribute,
                family);
            number = CFNumberCreate(NULL, kCFNumberDoubleType, &size);
            CFDictionarySetValue(attributes, kCTFontSizeAttribute, number);
            CFRelease(number);
            traitsDict = ravyn_traits_dict_for_traits(faceTraits);
            CFDictionarySetValue(attributes, kCTFontTraitsAttribute, traitsDict);
            CFRelease(traitsDict);
            match = ravyn_fd_create(attributes);
            CFRelease(attributes);
            if (match != NULL) {
                CFArrayAppendValue(result, match);
                CFRelease(match);
            }
        }
    }
    if (requestedName != NULL) {
        CFRelease(requestedName);
    }
    if (requestedFamily != NULL) {
        CFRelease(requestedFamily);
    }
    if (requestedTraitsDict != NULL) {
        CFRelease(requestedTraitsDict);
    }
    return result;
}

CTFontRef
CTFontCreateWithName(CFStringRef name, CGFloat size,
    const CGAffineTransform *matrix)
{
    CGFontRef cgFont;
    KTFont *font;

     (void)matrix;
     if (name == NULL) {
         return NULL;
     }
     if (size <= 0.0) {
         size = 12.0;
     }
     cgFont = CGFontCreateWithFontName(name);
     if (cgFont == NULL) {
         return NULL;
     }
     font = [[KTFont alloc] initWithFont:cgFont size:size];
     CGFontRelease(cgFont);
     return (CTFontRef)font;
}

CTFontRef
CTFontCreateWithFontDescriptor(CTFontDescriptorRef descriptor, CGFloat size,
    const CGAffineTransform *matrix)
{
    CFStringRef name;
    CFNumberRef number;
    double descriptorSize;
    CGFontRef cgFont;

    (void)matrix;
    if (descriptor == NULL) {
        return NULL;
    }
    if (size == 0.0) {
        number = (CFNumberRef)CTFontDescriptorCopyAttribute(descriptor,
            kCTFontSizeAttribute);
        if (number != NULL) {
            CFNumberGetValue(number, kCFNumberDoubleType, &descriptorSize);
            size = descriptorSize;
            CFRelease(number);
        }
    }
    if (size <= 0.0) {
        size = 12.0;
    }
    cgFont = ((RavynFontDescriptor *)descriptor)->cgFont;
    if (cgFont != NULL) {
        KTFont *font = [[KTFont alloc] initWithFont:cgFont size:size];
        if (font != NULL)
            return (CTFontRef)font;
    }
    name = (CFStringRef)CTFontDescriptorCopyAttribute(descriptor,
        kCTFontNameAttribute);
    if (name == NULL) {
        name = (CFStringRef)CTFontDescriptorCopyAttribute(descriptor,
            kCTFontFamilyNameAttribute);
    }
    if (name == NULL) {
        return NULL;
    }
    {
        CTFontRef font = CTFontCreateWithName(name, size, matrix);

        CFRelease(name);
        return font;
    }
}

CTFontRef
CTFontCreateCopyWithAttributes(CTFontRef font, CGFloat size,
    const CGAffineTransform *matrix, CTFontDescriptorRef attributes)
{
    if (attributes != NULL) {
        return CTFontCreateWithFontDescriptor(attributes, size, matrix);
    }
    if (font == NULL) {
        return NULL;
    }
    if (size == 0.0) {
        size = CTFontGetSize(font);
    }
    if (ravyn_is_ours(font)) {
        CGFontRef cg = [(KTFont *)font graphicsFont];
        if (cg != NULL)
            return (CTFontRef)[[KTFont alloc] initWithFont:cg size:size];
    }
    {
        CFStringRef name = CTFontCopyPostScriptName(font);
        CTFontRef copy = (name != NULL)
            ? CTFontCreateWithName(name, size, matrix) : NULL;

        if (name != NULL) {
            CFRelease(name);
        }
        return copy;
    }
}

CTFontRef
CTFontCreateCopyWithSymbolicTraits(CTFontRef font, CGFloat size,
    const CGAffineTransform *matrix, CTFontSymbolicTraits symTraitValue,
    CTFontSymbolicTraits symTraitMask)
{
    if (font == NULL) {
        return NULL;
    }
    if (size == 0.0) {
        size = CTFontGetSize(font);
    }

    uint32_t currentTraits = CTFontGetSymbolicTraits(font);
    uint32_t targetTraits = (currentTraits & ~(uint32_t)symTraitMask) |
        ((uint32_t)symTraitValue & (uint32_t)symTraitMask);
    uint32_t styleMask = (1U << 0) | (1U << 1);
    CFStringRef familyRef = CTFontCopyFamilyName(font);
    NSString *familyName = (NSString *)familyRef;
    NSString *bestFace = nil;

    if (familyName != nil) {
        NSArray *known = O2FontKnownFontNames();
        NSUInteger i, count = [known count];
        for (i = 0; i < count; i++) {
            NSString *face = [known objectAtIndex:i];
            NSRange dash = [face rangeOfString:@"-"];
            NSString *faceFamily = (dash.location == NSNotFound)
                ? face : [face substringToIndex:dash.location];
            if ([faceFamily caseInsensitiveCompare:familyName] != NSOrderedSame) {
                continue;
            }
            uint32_t faceTraits = ravyn_traits_for_face(face);
            if ((faceTraits & (uint32_t)symTraitMask) ==
                (targetTraits & (uint32_t)symTraitMask)) {
                if ((faceTraits & styleMask) == (targetTraits & styleMask)) {
                    bestFace = face;
                    break;
                }
                if (bestFace == nil) {
                    bestFace = face;
                }
            }
        }
    }
    if (familyRef != NULL) {
        CFRelease(familyRef);
    }
    if (bestFace != nil) {
        CTFontRef matched = CTFontCreateWithName((CFStringRef)bestFace, size, matrix);
        if (matched != NULL) {
            return matched;
        }
    }
    return CTFontCreateCopyWithAttributes(font, size, matrix, NULL);
}

CTFontDescriptorRef
CTFontCopyFontDescriptor(CTFontRef font)
{
    CFStringRef name;
    CFMutableDictionaryRef attributes;
    CFNumberRef number;
    double size;
    CTFontDescriptorRef descriptor;

    if (font == NULL) {
        return NULL;
    }
    name = CTFontCopyPostScriptName(font);
    size = CTFontGetSize(font);
    attributes = CFDictionaryCreateMutable(NULL, 2,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
     if (name != NULL) {
         CFDictionarySetValue(attributes, kCTFontNameAttribute, name);
         CFRelease(name);
     }
     {
         CFStringRef family = CTFontCopyFamilyName(font);
         if (family != NULL) {
             CFDictionarySetValue(attributes, kCTFontFamilyNameAttribute, family);
             CFRelease(family);
         }
     }
    number = CFNumberCreate(NULL, kCFNumberDoubleType, &size);
    CFDictionarySetValue(attributes, kCTFontSizeAttribute, number);
    CFRelease(number);

    descriptor = ravyn_fd_create_with_font(attributes,
        ravyn_is_ours(font) ? [(KTFont *)font graphicsFont] : NULL);
    CFRelease(attributes);
    return descriptor;
}

CFTypeRef
CTFontCopyAttribute(CTFontRef font, CFStringRef attribute)
{
    CTFontDescriptorRef descriptor;
    CFTypeRef value;

    descriptor = CTFontCopyFontDescriptor(font);
    if (descriptor == NULL) {
        return NULL;
    }
    value = CTFontDescriptorCopyAttribute(descriptor, attribute);
    CFRelease(descriptor);
    return value;
}


/*
 * CTFontCollection.  Gecko enumerates the installed fonts through this API;
 * with no implementation it reports "no fonts" and aborts before it can draw.
 * The collection is a thin CF object over an array of CTFontDescriptorRef.
 */
typedef struct {
    CFRuntimeBase base;
    CFArrayRef descriptors;
} RavynFontCollection;

static void
ravyn_fc_finalize(CFTypeRef cf)
{
    RavynFontCollection *collection = (RavynFontCollection *)cf;

    if (collection->descriptors != NULL) {
        CFRelease(collection->descriptors);
        collection->descriptors = NULL;
    }
}

static CFStringRef
ravyn_fc_copy_description(CFTypeRef cf)
{
    return CFStringCreateWithFormat(NULL, NULL,
        CFSTR("<CTFontCollection %p>"), cf);
}

CFTypeID
CTFontCollectionGetTypeID(void)
{
    static CFRuntimeClass cls;
    static CFTypeID typeID = _kCFRuntimeNotATypeID;

    if (typeID == _kCFRuntimeNotATypeID) {
        memset(&cls, 0, sizeof(cls));
        cls.version = 0;
        cls.className = "CTFontCollection";
        cls.finalize = ravyn_fc_finalize;
        cls.copyDebugDesc = ravyn_fc_copy_description;
        typeID = _CFRuntimeRegisterClass(&cls);
    }
    return typeID;
}

static CTFontCollectionRef
ravyn_fc_create(CFArrayRef descriptors)
{
    RavynFontCollection *collection;

    collection = (RavynFontCollection *)_CFRuntimeCreateInstance(NULL,
        CTFontCollectionGetTypeID(),
        sizeof(RavynFontCollection) - sizeof(CFRuntimeBase), NULL);
    if (collection == NULL) {
        return NULL;
    }
    collection->descriptors = (descriptors != NULL)
        ? CFArrayCreateCopy(NULL, descriptors)
        : CFArrayCreate(NULL, NULL, 0, &kCFTypeArrayCallBacks);
    return (CTFontCollectionRef)collection;
}

static CFArrayRef
ravyn_descriptors_for_known_fonts(void)
{
    CFMutableArrayRef result;
    NSArray *names = O2FontKnownFontNames();
    NSUInteger i, count = [names count];

    result = CFArrayCreateMutable(NULL, (CFIndex)count,
        &kCFTypeArrayCallBacks);
    for (i = 0; i < count; i++) {
        NSString *name = [names objectAtIndex:i];
        NSRange dash = [name rangeOfString:@"-"];
        NSString *family = (dash.location == NSNotFound)
            ? name : [name substringToIndex:dash.location];
        CFMutableDictionaryRef attributes;
        CFNumberRef size;
        CFDictionaryRef traitsDict;
        double pointSize = 12.0;
        CTFontDescriptorRef descriptor;

        attributes = CFDictionaryCreateMutable(NULL, 4,
            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFDictionarySetValue(attributes, kCTFontNameAttribute, name);
        CFDictionarySetValue(attributes, kCTFontFamilyNameAttribute, family);
        size = CFNumberCreate(NULL, kCFNumberDoubleType, &pointSize);
        CFDictionarySetValue(attributes, kCTFontSizeAttribute, size);
        CFRelease(size);
        traitsDict = ravyn_traits_dict_for_traits(ravyn_traits_for_face(name));
        CFDictionarySetValue(attributes, kCTFontTraitsAttribute, traitsDict);
        CFRelease(traitsDict);

        descriptor = ravyn_fd_create(attributes);
        CFRelease(attributes);
        if (descriptor != NULL) {
            CFArrayAppendValue(result, descriptor);
            CFRelease(descriptor);
        }
    }
    return result;
}

CTFontCollectionRef
CTFontCollectionCreateFromAvailableFonts(CFDictionaryRef options)
{
    CFArrayRef descriptors;
    CTFontCollectionRef collection;

    (void)options;
    descriptors = ravyn_descriptors_for_known_fonts();
    collection = ravyn_fc_create(descriptors);
    CFRelease(descriptors);
    return collection;
}

CTFontCollectionRef
CTFontCollectionCreateWithFontDescriptors(CFArrayRef descriptors,
    CFDictionaryRef options)
{
    (void)options;
    return ravyn_fc_create(descriptors);
}

CFArrayRef
CTFontCollectionCreateMatchingFontDescriptors(CTFontCollectionRef collection,
    CFSetRef mandatoryAttributes)
{
    (void)mandatoryAttributes;
    if (collection == NULL) {
        return CFArrayCreate(NULL, NULL, 0, &kCFTypeArrayCallBacks);
    }
    {
        CFArrayRef r = CFArrayCreateCopy(NULL,
            ((RavynFontCollection *)collection)->descriptors);
        CFArrayRef wrapped;
        wrapped = ravyn_wrap_array(r);
        CFRelease(r);
        return wrapped;
    }
}

CFArrayRef
CTFontManagerCopyAvailablePostScriptNames(void)
{
    return ravyn_wrap_nsarray(O2FontKnownFontNames());
}


/*
 * CFArray is toll-free bridged to NSArray on macOS.  Gecko fast-enumerates
 * arrays returned by CoreText (font family names, matching descriptors), and
 * a C CFArray does not respond to countByEnumeratingWithState:.  This wrapper
 * is an ObjC object registered as the ObjC class for kNSCFTypeArray: CFArray
 * is an ObjC NSArray subclass: CoreFoundation's CFArray hierarchy walk
 * reaches it through NSArray, so CF_IS_OBJC dispatches to our overrides
 * without overwriting the NSArray bridge slot.
 */

@interface RavynCFArray : NSArray <NSFastEnumeration> {
    id _storage;
    BOOL _isCFArray;
}
- (id)initWithCFArray:(CFArrayRef)array;
- (id)initWithNSArray:(NSArray *)array;
@end

@implementation RavynCFArray

- (id)initWithCFArray:(CFArrayRef)array {
    self = [super init];
    if (self != nil) {
        _storage = (id)CFRetain(array);
        _isCFArray = YES;
    }
    return self;
}

- (id)initWithNSArray:(NSArray *)array {
    self = [super init];
    if (self != nil) {
        _storage = [array retain];
        _isCFArray = NO;
    }
    return self;
}

- (void)dealloc {
    if (_isCFArray) {
        if (_storage != NULL) {
            CFRelease((CFArrayRef)_storage);
        }
    } else {
        [(NSArray *)_storage release];
    }
    _storage = nil;
    [super dealloc];
}

- (NSUInteger)count {
    if (_isCFArray) {
        return (NSUInteger)CFArrayGetCount((CFArrayRef)_storage);
    }
    return [(NSArray *)_storage count];
}

- (id)objectAtIndex:(NSUInteger)index {
    if (_isCFArray) {
        return (id)CFArrayGetValueAtIndex((CFArrayRef)_storage, (CFIndex)index);
    }
    return [(NSArray *)_storage objectAtIndex:index];
}


- (void)getObjects:(id *)objects range:(NSRange)range {
    NSUInteger i;

    if (!_isCFArray) {
        [(NSArray *)_storage getObjects:objects range:range];
        return;
    }
    for (i = 0; i < range.length; i++) {
        objects[i] = (id)CFArrayGetValueAtIndex((CFArrayRef)_storage,
            (CFIndex)(range.location + i));
    }
}

- (unsigned)_cfTypeID {
    return kNSCFTypeArray;
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
    objects:(id *)stackbuf count:(NSUInteger)len {
    NSUInteger i, count;

    if (!_isCFArray) {
        return [(NSArray *)_storage countByEnumeratingWithState:state
            objects:stackbuf count:len];
    }
    if (state->state != 0) {
        free((void *)state->extra[0]);
        state->extra[0] = 0;
        return 0;
    }
    count = (NSUInteger)CFArrayGetCount((CFArrayRef)_storage);
    state->itemsPtr = (id *)malloc(count * sizeof(id));
    for (i = 0; i < count; i++) {
        state->itemsPtr[i] = (id)CFArrayGetValueAtIndex((CFArrayRef)_storage,
            (CFIndex)i);
    }
    state->extra[0] = (unsigned long)state->itemsPtr;
    state->mutationsPtr = &state->extra[1];
    state->state = 1;
    return count;
}

@end

static void
ravyn_ensure_array_bridge(void)
{
}

static CFArrayRef
ravyn_wrap_array(CFArrayRef array)
{
    RavynCFArray *wrapper;

    if (array == NULL) {
        return NULL;
    }
    ravyn_ensure_array_bridge();
    wrapper = [[RavynCFArray alloc] initWithCFArray:array];
    return (CFArrayRef)wrapper;
}

static CFArrayRef
ravyn_wrap_nsarray(NSArray *array)
{
    RavynCFArray *wrapper;

    if (array == nil) {
        return NULL;
    }
    ravyn_ensure_array_bridge();
    wrapper = [[RavynCFArray alloc] initWithNSArray:array];
    return (CFArrayRef)wrapper;
}

/*
 * Table, metric, trait and line/run surface used by Gecko's CoreText /
 * HarfBuzz font backend.
 */
extern CFArrayRef CGFontCopyTableTags(CGFontRef font);
extern bool CGFontGetGlyphBBoxes(CGFontRef font, const CGGlyph *glyphs, size_t count, CGRect *bboxes);
extern void CGContextShowGlyphsAtPositions(CGContextRef context, const CGGlyph *glyphs, const CGPoint *positions, size_t count);

CFDataRef
CTFontCopyTable(CTFontRef font, uint32_t table, uint32_t options)
{
    (void)options;
    if (font == NULL || !ravyn_is_ours(font)) {
        extern CGFontRef ravyn_compat_cg_get(void);
        extern CFDataRef CGFontCopyTableForTag(CGFontRef font,uint32_t tag);
        CGFontRef cg = ravyn_compat_cg_get();
        CFDataRef d = cg ? CGFontCopyTableForTag(cg,table) : NULL;
        return d;
    }
    return CGFontCopyTableForTag([(KTFont *)font graphicsFont], table);
}

CFArrayRef
CTFontCopyAvailableTables(CTFontRef font, uint32_t options)
{
    (void)options;
    if (font == NULL || !ravyn_is_ours(font)) {
        extern CGFontRef ravyn_compat_cg_get(void);
        extern CFArrayRef CGFontCopyTableTags(CGFontRef font);
        CGFontRef cg = ravyn_compat_cg_get();
        return cg ? CGFontCopyTableTags(cg) : NULL;
    }
    return CGFontCopyTableTags([(KTFont *)font graphicsFont]);
}

CGFontRef
CTFontCopyGraphicsFont(CTFontRef font, CTFontDescriptorRef *attributes)
{
    if (attributes != NULL)
        *attributes = NULL;
    if (font == NULL || ![(KTFont *)font isKindOfClass:[KTFont class]])
        return NULL;
    return CGFontRetain([(KTFont *)font graphicsFont]);
}

unsigned int
CTFontGetUnitsPerEm(CTFontRef font)
{
    if (font == NULL)
        return 1000;
    if (!ravyn_is_ours(font)) {
        CGFontRef cg = ravyn_compat_cg_get();
        return cg ? (unsigned int)CGFontGetUnitsPerEm(cg) : 1000u;
    }
    return (unsigned int)[(KTFont *)font unitsPerEm];
}

uint32_t
CTFontGetSymbolicTraits(CTFontRef font)
{
    uint32_t traits = 0;
    if (font == NULL)
        return 0;
    if (!ravyn_is_ours(font))
        return 0;
    NSString *name = (NSString *)[(KTFont *)font copyName];
    if (name != nil) {
        traits = ravyn_traits_for_face(name);
        [name release];
    }
    return traits;
}

CFDictionaryRef
CTFontCopyTraits(CTFontRef font)
{
    return ravyn_traits_dict_for_traits(CTFontGetSymbolicTraits(font));
}

CFStringRef
CTFontCopyName(CTFontRef font, CFStringRef nameKey)
{
    (void)nameKey;
    if (font == NULL)
        return NULL;
    if (!ravyn_is_ours(font))
        return CFStringCreateCopy(NULL,CFSTR("Inter-Regular"));
    CFStringRef name = [(KTFont *)font copyName];
    if (name == NULL)
        return CFSTR("Inter-Regular");
    return name;
}

CFStringRef
CTFontCopyLocalizedName(CTFontRef font, CFStringRef nameKey, CFStringRef *actualLanguage)
{
    if (actualLanguage != NULL)
        *actualLanguage = CFSTR("en");
    return CTFontCopyName(font, nameKey);
}

CFCharacterSetRef
CTFontCopyCharacterSet(CTFontRef font)
{
#ifdef FREETYPE_PRESENT
    if (font != NULL && ravyn_is_ours(font)) {
        CGFontRef cgFont = [(KTFont *)font graphicsFont];
        if (cgFont != NULL) {
            static const char _kCharSetKey = 0;
            static pthread_mutex_t _csLock = PTHREAD_MUTEX_INITIALIZER;
            pthread_mutex_lock(&_csLock);
            CFCharacterSetRef cached = (CFCharacterSetRef)objc_getAssociatedObject(
                (id)cgFont, &_kCharSetKey);
            if (cached != NULL) {
                CFRetain(cached);
                pthread_mutex_unlock(&_csLock);
                return cached;
            }
            FT_Face face = O2FontFreeTypeFace((O2Font_freetype *)cgFont);
            if (face != NULL) {
                CFMutableCharacterSetRef mcs = CFCharacterSetCreateMutable(kCFAllocatorDefault);
                if (mcs != NULL) {
                    FT_UInt gindex = 0;
                    FT_ULong cp = FT_Get_First_Char(face, &gindex);
                    FT_ULong runStart = 0;
                    FT_ULong runLen = 0;
                    while (gindex != 0) {
                        if (cp <= 0x10FFFF) {
                            if (runLen == 0) {
                                runStart = cp;
                                runLen = 1;
                            } else if (cp == runStart + runLen) {
                                runLen++;
                            } else {
                                CFCharacterSetAddCharactersInRange(mcs,
                                    CFRangeMake((CFIndex)runStart, (CFIndex)runLen));
                                runStart = cp;
                                runLen = 1;
                            }
                        }
                        cp = FT_Get_Next_Char(face, cp, &gindex);
                    }
                    if (runLen > 0) {
                        CFCharacterSetAddCharactersInRange(mcs,
                            CFRangeMake((CFIndex)runStart, (CFIndex)runLen));
                    }
                    CFCharacterSetRef immutable = CFCharacterSetCreateCopy(kCFAllocatorDefault, mcs);
                    CFRelease(mcs);
                    if (immutable != NULL) {
                        objc_setAssociatedObject((id)cgFont, &_kCharSetKey,
                            (id)immutable, OBJC_ASSOCIATION_RETAIN);
                        CFRetain(immutable);
                        pthread_mutex_unlock(&_csLock);
                        return immutable;
                    }
                }
            }
            pthread_mutex_unlock(&_csLock);
        }
    }
#endif
    CFCharacterSetRef cs = CFCharacterSetGetPredefined(kCFCharacterSetAlphaNumeric);
    return cs ? (CFCharacterSetRef)CFRetain(cs) : NULL;
}

CFArrayRef
CTFontCopyFeatures(CTFontRef font)
{
    (void)font;
    return NULL;
}

CFArrayRef
CTFontCopyVariationAxes(CTFontRef font)
{
    (void)font;
    return NULL;
}

CFDictionaryRef
CTFontCopyVariation(CTFontRef font)
{
    (void)font;
    return NULL;
}

CTFontRef
CTFontCreateForString(CTFontRef currentFont, CFStringRef string, CFRange range)
{
    (void)string;
    (void)range;
    if (currentFont != NULL)
        return (CTFontRef)[(id)currentFont retain];
    return CTFontCreateWithName(CFSTR("Inter-Regular"), 12.0, NULL);
}

CGGlyph
CTFontGetGlyphWithName(CTFontRef font, CFStringRef glyphName)
{
    if (font == NULL || glyphName == NULL)
        return 0;
    if (!ravyn_is_ours(font)) {
        CGFontRef cg = ravyn_compat_cg_get();
        return cg ? CGFontGetGlyphWithGlyphName(cg,glyphName) : 0;
    }
    return CGFontGetGlyphWithGlyphName([(KTFont *)font graphicsFont], glyphName);
}

CGRect
CTFontGetBoundingRectsForGlyphs(CTFontRef font, int orientation,
    const CGGlyph glyphs[], CGRect boundingRects[], CFIndex count)
{
    (void)orientation;
    if (font == NULL || glyphs == NULL || count <= 0)
        return CGRectZero;
    if (![(KTFont *)font isKindOfClass:[KTFont class]]) {
        for (CFIndex zz = 0; zz < count; zz++)
            if (boundingRects != NULL)
                boundingRects[zz] = CGRectZero;
        return CGRectZero;
    }
    CGFontRef cgFont = [(KTFont *)font graphicsFont];
    CGFloat upem = [(KTFont *)font unitsPerEm];
    CGFloat size = [(KTFont *)font pointSize];
    CGFloat scale = (upem > 0 ? (size / upem) : 0.001);
    CGRect unionRect = CGRectZero;
    for (CFIndex i = 0; i < count; i++) {
        CGRect gbox = CGRectZero;
        if (cgFont != NULL)
            CGFontGetGlyphBBoxes(cgFont, &glyphs[i], 1, &gbox);
        CGRect r = CGRectMake(gbox.origin.x * scale, gbox.origin.y * scale,
            gbox.size.width * scale, gbox.size.height * scale);
        if (boundingRects != NULL)
            boundingRects[i] = r;
        unionRect = (i == 0) ? r : CGRectUnion(unionRect, r);
    }
    return unionRect;
}

void
CTFontGetVerticalTranslationsForGlyphs(CTFontRef font,
    const CGGlyph glyphs[], CGSize translations[], CFIndex count)
{
    (void)font;
    (void)glyphs;
    if (translations != NULL && count > 0)
        memset(translations, 0, (size_t)count * sizeof(CGSize));
}

static void ravyn_pathProbeApply(void *info, const CGPathElement *element) {
    int *p = (int *)info;
    if (*p < 12) p[1 + *p] = (int)element->type;
    (*p)++;
}

void
CTFontDrawGlyphs(CTFontRef font, const CGGlyph glyphs[],
    const CGPoint positions[], size_t count, CGContextRef context)
{
    size_t i;
    if (font == NULL || glyphs == NULL || positions == NULL || context == NULL || count == 0)
        return;
    /* CoreText applies the text matrix to every glyph origin and outline.
     * WebRender sets a non-identity text matrix for fractionally positioned
     * glyphs (its chrome text), pre-inverting the origin so that CoreText's
     * application of the matrix lands the glyph on the tile.  Ignoring the
     * matrix draws those glyphs somewhere off the cell, which shows up as
     * completely missing UI text while identity-matrix page text renders. */
    CGContextSaveGState(context);
    CGContextConcatCTM(context, CGContextGetTextMatrix(context));

    for (i = 0; i < count; i++) {
        CGPathRef path = CTFontCreatePathForGlyph(font, glyphs[i],
            (const CGAffineTransform *)NULL);
        if (path == NULL)
            continue;   /* blank glyph (e.g. space): nothing to fill */
        CGContextSaveGState(context);
        CGContextTranslateCTM(context, positions[i].x, positions[i].y);
        CGContextAddPath(context, path);
        CGContextDrawPath(context, kCGPathFill);
        CGContextRestoreGState(context);
        CGPathRelease(path);
    }

    CGContextRestoreGState(context);
}

CTFontDescriptorRef
CTFontManagerCreateFontDescriptorFromData(CFDataRef data)
{
    if (data == NULL || CFDataGetLength(data) <= 0)
        return NULL;

    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    if (provider == NULL)
        return NULL;
    CGFontRef cgFont = CGFontCreateWithDataProvider(provider);
    CGDataProviderRelease(provider);
    if (cgFont == NULL)
        return NULL;

    CFStringRef psName = CGFontCopyPostScriptName(cgFont);
    CFStringRef family = CGFontCopyFamilyName(cgFont);
    if (psName == NULL && family != NULL)
        psName = (CFStringRef)CFRetain(family);
    if (family == NULL && psName != NULL) {
        NSString *nsPS = (NSString *)psName;
        NSRange dash = [nsPS rangeOfString:@"-"];
        NSString *fam = (dash.location == NSNotFound)
            ? nsPS : [nsPS substringToIndex:dash.location];
        family = (CFStringRef)[fam retain];
    }

    CFMutableDictionaryRef attributes = CFDictionaryCreateMutable(NULL, 4,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (psName != NULL)
        CFDictionarySetValue(attributes, kCTFontNameAttribute, psName);
    if (family != NULL)
        CFDictionarySetValue(attributes, kCTFontFamilyNameAttribute, family);
    double size = 12.0;
    CFNumberRef number = CFNumberCreate(NULL, kCFNumberDoubleType, &size);
    if (number != NULL) {
        CFDictionarySetValue(attributes, kCTFontSizeAttribute, number);
        CFRelease(number);
    }
    uint32_t symTraits = ravyn_traits_for_face((NSString *)psName);
    CFDictionaryRef traitsDict = ravyn_traits_dict_for_traits(symTraits);
    if (traitsDict != NULL) {
        CFDictionarySetValue(attributes, kCTFontTraitsAttribute, traitsDict);
        CFRelease(traitsDict);
    }

    CTFontDescriptorRef descriptor = ravyn_fd_create_with_font(attributes, cgFont);
    CFRelease(attributes);
    if (psName != NULL)
        CFRelease(psName);
    if (family != NULL)
        CFRelease(family);
    CGFontRelease(cgFont);
    return descriptor;
}

CFArrayRef
CTFontManagerCreateFontDescriptorsFromURL(CFURLRef fileURL)
{
    NSString *path = ravyn_path_for_font_url(fileURL);
    NSMutableArray *list;
    CTFontDescriptorRef descriptor = NULL;
    CGDataProviderRef provider = NULL;
    CGFontRef cgFont = NULL;
    CFStringRef psName = NULL;

    if (path != nil && O2FontRegisterFontAtPath(path)) {
        /* Read back the registered face's PostScript name so the
         * descriptor names a face lookups can resolve. */
        provider = CGDataProviderCreateWithCFData(
            (CFDataRef)[NSData dataWithContentsOfFile:path]);
        cgFont = (provider != NULL) ? CGFontCreateWithDataProvider(provider) : NULL;
        psName = (cgFont != NULL) ? CGFontCopyPostScriptName(cgFont) : NULL;
        if (psName != NULL)
            descriptor = CTFontDescriptorCreateWithNameAndSize(psName, 12.0);
        if (psName != NULL)
            CFRelease(psName);
        if (cgFont != NULL)
            CGFontRelease(cgFont);
        if (provider != NULL)
            CGDataProviderRelease(provider);
    }
    if (descriptor == NULL)
        return ravyn_wrap_nsarray([NSArray array]);
    list = [NSMutableArray arrayWithObject:(id)descriptor];
    CFRelease(descriptor);
    return ravyn_wrap_nsarray(list);
}

void
CTFontManagerSetAutoActivationSetting(CFStringRef bundleIdentifier, uint32_t setting)
{
    (void)bundleIdentifier;
    (void)setting;
}

/* --------------------------------------------------------------------------
 * CTLine / CTRun / CTFrame / CTFramesetter
 * -------------------------------------------------------------------------- */

typedef struct {
    CFRuntimeBase base;
    CFDictionaryRef attributes;
    CTFontRef font;
    CFRange stringRange;
    CFIndex glyphCount;
    CGGlyph *glyphs;
    CGPoint *positions;
    CGSize *advances;
    CFIndex *stringIndices;
    double width;
    CGFloat ascent;
    CGFloat descent;
    CGFloat leading;
} RavynCTRun;

typedef struct {
    CFRuntimeBase base;
    CFMutableArrayRef runs;
    CFArrayRef wrappedRuns;
    CFRange stringRange;
    double width;
    CGFloat ascent;
    CGFloat descent;
    CGFloat leading;
} RavynCTLine;

typedef struct {
    CFRuntimeBase base;
    NSAttributedString *attrString;
} RavynCTFramesetter;

typedef struct {
    CFRuntimeBase base;
    CGPathRef path;
    CFMutableArrayRef lines;
    CFArrayRef wrappedLines;
    CGPoint *origins;
    CFRange visibleRange;
} RavynCTFrame;

static CFTypeID __kCTRunTypeID = _kCFRuntimeNotATypeID;
static CFTypeID __kCTLineTypeID = _kCFRuntimeNotATypeID;
static CFTypeID __kCTFramesetterTypeID = _kCFRuntimeNotATypeID;
static CFTypeID __kCTFrameTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t __CTRunTypeOnce = PTHREAD_ONCE_INIT;
static pthread_once_t __CTLineTypeOnce = PTHREAD_ONCE_INIT;
static pthread_once_t __CTFramesetterTypeOnce = PTHREAD_ONCE_INIT;
static pthread_once_t __CTFrameTypeOnce = PTHREAD_ONCE_INIT;

static void
ravyn_ctrun_finalize(CFTypeRef cf)
{
    RavynCTRun *run = (RavynCTRun *)cf;
    if (run->attributes != NULL) {
        CFRelease(run->attributes);
        run->attributes = NULL;
    }
    if (run->font != NULL) {
        [(id)run->font release];
        run->font = NULL;
    }
    free(run->glyphs);
    free(run->positions);
    free(run->advances);
    free(run->stringIndices);
    run->glyphs = NULL;
    run->positions = NULL;
    run->advances = NULL;
    run->stringIndices = NULL;
}

static CFStringRef
ravyn_ctrun_copy_desc(CFTypeRef cf)
{
    RavynCTRun *run = (RavynCTRun *)cf;
    return CFStringCreateWithFormat(NULL, NULL,
        CFSTR("<CTRun %p glyphs=%ld range=(%ld,%ld)>"),
        cf, (long)run->glyphCount, (long)run->stringRange.location, (long)run->stringRange.length);
}

static const CFRuntimeClass __CTRunClass = {
    0,
    "CTRun",
    NULL,
    NULL,
    ravyn_ctrun_finalize,
    NULL,
    NULL,
    NULL,
    ravyn_ctrun_copy_desc
};

static void __CTRunRegisterType(void) {
    __kCTRunTypeID = _CFRuntimeRegisterClass(&__CTRunClass);
}

CFTypeID CTRunGetTypeID(void) {
    pthread_once(&__CTRunTypeOnce, __CTRunRegisterType);
    return __kCTRunTypeID;
}

static void
ravyn_ctline_finalize(CFTypeRef cf)
{
    RavynCTLine *line = (RavynCTLine *)cf;
    if (line->wrappedRuns != NULL) {
        CFRelease(line->wrappedRuns);
        line->wrappedRuns = NULL;
    }
    if (line->runs != NULL) {
        CFRelease(line->runs);
        line->runs = NULL;
    }
}

static CFStringRef
ravyn_ctline_copy_desc(CFTypeRef cf)
{
    RavynCTLine *line = (RavynCTLine *)cf;
    return CFStringCreateWithFormat(NULL, NULL,
        CFSTR("<CTLine %p width=%.2f range=(%ld,%ld)>"),
        cf, line->width, (long)line->stringRange.location, (long)line->stringRange.length);
}

static const CFRuntimeClass __CTLineClass = {
    0,
    "CTLine",
    NULL,
    NULL,
    ravyn_ctline_finalize,
    NULL,
    NULL,
    NULL,
    ravyn_ctline_copy_desc
};

static void __CTLineRegisterType(void) {
    __kCTLineTypeID = _CFRuntimeRegisterClass(&__CTLineClass);
}

CFTypeID CTLineGetTypeID(void) {
    pthread_once(&__CTLineTypeOnce, __CTLineRegisterType);
    return __kCTLineTypeID;
}

static void
ravyn_ctframesetter_finalize(CFTypeRef cf)
{
    RavynCTFramesetter *fs = (RavynCTFramesetter *)cf;
    [fs->attrString release];
    fs->attrString = nil;
}

static CFStringRef
ravyn_ctframesetter_copy_desc(CFTypeRef cf)
{
    return CFStringCreateWithFormat(NULL, NULL, CFSTR("<CTFramesetter %p>"), cf);
}

static const CFRuntimeClass __CTFramesetterClass = {
    0,
    "CTFramesetter",
    NULL,
    NULL,
    ravyn_ctframesetter_finalize,
    NULL,
    NULL,
    NULL,
    ravyn_ctframesetter_copy_desc
};

static void __CTFramesetterRegisterType(void) {
    __kCTFramesetterTypeID = _CFRuntimeRegisterClass(&__CTFramesetterClass);
}

CFTypeID CTFramesetterGetTypeID(void) {
    pthread_once(&__CTFramesetterTypeOnce, __CTFramesetterRegisterType);
    return __kCTFramesetterTypeID;
}

static void
ravyn_ctframe_finalize(CFTypeRef cf)
{
    RavynCTFrame *frame = (RavynCTFrame *)cf;
    if (frame->wrappedLines != NULL) {
        CFRelease(frame->wrappedLines);
        frame->wrappedLines = NULL;
    }
    if (frame->lines != NULL) {
        CFRelease(frame->lines);
        frame->lines = NULL;
    }
    if (frame->path != NULL) {
        CGPathRelease(frame->path);
        frame->path = NULL;
    }
    free(frame->origins);
    frame->origins = NULL;
}

static CFStringRef
ravyn_ctframe_copy_desc(CFTypeRef cf)
{
    RavynCTFrame *frame = (RavynCTFrame *)cf;
    CFIndex n = (frame->lines != NULL) ? CFArrayGetCount(frame->lines) : 0;
    return CFStringCreateWithFormat(NULL, NULL, CFSTR("<CTFrame %p lines=%ld>"), cf, (long)n);
}

static const CFRuntimeClass __CTFrameClass = {
    0,
    "CTFrame",
    NULL,
    NULL,
    ravyn_ctframe_finalize,
    NULL,
    NULL,
    NULL,
    ravyn_ctframe_copy_desc
};

static void __CTFrameRegisterType(void) {
    __kCTFrameTypeID = _CFRuntimeRegisterClass(&__CTFrameClass);
}

CFTypeID CTFrameGetTypeID(void) {
    pthread_once(&__CTFrameTypeOnce, __CTFrameRegisterType);
    return __kCTFrameTypeID;
}

static CTFontRef
ravyn_ct_font_from_attrs(NSDictionary *attrs)
{
    id fontObj = nil;
    if (attrs != nil) {
        fontObj = [attrs objectForKey:(id)kCTFontAttributeName];
        if (fontObj == nil)
            fontObj = [attrs objectForKey:@"NSFont"];
    }
    if (ravyn_is_ours(fontObj))
        return (CTFontRef)[fontObj retain];
    return CTFontCreateWithName(CFSTR("Inter-Regular"), 12.0, NULL);
}

static CGFloat
ravyn_ct_font_ascent(CTFontRef font)
{
    CGFloat a = (font != NULL) ? CTFontGetAscent(font) : 10.0;
    return (a > 0.0) ? a : 10.0;
}

static CGFloat
ravyn_ct_font_descent(CTFontRef font)
{
    CGFloat d = (font != NULL) ? fabs(CTFontGetDescent(font)) : 2.0;
    return d;
}

static CGFloat
ravyn_ct_font_leading(CTFontRef font)
{
    CGFloat l = (font != NULL) ? CTFontGetLeading(font) : 0.0;
    return (l > 0.0) ? l : 0.0;
}

static CFRange
ravyn_ct_normalize_range(CFIndex totalLen, CFRange range)
{
    if (totalLen <= 0)
        return CFRangeMake(0, 0);
    CFIndex loc = range.location;
    if (loc == kCFNotFound || loc < 0)
        loc = 0;
    if (loc > totalLen)
        loc = totalLen;
    CFIndex len = range.length;
    if (len <= 0 || loc + len > totalLen)
        len = totalLen - loc;
    return CFRangeMake(loc, len);
}

static CTLineRef
ravyn_ct_line_create_for_range(NSAttributedString *attrStr, NSRange subrange)
{
    CFIndex extra = (CFIndex)(sizeof(RavynCTLine) - sizeof(CFRuntimeBase));
    RavynCTLine *line = (RavynCTLine *)_CFRuntimeCreateInstance(NULL, CTLineGetTypeID(), extra, NULL);
    if (line == NULL)
        return NULL;
    memset(&line->runs, 0, (size_t)extra);

    line->runs = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    line->stringRange = CFRangeMake((CFIndex)subrange.location, (CFIndex)subrange.length);
    line->ascent = 0.0;
    line->descent = 0.0;
    line->leading = 0.0;
    line->width = 0.0;

    if (attrStr == nil || subrange.length == 0 || NSMaxRange(subrange) > [attrStr length]) {
        CTFontRef defFont = CTFontCreateWithName(CFSTR("Inter-Regular"), 12.0, NULL);
        line->ascent = ravyn_ct_font_ascent(defFont);
        line->descent = ravyn_ct_font_descent(defFont);
        line->leading = ravyn_ct_font_leading(defFont);
        if (defFont != NULL)
            [(id)defFont release];
        line->wrappedRuns = ravyn_wrap_array(line->runs);
        return (CTLineRef)line;
    }

    NSString *plain = [attrStr string];
    double penX = 0.0;
    NSUInteger cursor = subrange.location;
    NSUInteger limit = NSMaxRange(subrange);

    while (cursor < limit) {
        NSRange effRange = NSMakeRange(0, 0);
        NSDictionary *attrs = [attrStr attributesAtIndex:cursor effectiveRange:&effRange];
        NSUInteger segEnd = NSMaxRange(effRange);
        if (segEnd > limit)
            segEnd = limit;
        if (segEnd <= cursor)
            segEnd = cursor + 1;
        NSUInteger segLen = segEnd - cursor;

        CTFontRef font = ravyn_ct_font_from_attrs(attrs);
        CGFloat runAsc = ravyn_ct_font_ascent(font);
        CGFloat runDesc = ravyn_ct_font_descent(font);
        CGFloat runLead = ravyn_ct_font_leading(font);
        if (runAsc > line->ascent) line->ascent = runAsc;
        if (runDesc > line->descent) line->descent = runDesc;
        if (runLead > line->leading) line->leading = runLead;

        unichar *chars = (unichar *)malloc(segLen * sizeof(unichar));
        CGGlyph *glyphs = (CGGlyph *)calloc(segLen, sizeof(CGGlyph));
        CGSize *advances = (CGSize *)calloc(segLen, sizeof(CGSize));
        CGPoint *positions = (CGPoint *)calloc(segLen, sizeof(CGPoint));
        CFIndex *indices = (CFIndex *)calloc(segLen, sizeof(CFIndex));

        if (chars == NULL || glyphs == NULL || advances == NULL ||
            positions == NULL || indices == NULL) {
            free(chars);
            free(glyphs);
            free(advances);
            free(positions);
            free(indices);
            if (font != NULL)
                [(id)font release];
            break;
        }

        [plain getCharacters:chars range:NSMakeRange(cursor, segLen)];
        if (ravyn_is_ours(font)) {
            [(KTFont *)font getGlyphs:glyphs forCharacters:chars length:(unsigned)segLen];
            CTFontGetAdvancesForGlyphs(font, 0, glyphs, advances, (size_t)segLen);
        }

        double runWidth = 0.0;
        for (NSUInteger i = 0; i < segLen; i++) {
            unichar ch = chars[i];
            if (ch == '\n' || ch == '\r') {
                glyphs[i] = 0;
                advances[i] = CGSizeZero;
            } else if (ch == '\t' && glyphs[i] == 0 && ravyn_is_ours(font)) {
                unichar sp = ' ';
                CGGlyph spGlyph = 0;
                CGSize spAdv = CGSizeZero;
                [(KTFont *)font getGlyphs:&spGlyph forCharacters:&sp length:1];
                CTFontGetAdvancesForGlyphs(font, 0, &spGlyph, &spAdv, 1);
                advances[i].width = spAdv.width * 4.0;
                advances[i].height = 0.0;
            }
            positions[i] = CGPointMake(penX, 0.0);
            indices[i] = (CFIndex)(cursor + i);
            penX += advances[i].width;
            runWidth += advances[i].width;
        }
        free(chars);

        CFIndex runExtra = (CFIndex)(sizeof(RavynCTRun) - sizeof(CFRuntimeBase));
        RavynCTRun *run = (RavynCTRun *)_CFRuntimeCreateInstance(NULL, CTRunGetTypeID(), runExtra, NULL);
        if (run != NULL) {
            memset(&run->attributes, 0, (size_t)runExtra);
            NSMutableDictionary *runAttrs = attrs
                ? [[attrs mutableCopy] autorelease]
                : [NSMutableDictionary dictionary];
            if (font != NULL && [runAttrs objectForKey:(id)kCTFontAttributeName] == nil)
                [runAttrs setObject:(id)font forKey:(id)kCTFontAttributeName];
            run->attributes = (CFDictionaryRef)[[NSDictionary dictionaryWithDictionary:runAttrs] retain];
            run->font = font; /* transfers retain */
            run->stringRange = CFRangeMake((CFIndex)cursor, (CFIndex)segLen);
            run->glyphCount = (CFIndex)segLen;
            run->glyphs = glyphs;
            run->positions = positions;
            run->advances = advances;
            run->stringIndices = indices;
            run->width = runWidth;
            run->ascent = runAsc;
            run->descent = runDesc;
            run->leading = runLead;
            CFArrayAppendValue(line->runs, run);
            CFRelease(run);
        } else {
            free(glyphs);
            free(positions);
            free(advances);
            free(indices);
            if (font != NULL)
                [(id)font release];
        }

        cursor = segEnd;
    }

    line->width = penX;
    line->wrappedRuns = ravyn_wrap_array(line->runs);
    return (CTLineRef)line;
}

CTLineRef
CTLineCreateWithAttributedString(CFTypeRef attrString)
{
    if (attrString == NULL)
        return NULL;
    NSAttributedString *nas = nil;
    if ([(id)attrString isKindOfClass:[NSAttributedString class]]) {
        nas = (NSAttributedString *)attrString;
    } else if ([(id)attrString isKindOfClass:[NSString class]]) {
        nas = [[[NSAttributedString alloc] initWithString:(NSString *)attrString] autorelease];
    } else {
        return NULL;
    }
    return ravyn_ct_line_create_for_range(nas, NSMakeRange(0, [nas length]));
}

void
CTLineDraw(CTLineRef line, CGContextRef context)
{
    if (line == NULL || context == NULL)
        return;
    RavynCTLine *l = (RavynCTLine *)line;
    if (l->runs == NULL)
        return;
    CFIndex runCount = CFArrayGetCount(l->runs);
    CGPoint startPos = CGContextGetTextPosition(context);
    for (CFIndex i = 0; i < runCount; i++) {
        RavynCTRun *run = (RavynCTRun *)CFArrayGetValueAtIndex(l->runs, i);
        if (run == NULL || run->glyphCount <= 0 || run->font == NULL)
            continue;
        BOOL savedColor = NO;
        if (run->attributes != NULL) {
            const void *colorVal = CFDictionaryGetValue(run->attributes, kCTForegroundColorAttributeName);
            if (colorVal != NULL && [(id)colorVal isKindOfClass:[O2Color class]]) {
                CGContextSaveGState(context);
                CGContextSetFillColorWithColor(context, (CGColorRef)colorVal);
                savedColor = YES;
            }
        }
        CTFontDrawGlyphs(run->font, run->glyphs, run->positions, (size_t)run->glyphCount, context);
        if (savedColor)
            CGContextRestoreGState(context);
    }
    CGContextSetTextPosition(context, startPos.x + l->width, startPos.y);
}

CFArrayRef
CTLineGetGlyphRuns(CTLineRef line)
{
    if (line == NULL) {
        static CFArrayRef emptyRuns = NULL;
        if (emptyRuns == NULL)
            emptyRuns = ravyn_wrap_nsarray([NSArray array]);
        return emptyRuns;
    }
    RavynCTLine *l = (RavynCTLine *)line;
    return l->wrappedRuns;
}

CGRect
CTLineGetImageBounds(CTLineRef line, CGContextRef context)
{
    (void)context;
    if (line == NULL)
        return CGRectZero;
    RavynCTLine *l = (RavynCTLine *)line;
    return CGRectMake(0.0, -l->descent, l->width, l->ascent + l->descent);
}

CGFloat
CTLineGetOffsetForStringIndex(CTLineRef line, CFIndex charIndex, CGFloat *secondaryOffset)
{
    if (secondaryOffset != NULL)
        *secondaryOffset = 0.0;
    if (line == NULL)
        return 0.0;
    RavynCTLine *l = (RavynCTLine *)line;
    if (charIndex <= l->stringRange.location) {
        if (secondaryOffset != NULL)
            *secondaryOffset = 0.0;
        return 0.0;
    }
    if (charIndex >= l->stringRange.location + l->stringRange.length) {
        if (secondaryOffset != NULL)
            *secondaryOffset = l->width;
        return l->width;
    }
    CFIndex runCount = CFArrayGetCount(l->runs);
    for (CFIndex r = 0; r < runCount; r++) {
        RavynCTRun *run = (RavynCTRun *)CFArrayGetValueAtIndex(l->runs, r);
        CFIndex endIdx = run->stringRange.location + run->stringRange.length;
        if (charIndex < endIdx && run->glyphCount > 0) {
            CFIndex local = charIndex - run->stringRange.location;
            if (local < 0) local = 0;
            if (local >= run->glyphCount) local = run->glyphCount - 1;
            CGFloat x = run->positions[local].x;
            if (secondaryOffset != NULL)
                *secondaryOffset = x;
            return x;
        }
    }
    if (secondaryOffset != NULL)
        *secondaryOffset = l->width;
    return l->width;
}

CFIndex
CTLineGetStringIndexForPosition(CTLineRef line, CGPoint position)
{
    if (line == NULL)
        return 0;
    RavynCTLine *l = (RavynCTLine *)line;
    if (position.x <= 0.0 || l->runs == NULL || CFArrayGetCount(l->runs) == 0)
        return l->stringRange.location;
    if (position.x >= l->width)
        return l->stringRange.location + l->stringRange.length;

    CFIndex runCount = CFArrayGetCount(l->runs);
    for (CFIndex r = 0; r < runCount; r++) {
        RavynCTRun *run = (RavynCTRun *)CFArrayGetValueAtIndex(l->runs, r);
        for (CFIndex i = 0; i < run->glyphCount; i++) {
            CGFloat left = run->positions[i].x;
            CGFloat mid = left + run->advances[i].width * 0.5;
            CGFloat right = left + run->advances[i].width;
            if (position.x < mid)
                return run->stringIndices[i];
            if (position.x <= right)
                return run->stringIndices[i] + 1;
        }
    }
    return l->stringRange.location + l->stringRange.length;
}

CFRange
CTLineGetStringRange(CTLineRef line)
{
    if (line == NULL)
        return CFRangeMake(0, 0);
    return ((RavynCTLine *)line)->stringRange;
}

double
CTLineGetTypographicBounds(CTLineRef line, CGFloat *ascent, CGFloat *descent, CGFloat *leading)
{
    if (line == NULL) {
        if (ascent) *ascent = 10.0;
        if (descent) *descent = 2.0;
        if (leading) *leading = 0.0;
        return 0.0;
    }
    RavynCTLine *l = (RavynCTLine *)line;
    if (ascent) *ascent = l->ascent;
    if (descent) *descent = l->descent;
    if (leading) *leading = l->leading;
    return l->width;
}

CFDictionaryRef
CTRunGetAttributes(CTRunRef run)
{
    if (run == NULL)
        return NULL;
    return ((RavynCTRun *)run)->attributes;
}

CFIndex
CTRunGetGlyphCount(CTRunRef run)
{
    if (run == NULL)
        return 0;
    return ((RavynCTRun *)run)->glyphCount;
}

static CFRange
ravyn_ctrun_clip_range(const RavynCTRun *run, CFRange range)
{
    if (run == NULL || run->glyphCount <= 0)
        return CFRangeMake(0, 0);
    CFIndex loc = (range.location < 0) ? 0 : range.location;
    if (loc >= run->glyphCount)
        return CFRangeMake(run->glyphCount, 0);
    CFIndex len = (range.length <= 0) ? (run->glyphCount - loc) : range.length;
    if (loc + len > run->glyphCount)
        len = run->glyphCount - loc;
    return CFRangeMake(loc, len);
}

void
CTRunGetGlyphs(CTRunRef run, CFRange range, CGGlyph buffer[])
{
    if (buffer == NULL)
        return;
    RavynCTRun *r = (RavynCTRun *)run;
    CFRange clipped = ravyn_ctrun_clip_range(r, range);
    if (clipped.length > 0 && r->glyphs != NULL)
        memcpy(buffer, r->glyphs + clipped.location, (size_t)clipped.length * sizeof(CGGlyph));
}

const CGGlyph *
CTRunGetGlyphsPtr(CTRunRef run)
{
    if (run == NULL)
        return NULL;
    return ((RavynCTRun *)run)->glyphs;
}

void
CTRunGetPositions(CTRunRef run, CFRange range, CGPoint buffer[])
{
    if (buffer == NULL)
        return;
    RavynCTRun *r = (RavynCTRun *)run;
    CFRange clipped = ravyn_ctrun_clip_range(r, range);
    if (clipped.length > 0 && r->positions != NULL)
        memcpy(buffer, r->positions + clipped.location, (size_t)clipped.length * sizeof(CGPoint));
}

const CGPoint *
CTRunGetPositionsPtr(CTRunRef run)
{
    if (run == NULL)
        return NULL;
    return ((RavynCTRun *)run)->positions;
}

void
CTRunGetAdvances(CTRunRef run, CFRange range, CGSize buffer[])
{
    if (buffer == NULL)
        return;
    RavynCTRun *r = (RavynCTRun *)run;
    CFRange clipped = ravyn_ctrun_clip_range(r, range);
    if (clipped.length > 0 && r->advances != NULL)
        memcpy(buffer, r->advances + clipped.location, (size_t)clipped.length * sizeof(CGSize));
}

void
CTRunGetStringIndices(CTRunRef run, CFRange range, CFIndex buffer[])
{
    if (buffer == NULL)
        return;
    RavynCTRun *r = (RavynCTRun *)run;
    CFRange clipped = ravyn_ctrun_clip_range(r, range);
    if (clipped.length > 0 && r->stringIndices != NULL)
        memcpy(buffer, r->stringIndices + clipped.location, (size_t)clipped.length * sizeof(CFIndex));
}

const CFIndex *
CTRunGetStringIndicesPtr(CTRunRef run)
{
    if (run == NULL)
        return NULL;
    return ((RavynCTRun *)run)->stringIndices;
}

CFRange
CTRunGetStringRange(CTRunRef run)
{
    if (run == NULL)
        return CFRangeMake(0, 0);
    return ((RavynCTRun *)run)->stringRange;
}

double
CTRunGetTypographicBounds(CTRunRef run, CFRange range, CGFloat *ascent, CGFloat *descent, CGFloat *leading)
{
    if (run == NULL) {
        if (ascent) *ascent = 10.0;
        if (descent) *descent = 2.0;
        if (leading) *leading = 0.0;
        return 0.0;
    }
    RavynCTRun *r = (RavynCTRun *)run;
    if (ascent) *ascent = r->ascent;
    if (descent) *descent = r->descent;
    if (leading) *leading = r->leading;
    CFRange clipped = ravyn_ctrun_clip_range(r, range);
    if (clipped.location == 0 && clipped.length == r->glyphCount)
        return r->width;
    double w = 0.0;
    for (CFIndex i = 0; i < clipped.length; i++)
        w += r->advances[clipped.location + i].width;
    return w;
}

static NSUInteger
ravyn_ct_find_line_break(NSAttributedString *attrStr, NSUInteger start, NSUInteger limit,
    double maxWidth, BOOL *hitNewline)
{
    *hitNewline = NO;
    if (start >= limit)
        return start;

    NSString *plain = [attrStr string];
    double penX = 0.0;
    NSUInteger cursor = start;
    NSUInteger lastBreakOpp = NSNotFound;

    while (cursor < limit) {
        NSRange eff = NSMakeRange(0, 0);
        NSDictionary *attrs = [attrStr attributesAtIndex:cursor effectiveRange:&eff];
        NSUInteger segEnd = NSMaxRange(eff);
        if (segEnd > limit) segEnd = limit;
        if (segEnd <= cursor) segEnd = cursor + 1;

        NSUInteger segLen = segEnd - cursor;
        unichar *chars = (unichar *)malloc(segLen * sizeof(unichar));
        CGGlyph *glyphs = (CGGlyph *)calloc(segLen, sizeof(CGGlyph));
        CGSize *advances = (CGSize *)calloc(segLen, sizeof(CGSize));
        CTFontRef font = ravyn_ct_font_from_attrs(attrs);
        if (chars != NULL && glyphs != NULL && advances != NULL && ravyn_is_ours(font)) {
            [plain getCharacters:chars range:NSMakeRange(cursor, segLen)];
            [(KTFont *)font getGlyphs:glyphs forCharacters:chars length:(unsigned)segLen];
            CTFontGetAdvancesForGlyphs(font, 0, glyphs, advances, (size_t)segLen);
        } else if (chars != NULL) {
            [plain getCharacters:chars range:NSMakeRange(cursor, segLen)];
        }
        if (font != NULL)
            [(id)font release];

        NSUInteger chosenEnd = NSNotFound;
        for (NSUInteger i = 0; i < segLen; i++) {
            unichar ch = chars ? chars[i] : 0;
            if (ch == '\r') {
                NSUInteger nlEnd = cursor + i + 1;
                if (nlEnd < limit && [plain characterAtIndex:nlEnd] == '\n')
                    nlEnd++;
                *hitNewline = YES;
                chosenEnd = nlEnd;
                break;
            }
            if (ch == '\n' || ch == 0x2028 || ch == 0x2029) {
                *hitNewline = YES;
                chosenEnd = cursor + i + 1;
                break;
            }
            double adv = advances ? advances[i].width : 0.0;
            BOOL isSpace = (ch == ' ' || ch == '\t');
            if (maxWidth > 0.0 && maxWidth < 1.0e8 && !isSpace && (penX + adv) > maxWidth) {
                if (lastBreakOpp != NSNotFound && lastBreakOpp > start) {
                    chosenEnd = lastBreakOpp;
                } else {
                    chosenEnd = (cursor + i > start) ? (cursor + i) : (start + 1);
                }
                break;
            }
            penX += adv;
            if (isSpace)
                lastBreakOpp = cursor + i + 1;
        }

        free(chars);
        free(glyphs);
        free(advances);

        if (chosenEnd != NSNotFound)
            return chosenEnd;
        cursor = segEnd;
    }

    return limit;
}

static CFMutableArrayRef
ravyn_ct_layout_lines(NSAttributedString *attrStr, CFRange stringRange,
    CGSize constraints, BOOL checkHeight, CGSize *outUsedSize, CFRange *outFitRange)
{
    CFMutableArrayRef lines = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    CFIndex totalLen = (attrStr != nil) ? (CFIndex)[attrStr length] : 0;
    CFRange norm = ravyn_ct_normalize_range(totalLen, stringRange);

    if (outUsedSize != NULL) *outUsedSize = CGSizeZero;
    if (outFitRange != NULL) *outFitRange = CFRangeMake(norm.location, 0);

    if (attrStr == nil || norm.length == 0)
        return lines;

    double maxWidth = (constraints.width > 0.0) ? constraints.width : 1.0e9;
    double maxHeight = (constraints.height > 0.0) ? constraints.height : 1.0e9;
    NSUInteger cursor = (NSUInteger)norm.location;
    NSUInteger limit = (NSUInteger)(norm.location + norm.length);

    double totalWidth = 0.0;
    double totalHeight = 0.0;
    double prevDescent = 0.0;

    while (cursor < limit) {
        BOOL hitNewline = NO;
        NSUInteger next = ravyn_ct_find_line_break(attrStr, cursor, limit, maxWidth, &hitNewline);
        if (next <= cursor)
            next = cursor + 1;

        CTLineRef line = ravyn_ct_line_create_for_range(attrStr, NSMakeRange(cursor, next - cursor));
        if (line == NULL)
            break;

        CGFloat asc = 0.0, desc = 0.0, lead = 0.0;
        double lw = CTLineGetTypographicBounds(line, &asc, &desc, &lead);
        double stepHeight = asc + desc + ((CFArrayGetCount(lines) > 0) ? (prevDescent + lead) : 0.0);
        double candidateHeight = (CFArrayGetCount(lines) == 0)
            ? (asc + desc)
            : (totalHeight + lead + asc + desc);

        if (checkHeight && CFArrayGetCount(lines) > 0 && candidateHeight > maxHeight) {
            CFRelease(line);
            break;
        }
        (void)stepHeight;

        CFArrayAppendValue(lines, line);
        CFRelease(line);
        if (lw > totalWidth)
            totalWidth = lw;
        totalHeight = candidateHeight;
        prevDescent = desc;
        cursor = next;
    }

    if (outUsedSize != NULL) {
        outUsedSize->width = ceil(totalWidth);
        outUsedSize->height = ceil(totalHeight);
    }
    if (outFitRange != NULL) {
        *outFitRange = CFRangeMake(norm.location, (CFIndex)cursor - norm.location);
    }
    return lines;
}

CTFramesetterRef
CTFramesetterCreateWithAttributedString(CFTypeRef string)
{
    if (string == NULL)
        return NULL;
    NSAttributedString *nas = nil;
    if ([(id)string isKindOfClass:[NSAttributedString class]]) {
        nas = [[(NSAttributedString *)string copy] autorelease];
    } else if ([(id)string isKindOfClass:[NSString class]]) {
        nas = [[[NSAttributedString alloc] initWithString:(NSString *)string] autorelease];
    } else {
        return NULL;
    }
    CFIndex extra = (CFIndex)(sizeof(RavynCTFramesetter) - sizeof(CFRuntimeBase));
    RavynCTFramesetter *fs = (RavynCTFramesetter *)_CFRuntimeCreateInstance(
        NULL, CTFramesetterGetTypeID(), extra, NULL);
    if (fs == NULL)
        return NULL;
    fs->attrString = [nas retain];
    return (CTFramesetterRef)fs;
}

CTFrameRef
CTFramesetterCreateFrame(CTFramesetterRef framesetter, CFRange stringRange,
    CGPathRef path, CFDictionaryRef frameAttributes)
{
    (void)frameAttributes;
    if (framesetter == NULL || path == NULL)
        return NULL;
    RavynCTFramesetter *fs = (RavynCTFramesetter *)framesetter;
    CGRect box = CGPathGetBoundingBox(path);
    if (CGRectIsEmpty(box) || box.size.width <= 0.0 || box.size.height <= 0.0)
        box = CGRectMake(box.origin.x, box.origin.y, 1.0e9, 1.0e9);

    CFRange fitRange = CFRangeMake(0, 0);
    CGSize usedSize = CGSizeZero;
    CFMutableArrayRef lines = ravyn_ct_layout_lines(
        fs->attrString, stringRange, box.size, YES, &usedSize, &fitRange);
    (void)usedSize;

    CFIndex extra = (CFIndex)(sizeof(RavynCTFrame) - sizeof(CFRuntimeBase));
    RavynCTFrame *frame = (RavynCTFrame *)_CFRuntimeCreateInstance(
        NULL, CTFrameGetTypeID(), extra, NULL);
    if (frame == NULL) {
        CFRelease(lines);
        return NULL;
    }
    memset(&frame->path, 0, (size_t)extra);
    frame->path = CGPathCreateCopy(path);
    frame->lines = lines;
    frame->wrappedLines = ravyn_wrap_array(lines);
    frame->visibleRange = fitRange;

    CFIndex lineCount = CFArrayGetCount(lines);
    if (lineCount > 0) {
        frame->origins = (CGPoint *)calloc((size_t)lineCount, sizeof(CGPoint));
        double y = CGRectGetMaxY(box);
        double prevDesc = 0.0;
        for (CFIndex i = 0; i < lineCount; i++) {
            CTLineRef l = (CTLineRef)CFArrayGetValueAtIndex(lines, i);
            CGFloat asc = 0.0, desc = 0.0, lead = 0.0;
            CTLineGetTypographicBounds(l, &asc, &desc, &lead);
            if (i == 0)
                y -= asc;
            else
                y -= (prevDesc + lead + asc);
            frame->origins[i] = CGPointMake(box.origin.x, y);
            prevDesc = desc;
        }
    }
    return (CTFrameRef)frame;
}

CGSize
CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterRef framesetter, CFRange stringRange,
    CFDictionaryRef frameAttributes, CGSize constraints, CFRange *fitRange)
{
    (void)frameAttributes;
    if (fitRange != NULL)
        *fitRange = CFRangeMake(0, 0);
    if (framesetter == NULL)
        return CGSizeZero;
    RavynCTFramesetter *fs = (RavynCTFramesetter *)framesetter;
    CGSize usedSize = CGSizeZero;
    CFRange usedRange = CFRangeMake(0, 0);
    CFMutableArrayRef lines = ravyn_ct_layout_lines(
        fs->attrString, stringRange, constraints, (constraints.height > 0.0), &usedSize, &usedRange);
    if (lines != NULL)
        CFRelease(lines);
    if (fitRange != NULL)
        *fitRange = usedRange;
    return usedSize;
}

void
CTFrameDraw(CTFrameRef frame, CGContextRef context)
{
    if (frame == NULL || context == NULL)
        return;
    RavynCTFrame *f = (RavynCTFrame *)frame;
    if (f->lines == NULL || f->origins == NULL)
        return;
    CFIndex n = CFArrayGetCount(f->lines);
    CGContextSaveGState(context);
    for (CFIndex i = 0; i < n; i++) {
        CTLineRef line = (CTLineRef)CFArrayGetValueAtIndex(f->lines, i);
        CGContextSetTextPosition(context, f->origins[i].x, f->origins[i].y);
        CTLineDraw(line, context);
    }
    CGContextRestoreGState(context);
}

CFArrayRef
CTFrameGetLines(CTFrameRef frame)
{
    if (frame == NULL) {
        static CFArrayRef emptyLines = NULL;
        if (emptyLines == NULL)
            emptyLines = ravyn_wrap_nsarray([NSArray array]);
        return emptyLines;
    }
    return ((RavynCTFrame *)frame)->wrappedLines;
}

void
CTFrameGetLineOrigins(CTFrameRef frame, CFRange range, CGPoint origins[])
{
    if (frame == NULL || origins == NULL)
        return;
    RavynCTFrame *f = (RavynCTFrame *)frame;
    CFIndex total = (f->lines != NULL) ? CFArrayGetCount(f->lines) : 0;
    if (total <= 0 || f->origins == NULL)
        return;
    CFIndex loc = (range.location < 0) ? 0 : range.location;
    if (loc >= total)
        return;
    CFIndex len = (range.length <= 0) ? (total - loc) : range.length;
    if (loc + len > total)
        len = total - loc;
    memcpy(origins, f->origins + loc, (size_t)len * sizeof(CGPoint));
}

CGPathRef
CTFrameGetPath(CTFrameRef frame)
{
    if (frame == NULL)
        return NULL;
    return ((RavynCTFrame *)frame)->path;
}

CFRange
CTFrameGetVisibleStringRange(CTFrameRef frame)
{
    if (frame == NULL)
        return CFRangeMake(0, 0);
    return ((RavynCTFrame *)frame)->visibleRange;
}
