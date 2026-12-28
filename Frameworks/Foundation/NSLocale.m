/* Copyright (c) 2006-2007 Christopher J. W. Lloyd

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import <Foundation/NSDictionary.h>
#import <Foundation/NSLocale.h>
#import <Foundation/NSRaise.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSCoder.h>
#import <CoreFoundation/CFLocale.h>
#import <CoreFoundation/CFString.h>
#import <CoreFoundation/CFArray.h>
#import <CoreFoundation/CFDictionary.h>

#include <locale.h>

NSString * const NSLocaleCountryCode=@"NSLocaleCountryCode";
NSString * const NSLocaleLanguageCode=@"NSLocaleLanguageCode";
NSString * const NSLocaleVariantCode=@"NSLocaleVariantCode";
NSString * const NSLocaleIdentifier=@"NSLocaleIdentifier";

NSString * const NSLocaleGroupingSeparator=@"NSLocaleGroupingSeparator";
NSString * const NSLocaleDecimalSeparator=@"NSLocaleDecimalSeparator";
NSString * const NSLocaleCalendar=@"NSLocaleCalendar";
NSString * const NSLocaleCurrencyCode=@"NSLocaleCurrencyCode";
NSString * const NSLocaleCurrencySymbol=@"NSLocaleCurrencySymbol";
NSString * const NSLocaleUsesMetricSystem=@"NSLocaleUsesMetricSystem";
NSString * const NSLocaleMeasurementSystem=@"NSLocaleMeasurementSystem";

NSString * const NSLocaleScriptCode=@"NSLocaleScriptCode";
NSString * const NSLocaleExemplarCharacterSet=@"NSLocaleExemplarCharacterSet";
NSString * const NSLocaleCollationIdentifier=@"NSLocaleCollationIdentifier";

NSString * const NSCurrentLocaleDidChangeNotification=@"NSCurrentLocaleDidChangeNotification";

BOOL NSCurrentLocaleIsMetric();

static CFStringRef copyCFStringFromNSString(NSString *str) {
   if (str == nil)
    return NULL;
   NSUInteger len = [str length];
   unichar stackBuf[256];
   unichar *buf = (len <= 256) ? stackBuf : NSZoneMalloc(NULL, len * sizeof(unichar));
   if (len > 0)
    [str getCharacters:buf range:NSMakeRange(0, len)];
   CFStringRef res = CFStringCreateWithCharacters(kCFAllocatorDefault, buf, (CFIndex)len);
   if (buf != stackBuf)
    NSZoneFree(NULL, buf);
   return res;
}

static NSString *nsStringFromCFString(CFStringRef cfStr) {
   if (cfStr == NULL)
    return nil;
   CFIndex len = CFStringGetLength(cfStr);
   if (len == 0)
    return @"";
   unichar stackBuf[256];
   unichar *buf = (len <= 256) ? stackBuf : NSZoneMalloc(NULL, (NSUInteger)len * sizeof(unichar));
   CFStringGetCharacters(cfStr, CFRangeMake(0, len), buf);
   NSString *res = [NSString stringWithCharacters:buf length:(NSUInteger)len];
   if (buf != stackBuf)
    NSZoneFree(NULL, buf);
   return res;
}

static NSArray *nsStringArrayFromCFArray(CFArrayRef cfArr) {
   if (cfArr == NULL)
    return [NSArray array];
   CFIndex count = CFArrayGetCount(cfArr);
   NSMutableArray *result = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
   for (CFIndex i = 0; i < count; i++) {
    CFTypeRef val = CFArrayGetValueAtIndex(cfArr, i);
    if (val != NULL && CFGetTypeID(val) == CFStringGetTypeID()) {
     NSString *s = nsStringFromCFString((CFStringRef)val);
     if (s != nil)
      [result addObject:s];
    }
   }
   return result;
}

static CFStringRef cfLocaleKeyForNSLocaleKey(id key) {
   if ([key isEqual:NSLocaleIdentifier]) return kCFLocaleIdentifier;
   if ([key isEqual:NSLocaleLanguageCode]) return kCFLocaleLanguageCode;
   if ([key isEqual:NSLocaleCountryCode]) return kCFLocaleCountryCode;
   if ([key isEqual:NSLocaleScriptCode]) return kCFLocaleScriptCode;
   if ([key isEqual:NSLocaleVariantCode]) return kCFLocaleVariantCode;
   if ([key isEqual:NSLocaleCalendar]) return kCFLocaleCalendarIdentifier;
   if ([key isEqual:NSLocaleCollationIdentifier]) return kCFLocaleCollationIdentifier;
   if ([key isEqual:NSLocaleCurrencyCode]) return kCFLocaleCurrencyCode;
   if ([key isEqual:NSLocaleCurrencySymbol]) return kCFLocaleCurrencySymbol;
   if ([key isEqual:NSLocaleDecimalSeparator]) return kCFLocaleDecimalSeparator;
   if ([key isEqual:NSLocaleGroupingSeparator]) return kCFLocaleGroupingSeparator;
   if ([key isEqual:NSLocaleUsesMetricSystem]) return kCFLocaleUsesMetricSystem;
   if ([key isEqual:NSLocaleMeasurementSystem]) return kCFLocaleMeasurementSystem;
   if ([key isEqual:NSLocaleExemplarCharacterSet]) return kCFLocaleExemplarCharacterSet;
   return NULL;
}

@interface _NSAutoupdatingLocale : NSLocale
@end

@implementation _NSAutoupdatingLocale
- (NSString *)localeIdentifier { return [[NSLocale currentLocale] localeIdentifier]; }
- (id)objectForKey:(id)key { return [[NSLocale currentLocale] objectForKey:key]; }
- (NSString *)displayNameForKey:(id)key value:(id)value { return [[NSLocale currentLocale] displayNameForKey:key value:value]; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
@end

@implementation NSLocale

static NSLocale *_sharedSystemLocale  = nil;
static NSLocale *_sharedCurrentLocale = nil;

-(NSDictionary *)_locale {
   return _locale;
}

+systemLocale {
   if (_sharedSystemLocale == nil)
      _sharedSystemLocale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US"];
   return _sharedSystemLocale;
}

 +currentLocale {
   if(_sharedCurrentLocale==nil)
   if (_sharedCurrentLocale == nil)
   {
      /* ravynOS: skip performSelector:_platformCurrentLocaleIdentifier --
       * the ObjC runtime's performSelector path is slow on TCG and crashes
       * with NULL pointer dereference.  Use hardcoded locale. */
      NSString *localeIdentifier = @"en_US";
       
      _sharedCurrentLocale = [[NSLocale alloc] initWithLocaleIdentifier:localeIdentifier];
   }
   return _sharedCurrentLocale;
}

