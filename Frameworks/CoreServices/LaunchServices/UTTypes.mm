/*
 * ravynOS LaunchServices - unified types functions
 *
 * Copyright (C) 2021-2022 Zoe Knox <zoe@pixin.net>
 * 
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
 * THE SOFTWARE.
 */

#import <Foundation/Foundation.h>
#import "LaunchServices.h"
#import "UTTypes.h"
#import "UTTypes-private.h"
#include <sqlite3.h>
#include <stdlib.h>
#include <string.h>

extern "C" BOOL _LSEnsureDBInitialized(void);

static NSString *_LSUTISafeString(CFStringRef cf)
{
    if(cf == NULL)
        return nil;
    CFIndex len = CFStringGetLength(cf);
    CFIndex maxBytes = CFStringGetMaximumSizeForEncoding(len, kCFStringEncodingUTF8) + 1;
    char *buf = (char *)malloc((size_t)maxBytes);
    if(buf == NULL)
        return nil;
    NSString *result = nil;
    if(CFStringGetCString(cf, buf, maxBytes, kCFStringEncodingUTF8))
        result = [NSString stringWithUTF8String:buf];
    free(buf);
    return result;
}

static const char *_LSColumnForTagClass(CFStringRef inTagClass, char *outCode)
{
    if(inTagClass == NULL)
        return NULL;
    NSString *tc = _LSUTISafeString(inTagClass);
    if(tc == nil)
        return NULL;

    if([tc isEqualToString:@"kUTTagClassFilenameExtension"] ||
       [tc isEqualToString:@"public.filename-extension"]) {
        if(outCode) *outCode = 'e';
        return "extensions";
    }
    if([tc isEqualToString:@"kUTTagClassMIMEType"] ||
       [tc isEqualToString:@"public.mime-type"]) {
        if(outCode) *outCode = 'm';
        return "mimetypes";
    }
    if([tc isEqualToString:@"kUTTagClassOSType"] ||
       [tc isEqualToString:@"com.apple.ostype"]) {
        if(outCode) *outCode = 'o';
        return "ostypes";
    }
    if([tc isEqualToString:@"kUTTagClassNSPboardType"] ||
       [tc isEqualToString:@"com.apple.nspboard-type"]) {
        if(outCode) *outCode = 'p';
        return "pboards";
    }
    if(outCode) *outCode = '?';
    return NULL;
}

