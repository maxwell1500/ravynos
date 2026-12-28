/*
 * ravynOS LaunchServices
 *
 * Copyright (C) 2021-2024 Zoe Knox <zoe@pixin.net>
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

#import <LaunchServices/LSAppRecord.h>
#import <Foundation/NSPlatform.h>
#import <CoreFoundation/CFString.h>
#import "UTTypes.h"
#ifdef _REWRITE_ME_
#include <xdgdesktopfile.h>
#endif

@implementation LSAppRecord

+appRecordWithURL:(NSURL *)appURL {
    return [[self alloc] initWithURL:appURL];
}

-initWithURL:(NSURL *)appURL {
    if(appURL == nil)
        return nil;

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *appPath = [appURL path];
    if(appPath == nil)
        return nil;

    NSDictionary *attributes = [fm fileAttributesAtPath:appPath traverseLink:NO];
    BOOL isDir = NO;
    BOOL exists = [fm fileExistsAtPath:appPath isDirectory:&isDir];

    self = [super init];
    if(self == nil)
        return nil;

    _version = 1;
    _URL = [appURL copy];
    _URLSchemes = nil;
    _documentTypes = nil;
    _arguments = nil;
    _lastModified = attributes ? [[attributes fileModificationDate] timeIntervalSince1970] : 0;

    if(exists && (isDir || [[attributes fileType] isEqualToString:NSFileTypeDirectory]))
        return [self initWithBundle:[NSBundle bundleWithPath:appPath]];

    if([[appURL pathExtension] caseInsensitiveCompare:@"desktop"] == NSOrderedSame)
        return [self initWithDesktopFile:appPath];

    if(!_name)
        _name = [appURL lastPathComponent];
    return self;
}

static NSArray *_LSStringArrayValue(id obj) {
    if([obj isKindOfClass:[NSArray class]]) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:[obj count]];
        for(id item in (NSArray *)obj) {
            if([item isKindOfClass:[NSString class]] && [(NSString *)item length] > 0)
                [out addObject:item];
        }
        return out;
    }
    if([obj isKindOfClass:[NSString class]] && [(NSString *)obj length] > 0)
        return [NSArray arrayWithObject:obj];
    return nil;
}

static NSString *_LSNormalizedBundleRole(id rawRole) {
    if(![rawRole isKindOfClass:[NSString class]])
        return @"Editor";
    NSString *trimmed = [(NSString *)rawRole stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if([trimmed length] == 0)
        return @"Editor";
    NSString *lower = [trimmed lowercaseString];
    if([lower isEqualToString:@"editor"]) return @"Editor";
    if([lower isEqualToString:@"viewer"]) return @"Viewer";
    if([lower isEqualToString:@"shell"]) return @"Shell";
    if([lower isEqualToString:@"none"]) return @"None";
    if([lower isEqualToString:@"qlgenerator"]) return @"QLGenerator";
    if([lower isEqualToString:@"mdimporter"]) return @"MDImporter";
    return trimmed;
}

-initWithBundle:(NSBundle *)app {
    if(app == nil)
        return nil;
    if(_version == 0) {
        self = [super init];
        if(self == nil)
            return nil;
        _version = 1;
        _URL = [[NSURL fileURLWithPath:[app bundlePath]] copy];
    }

    NSDictionary *info = [app infoDictionary];
    NSDictionary *loc = [app localizedInfoDictionary];

    _name = [loc objectForKey:@"CFBundleDisplayName"];
    if(!_name)
        _name = [info objectForKey:@"CFBundleDisplayName"];
    if(!_name)
        _name = [loc objectForKey:@"CFBundleName"];
    if(!_name)
        _name = [info objectForKey:@"CFBundleName"];
    if(!_name)
        _name = [info objectForKey:@"CFBundleExecutable"];
    if(!_name && _URL)
        _name = [[_URL lastPathComponent] stringByDeletingPathExtension];

    NSArray *rawDocTypes = [info objectForKey:@"CFBundleDocumentTypes"];
    if(rawDocTypes == nil)
        rawDocTypes = [loc objectForKey:@"CFBundleDocumentTypes"];

    if([rawDocTypes isKindOfClass:[NSArray class]]) {
        NSMutableArray *scannedDocTypes = [NSMutableArray arrayWithCapacity:[rawDocTypes count]];
        for(id entry in rawDocTypes) {
            if(![entry isKindOfClass:[NSDictionary class]])
                continue;
            NSMutableDictionary *docType = [entry mutableCopy];

            [docType setObject:_LSNormalizedBundleRole([docType objectForKey:@"CFBundleTypeRole"])
                        forKey:@"CFBundleTypeRole"];

            NSMutableArray *utis = [NSMutableArray array];
            NSArray *declared = _LSStringArrayValue([docType objectForKey:@"LSItemContentTypes"]);
            if(declared != nil) {
                for(NSString *u in declared) {
                    if(![utis containsObject:u])
                        [utis addObject:u];
                }
            }

            NSArray *extensions = _LSStringArrayValue([docType objectForKey:@"CFBundleTypeExtensions"]);
            if(extensions != nil) {
                [docType setObject:extensions forKey:@"CFBundleTypeExtensions"];
                for(NSString *ext in extensions) {
                    if([ext isEqualToString:@"*"])
                        continue;
                    CFStringRef uti = UTTypeCreatePreferredIdentifierForTag(
                        kUTTagClassFilenameExtension, (__bridge CFStringRef)ext, NULL);
                    if(uti != NULL) {
                        NSString *s = (__bridge_transfer NSString *)uti;
                        if([s length] > 0 && ![utis containsObject:s])
                            [utis addObject:s];
                    }
                }
            }

            NSArray *mimeTypes = _LSStringArrayValue([docType objectForKey:@"CFBundleTypeMIMETypes"]);
            if(mimeTypes != nil) {
                NSMutableArray *normMimes = [NSMutableArray arrayWithCapacity:[mimeTypes count]];
                for(NSString *rawMime in mimeTypes) {
                    NSString *mime = [[rawMime stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
                    if([mime length] == 0)
                        continue;
                    if(![normMimes containsObject:mime])
                        [normMimes addObject:mime];
                    if([mime isEqualToString:@"*"] || [mime isEqualToString:@"*/*"])
                        continue;
                    CFStringRef uti = UTTypeCreatePreferredIdentifierForTag(
                        kUTTagClassMIMEType, (__bridge CFStringRef)mime, NULL);
                    if(uti != NULL) {
                        NSString *s = (__bridge_transfer NSString *)uti;
                        if([s length] > 0 && ![utis containsObject:s])
                            [utis addObject:s];
                    }
                }
                [docType setObject:normMimes forKey:@"CFBundleTypeMIMETypes"];
            }

            if([utis count] > 0)
                [docType setObject:utis forKey:@"LSItemContentTypes"];

            [scannedDocTypes addObject:docType];
        }
        _documentTypes = scannedDocTypes;
    }

    NSArray *rawURLSchemes = [info objectForKey:@"CFBundleURLTypes"];
    if(rawURLSchemes == nil)
        rawURLSchemes = [loc objectForKey:@"CFBundleURLTypes"];
    if([rawURLSchemes isKindOfClass:[NSArray class]])
        _URLSchemes = [rawURLSchemes copy];

    return self;
}