-(void)dealloc {
   [_locale release];
   [super dealloc];
}

+autoupdatingCurrentLocale {
   static _NSAutoupdatingLocale *sharedAutoupdating = nil;
   @synchronized(self) {
    if (sharedAutoupdating == nil)
     sharedAutoupdating = [[_NSAutoupdatingLocale alloc] init];
   }
   return sharedAutoupdating;
}

+(NSArray *)availableLocaleIdentifiers {
   CFArrayRef cfArr = CFLocaleCopyAvailableLocaleIdentifiers();
   NSArray *res = nsStringArrayFromCFArray(cfArr);
   if (cfArr != NULL) CFRelease(cfArr);
   return res;
}

+(NSString *)canonicalLocaleIdentifierFromString:(NSString *)string {
   if (string == nil)
    return nil;
   CFStringRef cfIn = copyCFStringFromNSString(string);
   CFStringRef cfOut = CFLocaleCreateCanonicalLocaleIdentifierFromString(kCFAllocatorDefault, cfIn);
   NSString *res = nsStringFromCFString(cfOut);
   if (cfOut != NULL) CFRelease(cfOut);
   if (cfIn != NULL) CFRelease(cfIn);
   if (res == nil)
    res = [string stringByReplacingOccurrencesOfString:@"-" withString:@"_"];
   return res;
}