static NSString *_LSNormalizeTagForColumn(const char *column, NSString *raw)
{
    if(raw == nil)
        return nil;
    NSString *s = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if([s length] == 0)
        return @"";
    if(column != NULL && strcmp(column, "extensions") == 0) {
        while([s hasPrefix:@"."])
            s = [s substringFromIndex:1];
        return [s lowercaseString];
    }
    if(column != NULL && strcmp(column, "mimetypes") == 0) {
        NSRange semi = [s rangeOfString:@";"];
        if(semi.location != NSNotFound)
            s = [[s substringToIndex:semi.location]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        return [s lowercaseString];
    }
    return s;
}

static const char kDynBase32Alphabet[] = "abcdefghijklmnopqrstuvwxyz234567";

static NSString *_LSDynBase32Encode(const uint8_t *data, size_t len)
{
    NSMutableString *out = [NSMutableString stringWithCapacity:(len * 8 + 4) / 5];
    uint32_t buffer = 0;
    int bitsLeft = 0;

    for(size_t i = 0; i < len; i++) {
        buffer = (buffer << 8) | data[i];
        bitsLeft += 8;
        while(bitsLeft >= 5) {
            bitsLeft -= 5;
            uint32_t idx = (buffer >> bitsLeft) & 0x1Fu;
            [out appendFormat:@"%c", kDynBase32Alphabet[idx]];
        }
    }
    if(bitsLeft > 0) {
        uint32_t idx = (buffer << (5 - bitsLeft)) & 0x1Fu;
        [out appendFormat:@"%c", kDynBase32Alphabet[idx]];
    }
    return out;
}

static NSData *_LSDynBase32Decode(NSString *str)
{
    if(str == nil || [str length] == 0)
        return nil;
    const char *s = [str UTF8String];
    if(s == NULL)
        return nil;

    size_t slen = strlen(s);
    NSMutableData *out = [NSMutableData dataWithCapacity:(slen * 5) / 8 + 1];
    uint32_t buffer = 0;
    int bitsLeft = 0;

    for(size_t i = 0; i < slen; i++) {
        char c = s[i];
        int val = -1;
        if(c >= 'a' && c <= 'z')
            val = c - 'a';
        else if(c >= '2' && c <= '7')
            val = 26 + (c - '2');
        else
            return nil;

        buffer = (buffer << 5) | (uint32_t)val;
        bitsLeft += 5;
        if(bitsLeft >= 8) {
            bitsLeft -= 8;
            uint8_t byte = (uint8_t)((buffer >> bitsLeft) & 0xFFu);
            [out appendBytes:&byte length:1];
        }
    }
    return out;
}

static CFStringRef _LSCreateDynamicUTI(char tagCode, NSString *tag, NSString *conforms)
{
    if(tag == nil || [tag length] == 0)
        return NULL;
    NSData *tagData = [tag dataUsingEncoding:NSUTF8StringEncoding];
    NSData *confData = (conforms != nil && [conforms length] > 0)
        ? [conforms dataUsingEncoding:NSUTF8StringEncoding]
        : [NSData data];
    if(tagData == nil || [tagData length] > 0xFFFF || [confData length] > 0xFFFF)
        return NULL;

    uint16_t tlen = (uint16_t)[tagData length];
    uint16_t clen = (uint16_t)[confData length];
    NSMutableData *payload = [NSMutableData dataWithCapacity:6 + tlen + clen];
    uint8_t hdr[4] = {
        0x01,
        (uint8_t)tagCode,
        (uint8_t)(tlen >> 8),
        (uint8_t)(tlen & 0xFF)
    };
    [payload appendBytes:hdr length:4];
    [payload appendData:tagData];
    uint8_t chdr[2] = {
        (uint8_t)(clen >> 8),
        (uint8_t)(clen & 0xFF)
    };
    [payload appendBytes:chdr length:2];
    if(clen > 0)
        [payload appendData:confData];

    NSString *encoded = _LSDynBase32Encode((const uint8_t *)[payload bytes], [payload length]);
    NSString *dyn = [@"dyn." stringByAppendingString:encoded];
    return (__bridge_retained CFStringRef)dyn;
}

static BOOL _LSDecodeDynamicUTI(CFStringRef inUTI, char *outTagCode, NSString **outTag, NSString **outConforms)
{
    NSString *s = _LSUTISafeString(inUTI);
    if(s == nil || ![s hasPrefix:@"dyn."] || [s length] <= 4)
        return NO;

    NSData *payload = _LSDynBase32Decode([s substringFromIndex:4]);
    if(payload == nil || [payload length] < 6)
        return NO;

    const uint8_t *p = (const uint8_t *)[payload bytes];
    size_t len = [payload length];
    if(p[0] != 0x01)
        return NO;
    uint16_t tlen = (uint16_t)(((uint16_t)p[2] << 8) | p[3]);
    if((size_t)4 + tlen + 2 > len)
        return NO;
    uint16_t clen = (uint16_t)(((uint16_t)p[4 + tlen] << 8) | p[5 + tlen]);
    if((size_t)6 + tlen + clen > len)
        return NO;

    NSString *tag = [[NSString alloc] initWithBytes:p + 4 length:tlen encoding:NSUTF8StringEncoding];
    NSString *conforms = clen > 0
        ? [[NSString alloc] initWithBytes:p + 6 + tlen length:clen encoding:NSUTF8StringEncoding]
        : nil;
    if(tag == nil || [tag length] == 0)
        return NO;

    if(outTagCode) *outTagCode = (char)p[1];
    if(outTag) *outTag = tag;
    if(outConforms) *outConforms = conforms;
    return YES;
}

static BOOL _LSDynTagsMatch(CFStringRef dynUTI, CFStringRef otherUTI, BOOL mutual)
{
    static const char codes[] = { 'e', 'm', 'o', 'p' };
    CFStringRef classes[4] = {
        kUTTagClassFilenameExtension,
        kUTTagClassMIMEType,
        kUTTagClassOSType,
        kUTTagClassNSPboardType
    };
    BOOL hasAny = NO;

    for(int c = 0; c < 4; c++) {
        (void)codes[c];
        CFArrayRef tags1 = UTTypeCopyAllTagsWithClass(dynUTI, classes[c]);
        CFArrayRef tags2 = UTTypeCopyAllTagsWithClass(otherUTI, classes[c]);
        CFIndex n1 = tags1 ? CFArrayGetCount(tags1) : 0;
        CFIndex n2 = tags2 ? CFArrayGetCount(tags2) : 0;
        if(n1 > 0)
            hasAny = YES;
        if(mutual && n1 != n2) {
            if(tags1) CFRelease(tags1);
            if(tags2) CFRelease(tags2);
            return NO;
        }
        for(CFIndex i = 0; i < n1; i++) {
            CFStringRef t = (CFStringRef)CFArrayGetValueAtIndex(tags1, i);
            BOOL matched = NO;
            for(CFIndex j = 0; j < n2; j++) {
                CFStringRef t2 = (CFStringRef)CFArrayGetValueAtIndex(tags2, j);
                if(CFStringCompare(t, t2, kCFCompareCaseInsensitive) == kCFCompareEqualTo) {
                    matched = YES;
                    break;
                }
            }
            if(!matched) {
                if(tags1) CFRelease(tags1);
                if(tags2) CFRelease(tags2);
                return NO;
            }
        }
        if(tags1) CFRelease(tags1);
        if(tags2) CFRelease(tags2);
    }
    return hasAny;
}

Boolean UTTypeEqual(CFStringRef inUTI1, CFStringRef inUTI2)
{
    NSString *s1 = _LSUTISafeString(inUTI1);
    NSString *s2 = _LSUTISafeString(inUTI2);
    if(s1 == nil || s2 == nil)
        return false;
    if([s1 caseInsensitiveCompare:s2] == NSOrderedSame)
        return true;

    BOOL dyn1 = [s1 hasPrefix:@"dyn."];
    BOOL dyn2 = [s2 hasPrefix:@"dyn."];
    if(dyn1 && dyn2)
        return _LSDynTagsMatch(inUTI1, inUTI2, YES) ? true : false;
    if(dyn1)
        return _LSDynTagsMatch(inUTI1, inUTI2, NO) ? true : false;
    if(dyn2)
        return _LSDynTagsMatch(inUTI2, inUTI1, NO) ? true : false;

    return false;
}

CFArrayRef UTTypeCopyConformsTo(CFStringRef inUTI)
{
    NSString *utiStr = _LSUTISafeString(inUTI);
    if(utiStr == nil || [utiStr length] == 0)
        return NULL;

    if([utiStr hasPrefix:@"dyn."]) {
        NSString *conforms = nil;
        if(_LSDecodeDynamicUTI(inUTI, NULL, NULL, &conforms)) {
            NSString *parent = (conforms != nil && [conforms length] > 0) ? conforms : @"public.data";
            return (__bridge_retained CFArrayRef)[NSMutableArray arrayWithObject:parent];
        }
        return NULL;
    }

    _LSEnsureDBInitialized();

    sqlite3 *pDB = 0;
    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        return NULL;
    }

    const char *query = "SELECT conforms FROM types WHERE uti = ?";
    sqlite3_stmt *stmt = NULL;
    if(sqlite3_prepare_v2(pDB, query, (int)strlen(query), &stmt, NULL) != SQLITE_OK) {
        sqlite3_close(pDB);
        return NULL;
    }

    const char *uti = [utiStr UTF8String];
    if(sqlite3_bind_text(stmt, 1, uti, (int)strlen(uti), SQLITE_TRANSIENT) != SQLITE_OK) {
        sqlite3_finalize(stmt);
        sqlite3_close(pDB);
        return NULL;
    }

    NSMutableArray *result = [NSMutableArray arrayWithCapacity:4];
    while(sqlite3_step(stmt) == SQLITE_ROW) {
        const unsigned char *raw = sqlite3_column_text(stmt, 0);
        if(raw == NULL)
            continue;
        NSString *col = [NSString stringWithUTF8String:(const char *)raw];
        NSArray *parts = [col componentsSeparatedByString:@","];
        for(NSString *part in parts) {
            NSString *trimmed = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if([trimmed length] == 0)
                continue;
            if(![result containsObject:trimmed])
                [result addObject:trimmed];
        }
    }

    sqlite3_finalize(stmt);
    sqlite3_close(pDB);
    return (__bridge_retained CFArrayRef)result;
}