-initWithDesktopFile:(NSString *)path {
    NSString *contents = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    if(contents == nil)
        return self;

    BOOL inDesktopEntry = NO;
    NSString *execLine = nil;
    NSString *mimeLine = nil;

    for(NSString *rawLine in [contents componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if([line length] == 0 || [line hasPrefix:@"#"])
            continue;
        if([line hasPrefix:@"["] && [line hasSuffix:@"]"]) {
            inDesktopEntry = [line isEqualToString:@"[Desktop Entry]"];
            continue;
        }
        if(!inDesktopEntry)
            continue;
        NSRange eq = [line rangeOfString:@"="];
        if(eq.location == NSNotFound)
            continue;
        NSString *key = [[line substringToIndex:eq.location]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *val = [[line substringFromIndex:eq.location + 1]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if([key isEqualToString:@"Name"] && _name == nil)
            _name = [val copy];
        else if([key isEqualToString:@"Exec"] && execLine == nil)
            execLine = val;
        else if([key isEqualToString:@"MimeType"] && mimeLine == nil)
            mimeLine = val;
    }

    if(execLine != nil && [execLine length] > 0) {
        NSMutableArray *components = [[execLine componentsSeparatedByCharactersInSet:
            [NSCharacterSet whitespaceCharacterSet]] mutableCopy];
        [components removeObject:@""];
        if([components count] > 0) {
            NSString *execPath = [components objectAtIndex:0];
            [components removeObjectAtIndex:0];
            _arguments = components;

            if(![execPath hasPrefix:@"/"]) {
                NSFileManager *fm = [NSFileManager defaultManager];
                NSDictionary *env = [[NSPlatform currentPlatform] environment];
                NSArray *paths = [[env objectForKey:@"PATH"] componentsSeparatedByString:@":"];
                for(NSString *entry in paths) {
                    NSString *cand = [entry stringByAppendingPathComponent:execPath];
                    if([fm fileExistsAtPath:cand]) {
                        execPath = cand;
                        break;
                    }
                }
            }
            if([execPath hasPrefix:@"/"])
                _URL = [NSURL fileURLWithPath:execPath];
        }
    }

    if(mimeLine != nil && [mimeLine length] > 0) {
        NSArray *mimes = [mimeLine componentsSeparatedByString:@";"];
        NSMutableArray *docTypes = [NSMutableArray array];
        for(NSString *rawMime in mimes) {
            NSString *mime = [[rawMime stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
            if([mime length] == 0)
                continue;
            CFStringRef uti = UTTypeCreatePreferredIdentifierForTag(
                kUTTagClassMIMEType, (__bridge CFStringRef)mime, NULL);
            if(uti != NULL) {
                NSMutableDictionary *aType = [NSMutableDictionary dictionaryWithCapacity:5];
                [aType setObject:mime forKey:@"CFBundleTypeName"];
                [aType setObject:@"Viewer" forKey:@"CFBundleTypeRole"];
                [aType setObject:@"Alternate" forKey:@"LSHandlerRank"];
                [aType setObject:[NSArray arrayWithObject:mime] forKey:@"CFBundleTypeMIMETypes"];
                [aType setObject:[NSArray arrayWithObject:(__bridge_transfer NSString *)uti]
                          forKey:@"LSItemContentTypes"];
                [docTypes addObject:aType];
            }
        }
        if([docTypes count] > 0)
            _documentTypes = docTypes;
    }

    return self;
}

-initWithCoder:(NSCoder *)coder {
    self = [super init];
    _version = [coder decodeIntForKey:@"version"];
    _name = [coder decodeObjectForKey:@"name"];
    _URL = [coder decodeObjectForKey:@"URL"];
    _URLSchemes = [coder decodeObjectForKey:@"URLSchemes"];
    _documentTypes = [coder decodeObjectForKey:@"documentTypes"];
    _arguments = [coder decodeObjectForKey:@"arguments"];
    _lastModified = [coder decodeDoubleForKey:@"modified"];
    return self;
}

-(void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeInt:_version forKey:@"version"];
    [coder encodeObject:_name forKey:@"name"];
    [coder encodeObject:_URL forKey:@"URL"];
    [coder encodeObject:_URLSchemes forKey:@"URLSchemes"];
    [coder encodeObject:_documentTypes forKey:@"documentTypes"];
    [coder encodeObject:_arguments forKey:@"arguments"];
    [coder encodeDouble:_lastModified forKey:@"modified"];
}

-(void)setVersion:(int)version {
    _version = version;
}

-(void)setName:(NSString *)name {
    _name = [name copy];
}

-(void)setURL:(NSURL *)URL {
    _URL = [URL copy];
}

-(void)setURLSchemes:(NSArray *)schemes {
    _URLSchemes = [schemes copy];
}

-(void)setDocumentTypes:(NSArray *)documentTypes {
    _documentTypes = [documentTypes copy];
}

-(void)setArguments:(NSArray *)arguments {
    _arguments = [arguments copy];
}

-(void)setModificationDate:(NSDate *)date {
    _lastModified = [date timeIntervalSince1970];
}

-(int)version {
    return _version;
}

-(NSString *)name {
    return _name;
}

-(NSURL *)URL {
    return _URL;
}

-(NSArray *)URLSchemes {
    return _URLSchemes;
}

-(NSArray *)documentTypes {
    return _documentTypes;
}

-(NSArray *)arguments {
    return _arguments;
}

-(NSDate *)modificationDate {
    return [NSDate dateWithTimeIntervalSince1970:_lastModified];
}

-(NSString *)description {
    return [NSString stringWithFormat:@"<%@ 0x%08x> %@ %@ %@", [self class], self, _URL, _name, [NSDate dateWithTimeIntervalSince1970:_lastModified]];
}

@end