+(NSDictionary *)componentsFromLocaleIdentifier:(NSString *)identifier {
   if ([identifier isEqualToString:[[NSLocale currentLocale] localeIdentifier]])
      return [_sharedCurrentLocale _locale];
   else if ([identifier isEqualToString:[[NSLocale systemLocale] localeIdentifier]])
      return [_sharedSystemLocale _locale];
   else
      return [[[[NSLocale alloc] initWithLocaleIdentifier:identifier] autorelease] _locale];
   return 0;
}

+(NSString *)localeIdentifierFromComponents:(NSDictionary *)components {
   if (components == nil || [components count] == 0)
    return @"";

   CFMutableDictionaryRef cfDict = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                             &kCFTypeDictionaryKeyCallBacks,
                                                             &kCFTypeDictionaryValueCallBacks);
   NSEnumerator *e = [components keyEnumerator];
   id key;
   while ((key = [e nextObject]) != nil) {
    id val = [components objectForKey:key];
    if (![val isKindOfClass:[NSString class]])
     continue;
    CFStringRef cfKey = cfLocaleKeyForNSLocaleKey(key);
    CFStringRef ownedKey = NULL;
    if (cfKey == NULL && [key isKindOfClass:[NSString class]]) {
     ownedKey = copyCFStringFromNSString((NSString *)key);
     cfKey = ownedKey;
    }
    CFStringRef cfVal = copyCFStringFromNSString((NSString *)val);
    if (cfKey != NULL && cfVal != NULL)
     CFDictionarySetValue(cfDict, cfKey, cfVal);
    if (cfVal != NULL) CFRelease(cfVal);
    if (ownedKey != NULL) CFRelease(ownedKey);
   }

   CFStringRef cfIdent = CFLocaleCreateLocaleIdentifierFromComponents(kCFAllocatorDefault, cfDict);
   NSString *result = nsStringFromCFString(cfIdent);
   if (cfIdent != NULL) CFRelease(cfIdent);
   if (cfDict != NULL) CFRelease(cfDict);

   if (result != nil)
    return result;

   NSString *lang = [components objectForKey:NSLocaleLanguageCode];
   NSString *script = [components objectForKey:NSLocaleScriptCode];
   NSString *country = [components objectForKey:NSLocaleCountryCode];
   NSString *variant = [components objectForKey:NSLocaleVariantCode];
   NSMutableString *built = [NSMutableString string];
   if (lang != nil) [built appendString:lang];
   if (script != nil) [built appendFormat:@"_%@", script];
   if (country != nil) [built appendFormat:@"_%@", country];
   if (variant != nil) [built appendFormat:@"_%@", variant];
   return built;
}

+(NSArray *)ISOCountryCodes {
   CFArrayRef cfArr = CFLocaleCopyISOCountryCodes();
   NSArray *res = nsStringArrayFromCFArray(cfArr);
   if (cfArr != NULL) CFRelease(cfArr);
   return res;
}

+(NSArray *)ISOLanguageCodes {
   CFArrayRef cfArr = CFLocaleCopyISOLanguageCodes();
   NSArray *res = nsStringArrayFromCFArray(cfArr);
   if (cfArr != NULL) CFRelease(cfArr);
   return res;
}

+(NSArray *)ISOCurrencyCodes {
   CFArrayRef cfArr = CFLocaleCopyISOCurrencyCodes();
   NSArray *res = nsStringArrayFromCFArray(cfArr);
   if (cfArr != NULL) CFRelease(cfArr);
   return res;
}