Boolean UTTypeConformsTo(CFStringRef inUTI1, CFStringRef inUTI2)
{
    NSString *startUTI = _LSUTISafeString(inUTI1);
    NSString *targetUTI = _LSUTISafeString(inUTI2);
    if(startUTI == nil || targetUTI == nil)
        return false;
    if(UTTypeEqual((__bridge CFStringRef)startUTI, (__bridge CFStringRef)targetUTI))
        return true;

    NSMutableArray *queue = [NSMutableArray arrayWithObject:startUTI];
    NSMutableArray *visited = [NSMutableArray arrayWithObject:startUTI];

    Boolean found = false;
    for(NSUInteger idx = 0; idx < [queue count]; idx++) {
        NSString *cur = [queue objectAtIndex:idx];
        CFArrayRef parents = UTTypeCopyConformsTo((__bridge CFStringRef)cur);
        if(parents == NULL)
            continue;

        CFIndex n = CFArrayGetCount(parents);
        for(CFIndex j = 0; j < n; j++) {
            NSString *parent = _LSUTISafeString((CFStringRef)CFArrayGetValueAtIndex(parents, j));
            if(parent == nil)
                continue;
            if(UTTypeEqual((__bridge CFStringRef)parent, (__bridge CFStringRef)targetUTI)) {
                found = true;
                break;
            }
            if(![visited containsObject:parent]) {
                [visited addObject:parent];
                [queue addObject:parent];
            }
        }
        CFRelease(parents);
        if(found)
            break;
    }

    return found;
}

