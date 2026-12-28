/* Copyright (c) 2006-2007 Christopher J. W. Lloyd

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import <Foundation/NSHTTPCookieStorage.h>
#import <Foundation/NSHTTPCookie.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSData.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSEnumerator.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSLock.h>
#import <Foundation/NSNotificationCenter.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSPropertyList.h>
#import <Foundation/NSString.h>
#import <Foundation/NSURL.h>

NSString * const NSHTTPCookieManagerCookiesChangedNotification = @"NSHTTPCookieManagerCookiesChangedNotification";
NSString * const NSHTTPCookieManagerAcceptPolicyChangedNotification = @"NSHTTPCookieManagerAcceptPolicyChangedNotification";

static NSHTTPCookieStorage *_sharedCookieStorage = nil;
static NSMutableArray *_storedCookies = nil;
static NSHTTPCookieAcceptPolicy _acceptPolicy = NSHTTPCookieAcceptPolicyAlways;
static NSRecursiveLock *_cookieLock = nil;
static NSString *_cookieFilePath = nil;

static BOOL cookieIsExpired(NSHTTPCookie *cookie, NSDate *now) {
   NSDate *exp = [cookie expiresDate];
   if (exp == nil)
    return NO;
   return ([exp compare:now] != NSOrderedDescending);
}

static BOOL cookieSameIdentity(NSHTTPCookie *a, NSHTTPCookie *b) {
   if (a == b)
    return YES;
   NSString *nameA = [a name];
   NSString *nameB = [b name];
   NSString *domA = [[a domain] lowercaseString];
   NSString *domB = [[b domain] lowercaseString];
   NSString *pathA = [a path];
   NSString *pathB = [b path];
   return [nameA isEqualToString:nameB] &&
          [domA isEqualToString:domB] &&
          [pathA isEqualToString:pathB];
}

static BOOL domainMatchesCookie(NSString *host, NSString *cookieDomain) {
   if (host == nil || cookieDomain == nil)
    return NO;
   NSString *h = [host lowercaseString];
   NSString *d = [cookieDomain lowercaseString];
   if ([d length] == 0 || [h length] == 0)
    return NO;
   if ([d hasPrefix:@"."]) {
    NSString *bare = [d substringFromIndex:1];
    return [h isEqualToString:bare] || [h hasSuffix:d];
   }
   return [h isEqualToString:d];
}

static BOOL pathMatchesCookie(NSString *requestPath, NSString *cookiePath) {
   if (cookiePath == nil || [cookiePath length] == 0)
    cookiePath = @"/";
   if (requestPath == nil || [requestPath length] == 0)
    requestPath = @"/";
   if ([requestPath isEqualToString:cookiePath])
    return YES;
   if ([requestPath hasPrefix:cookiePath]) {
    if ([cookiePath hasSuffix:@"/"])
     return YES;
    if ([requestPath length] > [cookiePath length] &&
        [requestPath characterAtIndex:[cookiePath length]] == '/')
     return YES;
   }
   return NO;
}

static BOOL sameMainDocumentDomain(NSString *urlHost, NSString *mainHost) {
   if (urlHost == nil || mainHost == nil)
    return YES;
   NSString *u = [urlHost lowercaseString];
   NSString *m = [mainHost lowercaseString];
   if ([u isEqualToString:m])
    return YES;
   if ([u hasSuffix:[@"." stringByAppendingString:m]])
    return YES;
   if ([m hasSuffix:[@"." stringByAppendingString:u]])
    return YES;
   return NO;
}

static NSInteger compareCookiesByPathLength(id a, id b, void *context) {
   NSUInteger lenA = [[(NSHTTPCookie *)a path] length];
   NSUInteger lenB = [[(NSHTTPCookie *)b path] length];
   if (lenA > lenB)
    return NSOrderedAscending;
   if (lenA < lenB)
    return NSOrderedDescending;
   return NSOrderedSame;
}

static NSDictionary *plistDictionaryForCookie(NSHTTPCookie *cookie) {
   NSDictionary *props = [cookie properties];
   NSMutableDictionary *serialized = [NSMutableDictionary dictionaryWithCapacity:[props count]];
   NSEnumerator *e = [props keyEnumerator];
   id key;
   while ((key = [e nextObject]) != nil) {
    id val = [props objectForKey:key];
    if ([val isKindOfClass:[NSDate class]]) {
     [serialized setObject:[NSNumber numberWithDouble:[(NSDate *)val timeIntervalSinceReferenceDate]] forKey:key];
    } else if ([val isKindOfClass:[NSURL class]]) {
     [serialized setObject:[(NSURL *)val absoluteString] forKey:key];
    } else if ([val isKindOfClass:[NSString class]] || [val isKindOfClass:[NSNumber class]] ||
               [val isKindOfClass:[NSArray class]] || [val isKindOfClass:[NSDictionary class]] ||
               [val isKindOfClass:[NSData class]]) {
     [serialized setObject:val forKey:key];
    } else {
     [serialized setObject:[val description] forKey:key];
    }
   }
   return serialized;
}

@implementation NSHTTPCookieStorage

+(void)initialize {
   if (self == [NSHTTPCookieStorage class]) {
    _cookieLock = [[NSRecursiveLock alloc] init];
   }
}

-(NSString *)_storagePath {
   if (_cookieFilePath == nil) {
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Cookies"];
    _cookieFilePath = [[dir stringByAppendingPathComponent:@"Cookies.binarycookies.plist"] retain];
   }
   return _cookieFilePath;
}

-(void)_purgeExpiredCookiesLocked {
   NSDate *now = [NSDate date];
   NSInteger i = (NSInteger)[_storedCookies count] - 1;
   while (i >= 0) {
    NSHTTPCookie *c = [_storedCookies objectAtIndex:(NSUInteger)i];
    if (cookieIsExpired(c, now))
     [_storedCookies removeObjectAtIndex:(NSUInteger)i];
    i--;
   }
}

-(void)_loadCookiesLocked {
   if (_storedCookies == nil)
    _storedCookies = [[NSMutableArray alloc] init];
   else
    [_storedCookies removeAllObjects];

   NSString *path = [self _storagePath];
   NSData *data = [NSData dataWithContentsOfFile:path];
   if (data == nil || [data length] == 0)
    return;

   id plist = [NSPropertyListSerialization propertyListFromData:data
                                               mutabilityOption:NSPropertyListMutableContainersAndLeaves
                                                         format:NULL
                                               errorDescription:NULL];
   if (![plist isKindOfClass:[NSArray class]])
    return;

   NSDate *now = [NSDate date];
   NSEnumerator *e = [(NSArray *)plist objectEnumerator];
   id item;
   while ((item = [e nextObject]) != nil) {
    if (![item isKindOfClass:[NSDictionary class]])
     continue;
    NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:(NSDictionary *)item];
    if (cookie != nil && !cookieIsExpired(cookie, now))
     [_storedCookies addObject:cookie];
   }
}

-(void)_saveCookiesLocked {
   NSString *path = [self _storagePath];
   NSString *dir = [path stringByDeletingLastPathComponent];
   [[NSFileManager defaultManager] createDirectoryAtPath:dir
                             withIntermediateDirectories:YES
                                              attributes:nil
                                                   error:NULL];

   NSDate *now = [NSDate date];
   NSMutableArray *toPersist = [NSMutableArray array];
   NSEnumerator *e = [_storedCookies objectEnumerator];
   NSHTTPCookie *cookie;
   while ((cookie = [e nextObject]) != nil) {
    if (![cookie isSessionOnly] && !cookieIsExpired(cookie, now))
     [toPersist addObject:plistDictionaryForCookie(cookie)];
   }

   NSData *data = [NSPropertyListSerialization dataFromPropertyList:toPersist
                                                             format:NSPropertyListXMLFormat_v1_0
                                                   errorDescription:NULL];
   if (data != nil)
    [data writeToFile:path atomically:YES];
}

+(NSHTTPCookieStorage *)sharedHTTPCookieStorage {
   [_cookieLock lock];
   if (_sharedCookieStorage == nil) {
    _sharedCookieStorage = [[NSHTTPCookieStorage alloc] init];
    [_sharedCookieStorage _loadCookiesLocked];
   }
   [_cookieLock unlock];
   return _sharedCookieStorage;
}

-(NSHTTPCookieAcceptPolicy)cookieAcceptPolicy {
   [_cookieLock lock];
   NSHTTPCookieAcceptPolicy policy = _acceptPolicy;
   [_cookieLock unlock];
   return policy;
}

-(void)setCookieAcceptPolicy:(NSHTTPCookieAcceptPolicy)value {
   BOOL changed = NO;
   [_cookieLock lock];
   if (_acceptPolicy != value) {
    _acceptPolicy = value;
    changed = YES;
   }
   [_cookieLock unlock];
   if (changed) {
    [[NSNotificationCenter defaultCenter] postNotificationName:NSHTTPCookieManagerAcceptPolicyChangedNotification
                                                        object:self];
   }
}

-(NSArray *)cookies {
   [_cookieLock lock];
   [self _purgeExpiredCookiesLocked];
   NSArray *result = [NSArray arrayWithArray:_storedCookies];
   [_cookieLock unlock];
   return result;
}

-(NSArray *)cookiesForURL:(NSURL *)url {
   if (url == nil)
    return [NSArray array];

   NSString *host = [[url host] lowercaseString];
   if ([host length] == 0)
    return [NSArray array];

   NSString *scheme = [[url scheme] lowercaseString];
   BOOL isSecureURL = [scheme isEqualToString:@"https"] || [scheme isEqualToString:@"wss"];
   NSString *path = [url path];
   if ([path length] == 0)
    path = @"/";

   NSNumber *urlPort = [url port];
   NSInteger portNum = (urlPort != nil) ? [urlPort integerValue] : (isSecureURL ? 443 : 80);

   NSMutableArray *matches = [NSMutableArray array];
   NSDate *now = [NSDate date];

   [_cookieLock lock];
   [self _purgeExpiredCookiesLocked];
   NSEnumerator *e = [_storedCookies objectEnumerator];
   NSHTTPCookie *cookie;
   while ((cookie = [e nextObject]) != nil) {
    if (cookieIsExpired(cookie, now))
     continue;
    if ([cookie isSecure] && !isSecureURL)
     continue;
    if (!domainMatchesCookie(host, [cookie domain]))
     continue;
    if (!pathMatchesCookie(path, [cookie path]))
     continue;
    NSArray *ports = [cookie portList];
    if (ports != nil && [ports count] > 0) {
     if (![ports containsObject:[NSNumber numberWithInteger:portNum]])
      continue;
    }
    [matches addObject:cookie];
   }
   [_cookieLock unlock];

   [matches sortUsingFunction:compareCookiesByPathLength context:NULL];
   return matches;
}

-(BOOL)_storeCookieLocked:(NSHTTPCookie *)cookie {
   if (cookie == nil)
    return NO;

   NSInteger idx = -1;
   NSUInteger count = [_storedCookies count];
   for (NSUInteger i = 0; i < count; i++) {
    if (cookieSameIdentity([_storedCookies objectAtIndex:i], cookie)) {
     idx = (NSInteger)i;
     break;
    }
   }

   BOOL expired = cookieIsExpired(cookie, [NSDate date]);
   BOOL changed = NO;
   if (idx >= 0) {
    if (expired) {
     [_storedCookies removeObjectAtIndex:(NSUInteger)idx];
    } else {
     [_storedCookies replaceObjectAtIndex:(NSUInteger)idx withObject:cookie];
    }
    changed = YES;
   } else if (!expired) {
    [_storedCookies addObject:cookie];
    changed = YES;
   }
   return changed;
}

-(void)setCookie:(NSHTTPCookie *)value {
   if (value == nil)
    return;

   BOOL changed = NO;
   [_cookieLock lock];
   if (_acceptPolicy != NSHTTPCookieAcceptPolicyNever) {
    changed = [self _storeCookieLocked:value];
    if (changed)
     [self _saveCookiesLocked];
   }
   [_cookieLock unlock];

   if (changed) {
    [[NSNotificationCenter defaultCenter] postNotificationName:NSHTTPCookieManagerCookiesChangedNotification
                                                        object:self];
   }
}

-(void)setCookies:(NSArray *)cookies forURL:(NSURL *)url mainDocumentURL:(NSURL *)mainDocumentURL {
   if (cookies == nil || [cookies count] == 0)
    return;

   BOOL changed = NO;
   [_cookieLock lock];
   if (_acceptPolicy == NSHTTPCookieAcceptPolicyNever) {
    [_cookieLock unlock];
    return;
   }
   if (_acceptPolicy == NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain &&
       url != nil && mainDocumentURL != nil &&
       !sameMainDocumentDomain([url host], [mainDocumentURL host])) {
    [_cookieLock unlock];
    return;
   }

   NSString *urlHost = [[url host] lowercaseString];
   NSEnumerator *e = [cookies objectEnumerator];
   NSHTTPCookie *cookie;
   while ((cookie = [e nextObject]) != nil) {
    if (![cookie isKindOfClass:[NSHTTPCookie class]])
     continue;
    if ([urlHost length] > 0 && !domainMatchesCookie(urlHost, [cookie domain]))
     continue;
    if ([self _storeCookieLocked:cookie])
     changed = YES;
   }

   if (changed)
    [self _saveCookiesLocked];
   [_cookieLock unlock];

   if (changed) {
    [[NSNotificationCenter defaultCenter] postNotificationName:NSHTTPCookieManagerCookiesChangedNotification
                                                        object:self];
   }
}

-(void)deleteCookie:(NSHTTPCookie *)value {
   if (value == nil)
    return;

   BOOL changed = NO;
   [_cookieLock lock];
   NSInteger i = (NSInteger)[_storedCookies count] - 1;
   while (i >= 0) {
    if (cookieSameIdentity([_storedCookies objectAtIndex:(NSUInteger)i], value)) {
     [_storedCookies removeObjectAtIndex:(NSUInteger)i];
     changed = YES;
    }
    i--;
   }
   if (changed)
    [self _saveCookiesLocked];
   [_cookieLock unlock];

   if (changed) {
    [[NSNotificationCenter defaultCenter] postNotificationName:NSHTTPCookieManagerCookiesChangedNotification
                                                        object:self];
   }
}

@end