+(NSArray *)commonISOCurrencyCodes {
   CFArrayRef cfArr = CFLocaleCopyCommonISOCurrencyCodes();
   NSArray *res = nsStringArrayFromCFArray(cfArr);
   if (cfArr != NULL) CFRelease(cfArr);
   return res;
}

+(NSArray *)preferredLanguages {
   CFArrayRef cfArr = CFLocaleCopyPreferredLanguages();
   NSArray *res = nsStringArrayFromCFArray(cfArr);
   if (cfArr != NULL) CFRelease(cfArr);
   if ([res count] == 0)
    return [NSArray arrayWithObject:@"en"];
   return res;
}

-initWithLocaleIdentifier:(NSString *)identifier {
   [super init];

	NSArray *parts = [identifier componentsSeparatedByString:@"_"];
	NSString *language = [parts objectAtIndex:0];
	NSString *country = nil;
	if (parts.count > 1) {
		country = [parts objectAtIndex:1];
	} else {
		country = identifier;
	}

	NSMutableDictionary *localeInfo = [NSMutableDictionary dictionaryWithObjectsAndKeys:
									   identifier, NSLocaleIdentifier,
									   language, NSLocaleLanguageCode,
									   country, NSLocaleCountryCode,
									   nil
									   ];
	
   /* ravynOS: skip performSelector and setlocale/localeconv -- the
    * performSelector path crashes with NULL pointer dereference on TCG,
    * and setlocale/localeconv are not needed for boot. */
	_locale = [[NSDictionary allocWithZone:NULL] initWithDictionary:localeInfo];
	return self;
}

-(void)encodeWithCoder:(NSCoder *)coder {
   if ([coder allowsKeyedCoding])
    [coder encodeObject:[self localeIdentifier] forKey:@"NS.identifier"];
   else
    [coder encodeObject:[self localeIdentifier]];
}

-initWithCoder:(NSCoder *)coder {
	// A very basic implementation that handles Locale encoding in nib files
	NSDeallocateObject(self);
	return [[NSLocale systemLocale] retain];
}

-copyWithZone:(NSZone *)zone {
   return [self retain];
}

-(NSString *)localeIdentifier {
   return [_locale objectForKey:NSLocaleIdentifier];
}

-objectForKey:key {
   return [_locale objectForKey:key];
}

-(NSString *)displayNameForKey:key value:value {
   if (![value isKindOfClass:[NSString class]])
    return nil;

   CFStringRef cfKey = cfLocaleKeyForNSLocaleKey(key);
   CFStringRef ownedKey = NULL;
   if (cfKey == NULL && [key isKindOfClass:[NSString class]]) {
    ownedKey = copyCFStringFromNSString((NSString *)key);
    cfKey = ownedKey;
   }
   if (cfKey == NULL)
    return nil;

   CFStringRef cfIdent = copyCFStringFromNSString([self localeIdentifier]);
   CFLocaleRef cfLoc = (cfIdent != NULL) ? CFLocaleCreate(kCFAllocatorDefault, cfIdent) : CFLocaleCopyCurrent();
   CFStringRef cfVal = copyCFStringFromNSString((NSString *)value);

   CFStringRef cfDisp = (cfLoc != NULL && cfVal != NULL)
      ? CFLocaleCopyDisplayNameForPropertyValue(cfLoc, cfKey, cfVal)
      : NULL;
   NSString *result = nsStringFromCFString(cfDisp);

   if (cfDisp != NULL) CFRelease(cfDisp);
   if (cfVal != NULL) CFRelease(cfVal);
   if (cfLoc != NULL) CFRelease(cfLoc);
   if (cfIdent != NULL) CFRelease(cfIdent);
   if (ownedKey != NULL) CFRelease(ownedKey);
   return result;
}

-(NSString *)description
{
	return [NSString stringWithFormat:@"<%@:%p %@>", [self class], self, _locale];
}
@end