CFStringRef UTTypeCreatePreferredIdentifierForTag(CFStringRef inTagClass,
	CFStringRef inTag, CFStringRef inConformingToUTI)
{
    if(inTagClass == NULL || inTag == NULL)
        return NULL;

    char tagCode = '?';
    const char *column = _LSColumnForTagClass(inTagClass, &tagCode);
    NSString *rawTag = _LSUTISafeString(inTag);
    NSString *normTag = _LSNormalizeTagForColumn(column, rawTag);
    if(normTag == nil || [normTag length] == 0)
        return NULL;

    CFArrayRef result = UTTypeCreateAllIdentifiersForTag(inTagClass,
        (__bridge CFStringRef)normTag, inConformingToUTI);
    if(result != NULL && CFArrayGetCount(result) > 0) {
        NSString *first = _LSUTISafeString((CFStringRef)CFArrayGetValueAtIndex(result, 0));
        CFRelease(result);
        return first != nil ? (__bridge_retained CFStringRef)[first copy] : NULL;
    }
    if(result != NULL)
        CFRelease(result);

    if(column == NULL)
        return NULL;

    NSString *confStr = inConformingToUTI ? _LSUTISafeString(inConformingToUTI) : nil;
    return _LSCreateDynamicUTI(tagCode, normTag, confStr);
}

CFArrayRef UTTypeCreateAllIdentifiersForTag(CFStringRef inTagClass,
	CFStringRef inTag, CFStringRef inConformingToUTI)
{
    if(inTagClass == NULL || inTag == NULL)
        return NULL;

    const char *column = _LSColumnForTagClass(inTagClass, NULL);
    if(column == NULL)
        return (__bridge_retained CFArrayRef)[NSMutableArray array];

    NSString *rawTag = _LSUTISafeString(inTag);
    NSString *normTag = _LSNormalizeTagForColumn(column, rawTag);
    if(normTag == nil || [normTag length] == 0)
        return (__bridge_retained CFArrayRef)[NSMutableArray array];

    _LSEnsureDBInitialized();

    sqlite3 *pDB = 0;
    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        return NULL;
    }

    NSString *sql = [NSString stringWithFormat:
        @"SELECT uti FROM types WHERE LOWER(%s) LIKE ? || ',%%' "
        @"OR LOWER(%s) LIKE '%%,' || ? "
        @"OR LOWER(%s) LIKE '%%,' || ? || ',%%' "
        @"OR LOWER(%s) = ?",
        column, column, column, column];
    const char *query = [sql UTF8String];
    sqlite3_stmt *stmt = NULL;

    if(sqlite3_prepare_v2(pDB, query, (int)strlen(query), &stmt, NULL) != SQLITE_OK) {
        sqlite3_close(pDB);
        return NULL;
    }

    NSString *matchTag = (strcmp(column, "extensions") == 0 || strcmp(column, "mimetypes") == 0)
        ? normTag : [normTag lowercaseString];
    const char *tag = [matchTag UTF8String];
    int taglen = (int)strlen(tag);

    if(sqlite3_bind_text(stmt, 1, tag, taglen, SQLITE_TRANSIENT) != SQLITE_OK
        || sqlite3_bind_text(stmt, 2, tag, taglen, SQLITE_TRANSIENT) != SQLITE_OK
        || sqlite3_bind_text(stmt, 3, tag, taglen, SQLITE_TRANSIENT) != SQLITE_OK
        || sqlite3_bind_text(stmt, 4, tag, taglen, SQLITE_TRANSIENT) != SQLITE_OK)
    {
        sqlite3_finalize(stmt);
        sqlite3_close(pDB);
        return NULL;
    }

    NSMutableArray *candidates = [NSMutableArray arrayWithCapacity:5];
    while(sqlite3_step(stmt) == SQLITE_ROW) {
        const unsigned char *raw = sqlite3_column_text(stmt, 0);
        if(raw == NULL)
            continue;
        NSString *u = [NSString stringWithUTF8String:(const char *)raw];
        if([u length] > 0 && ![candidates containsObject:u])
            [candidates addObject:u];
    }

    sqlite3_finalize(stmt);
    sqlite3_close(pDB);

    if(inConformingToUTI == NULL)
        return (__bridge_retained CFArrayRef)candidates;

    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:[candidates count]];
    for(NSString *uti in candidates) {
        if(UTTypeConformsTo((__bridge CFStringRef)uti, inConformingToUTI))
            [filtered addObject:uti];
    }
    return (__bridge_retained CFArrayRef)filtered;
}

CFArrayRef UTTypeCopyAllTagsWithClass(CFStringRef inUTI,
        CFStringRef inTagClass)
{
    if(inUTI == NULL || inTagClass == NULL)
        return NULL;

    char reqCode = '?';
    const char *column = _LSColumnForTagClass(inTagClass, &reqCode);
    if(column == NULL)
        return NULL;

    NSString *utiStr = _LSUTISafeString(inUTI);
    if(utiStr == nil || [utiStr length] == 0)
        return NULL;

    if([utiStr hasPrefix:@"dyn."]) {
        char dynCode = '?';
        NSString *dynTag = nil;
        if(_LSDecodeDynamicUTI(inUTI, &dynCode, &dynTag, NULL) && dynCode == reqCode && dynTag != nil)
            return (__bridge_retained CFArrayRef)[NSMutableArray arrayWithObject:dynTag];
        return NULL;
    }

    _LSEnsureDBInitialized();

    sqlite3 *pDB = 0;
    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        return NULL;
    }

    NSString *sql = [NSString stringWithFormat:@"SELECT %s FROM types WHERE uti = ?", column];
    const char *query = [sql UTF8String];
    sqlite3_stmt *stmt = NULL;

    if(sqlite3_prepare_v2(pDB, query, (int)strlen(query), &stmt, NULL) != SQLITE_OK) {
        sqlite3_close(pDB);
        return NULL;
    }

    const char *uti = [utiStr UTF8String];
    if(sqlite3_bind_text(stmt, 1, uti, (int)strlen(uti), SQLITE_TRANSIENT) != SQLITE_OK) {
        sqlite3_finalize(stmt);
        sqlite3_close(pDB);
        return NULL;
    }

    NSMutableArray *result = nil;
    if(sqlite3_step(stmt) == SQLITE_ROW) {
        const unsigned char *raw = sqlite3_column_text(stmt, 0);
        if(raw != NULL && raw[0] != '\0') {
            NSString *tagString = [NSString stringWithUTF8String:(const char *)raw];
            NSArray *tags = [tagString componentsSeparatedByString:@","];
            result = [NSMutableArray arrayWithCapacity:[tags count]];
            for(NSString *t in tags) {
                NSString *trimmed = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if([trimmed length] == 0)
                    continue;
                [result addObject:trimmed];
            }
            if([result count] == 0)
                result = nil;
        }
    }

    sqlite3_finalize(stmt);
    sqlite3_close(pDB);
    return result != nil ? (__bridge_retained CFArrayRef)result : NULL;
}

CFStringRef UTTypeCopyPreferredTagWithClass(CFStringRef inUTI,
	CFStringRef inTagClass)
{
    CFArrayRef tags = UTTypeCopyAllTagsWithClass(inUTI, inTagClass);
    CFStringRef result = NULL;
    if(tags != NULL) {
        if(CFArrayGetCount(tags) > 0) {
            NSString *first = _LSUTISafeString((CFStringRef)CFArrayGetValueAtIndex(tags, 0));
            if(first != nil)
                result = (__bridge_retained CFStringRef)[first copy];
        }
        CFRelease(tags);
    }
    return result;
}

// Not implemented yet
//CFStringRef UTCreateStringForOSType(OSType inOSType);
//OSType UTGetOSTypeFromString(CFStringRef inTag);

//CFDictionaryRef UTTypeCopyDeclaration(CFStringRef inUTI);
//CFURLRef UTTypeCopyDeclaringBundleURL(CFStringRef inUTI);
//CFStringRef UTTypeCopyDescription(CFStringRef inUTI);

