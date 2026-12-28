/* Copyright (c) 2006-2007 Christopher J. W. Lloyd

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import <Foundation/NSHTTPCookie.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSCharacterSet.h>
#import <Foundation/NSCoder.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSEnumerator.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSString.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSRaise.h>
#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

NSString * const NSHTTPCookieSecure = @"Secure";
NSString * const NSHTTPCookieDiscard = @"Discard";
NSString * const NSHTTPCookieExpires = @"Expires";
NSString * const NSHTTPCookieMaximumAge = @"Max-Age";
NSString * const NSHTTPCookieOriginURL = @"OriginURL";

NSString * const NSHTTPCookieVersion = @"Version";
NSString * const NSHTTPCookieDomain = @"Domain";
NSString * const NSHTTPCookiePath = @"Path";
NSString * const NSHTTPCookieName = @"Name";
NSString * const NSHTTPCookiePort = @"Port";
NSString * const NSHTTPCookieValue = @"Value";

NSString * const NSHTTPCookieComment = @"Comment";
NSString * const NSHTTPCookieCommentURL = @"CommentURL";

static NSString * const kNSHTTPCookieHttpOnlyKey = @"HttpOnly";

static BOOL cookieBoolValue(id value) {
   if (value == nil)
    return NO;
   if ([value isKindOfClass:[NSNumber class]])
    return [value boolValue];
   if ([value isKindOfClass:[NSString class]]) {
    NSString *lower = [[(NSString *)value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    return [lower isEqualToString:@"true"] || [lower isEqualToString:@"yes"] || [lower isEqualToString:@"1"];
   }
   return NO;
}

static int parseMonthName(const char *s) {
   static const char *months[] = {
    "jan", "feb", "mar", "apr", "may", "jun",
    "jul", "aug", "sep", "oct", "nov", "dec"
   };
   char buf[4];
   for (int i = 0; i < 3; i++) {
    if (s[i] == '\0') return -1;
    buf[i] = (char)tolower((unsigned char)s[i]);
   }
   buf[3] = '\0';
   for (int i = 0; i < 12; i++) {
    if (strcmp(buf, months[i]) == 0)
     return i;
   }
   return -1;
}

static NSDate *parseHTTPDate(NSString *dateString) {
   if (dateString == nil)
    return nil;
   NSString *trimmed = [dateString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
   if ([trimmed length] == 0)
    return nil;

   const char *str = [trimmed UTF8String];
   if (str == NULL)
    return nil;

   // Skip optional weekday name (e.g., "Sun, " or "Sunday, " or "Sun ")
   const char *p = str;
   while (*p && isalpha((unsigned char)*p))
    p++;
   if (p != str) {
    if (*p == ',')
     p++;
    while (*p == ' ' || *p == '\t')
     p++;
   } else {
    p = str;
   }

   struct tm tmVal;
   memset(&tmVal, 0, sizeof(tmVal));
   int day = -1, month = -1, year = -1, hour = -1, minute = -1, second = -1;

   if (isdigit((unsigned char)*p)) {
    // IMF-fixdate / RFC 850: "06 Nov 1994 08:49:37 GMT" or "06-Nov-94 08:49:37 GMT"
    char *endptr = NULL;
    day = (int)strtol(p, &endptr, 10);
    p = endptr;
    while (*p == ' ' || *p == '-' || *p == '\t')
     p++;
    if (isalpha((unsigned char)p[0]) && isalpha((unsigned char)p[1]) && isalpha((unsigned char)p[2])) {
     month = parseMonthName(p);
     p += 3;
     while (*p && isalpha((unsigned char)*p))
      p++;
    }
    while (*p == ' ' || *p == '-' || *p == '\t')
     p++;
    if (isdigit((unsigned char)*p)) {
     year = (int)strtol(p, &endptr, 10);
     if (endptr - p <= 2) {
      // RFC 6265 section 5.1.1 two-digit year rule
      year += (year >= 70) ? 1900 : 2000;
     }
     p = endptr;
    }
    while (*p == ' ' || *p == '\t')
     p++;
    if (sscanf(p, "%d:%d:%d", &hour, &minute, &second) != 3)
     return nil;
   } else if (isalpha((unsigned char)p[0]) && isalpha((unsigned char)p[1]) && isalpha((unsigned char)p[2])) {
    // asctime format: "Nov  6 08:49:37 1994"
    month = parseMonthName(p);
    p += 3;
    while (*p == ' ' || *p == '\t')
     p++;
    if (!isdigit((unsigned char)*p))
     return nil;
    char *endptr = NULL;
    day = (int)strtol(p, &endptr, 10);
    p = endptr;
    while (*p == ' ' || *p == '\t')
     p++;
    if (sscanf(p, "%d:%d:%d %d", &hour, &minute, &second, &year) != 4)
     return nil;
   } else {
    return nil;
   }

   if (day < 1 || day > 31 || month < 0 || month > 11 || year < 1601 ||
       hour < 0 || hour > 23 || minute < 0 || minute > 59 || second < 0 || second > 60)
    return nil;

   tmVal.tm_mday = day;
   tmVal.tm_mon = month;
   tmVal.tm_year = year - 1900;
   tmVal.tm_hour = hour;
   tmVal.tm_min = minute;
   tmVal.tm_sec = second;

   time_t t = timegm(&tmVal);
   if (t == (time_t)-1)
    return nil;

   return [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)t];
}

static BOOL isIPAddressHost(NSString *host) {
   if (host == nil || [host length] == 0)
    return NO;
   if ([host rangeOfString:@":"].location != NSNotFound)
    return YES; // IPv6 literal
   NSArray *parts = [host componentsSeparatedByString:@"."];
   if ([parts count] != 4)
    return NO;
   for (NSUInteger i = 0; i < 4; i++) {
    NSString *part = [parts objectAtIndex:i];
    NSUInteger len = [part length];
    if (len == 0 || len > 3)
     return NO;
    for (NSUInteger j = 0; j < len; j++) {
     unichar ch = [part characterAtIndex:j];
     if (ch < '0' || ch > '9')
      return NO;
    }
    if ([part integerValue] > 255)
     return NO;
   }
   return YES;
}

static BOOL domainMatchesHost(NSString *cookieDomain, NSString *host) {
   if (cookieDomain == nil || host == nil)
    return NO;
   NSString *dom = [cookieDomain lowercaseString];
   if ([dom hasPrefix:@"."])
    dom = [dom substringFromIndex:1];
   NSString *h = [host lowercaseString];
   if ([dom length] == 0 || [h length] == 0)
    return NO;
   if ([h isEqualToString:dom])
    return YES;
   if (isIPAddressHost(h))
    return NO;
   NSString *dotDom = [@"." stringByAppendingString:dom];
   return [h hasSuffix:dotDom];
}

static NSString *defaultCookiePathForURL(NSURL *url) {
   NSString *uriPath = [url path];
   if (uriPath == nil || [uriPath length] == 0 || ![uriPath hasPrefix:@"/"])
    return @"/";
   NSRange lastSlash = [uriPath rangeOfString:@"/" options:NSBackwardsSearch];
   if (lastSlash.location == NSNotFound || lastSlash.location == 0)
    return @"/";
   return [uriPath substringToIndex:lastSlash.location];
}

static NSArray *splitSetCookieHeaderString(NSString *headerValue) {
   if (headerValue == nil || [headerValue length] == 0)
    return [NSArray array];

   NSMutableArray *result = [NSMutableArray array];
   NSUInteger len = [headerValue length];
   NSUInteger start = 0;

   for (NSUInteger i = 0; i < len; i++) {
    if ([headerValue characterAtIndex:i] == ',') {
     // Check if this comma begins a new cookie ("name=value") or sits inside an Expires date.
     NSUInteger j = i + 1;
     while (j < len && ([headerValue characterAtIndex:j] == ' ' || [headerValue characterAtIndex:j] == '\t'))
      j++;

     BOOL looksLikeNewCookie = NO;
     BOOL sawNonToken = NO;
     for (NSUInteger k = j; k < len; k++) {
      unichar ch = [headerValue characterAtIndex:k];
      if (ch == '=') {
       if (k > j && !sawNonToken)
        looksLikeNewCookie = YES;
       break;
      }
      if (ch == ';' || ch == ',')
       break;
      if (ch <= ' ' || ch >= 0x7f) {
       sawNonToken = YES;
      }
     }

     if (looksLikeNewCookie) {
      NSString *piece = [[headerValue substringWithRange:NSMakeRange(start, i - start)]
                         stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
      if ([piece length] > 0)
       [result addObject:piece];
      start = i + 1;
     }
    }
   }

   NSString *tail = [[headerValue substringFromIndex:start]
                     stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
   if ([tail length] > 0)
    [result addObject:tail];

   return result;
}

@implementation NSHTTPCookie

+(NSArray *)cookiesWithResponseHeaderFields:(NSDictionary *)headerFields forURL:(NSURL *)url {
   if (headerFields == nil)
    return [NSArray array];

   NSMutableArray *rawHeaders = [NSMutableArray array];
   NSEnumerator *keyEnum = [headerFields keyEnumerator];
   NSString *key;
   while ((key = [keyEnum nextObject]) != nil) {
    if ([key isKindOfClass:[NSString class]] && [[key lowercaseString] isEqualToString:@"set-cookie"]) {
     id val = [headerFields objectForKey:key];
     if ([val isKindOfClass:[NSString class]]) {
      [rawHeaders addObjectsFromArray:splitSetCookieHeaderString((NSString *)val)];
     } else if ([val isKindOfClass:[NSArray class]]) {
      NSEnumerator *arrEnum = [(NSArray *)val objectEnumerator];
      id item;
      while ((item = [arrEnum nextObject]) != nil) {
       if ([item isKindOfClass:[NSString class]])
        [rawHeaders addObjectsFromArray:splitSetCookieHeaderString((NSString *)item)];
      }
     }
    }
   }

   NSMutableArray *cookies = [NSMutableArray array];
   NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
   NSString *urlHost = [[url host] lowercaseString];

   NSEnumerator *hdrEnum = [rawHeaders objectEnumerator];
   NSString *header;
   while ((header = [hdrEnum nextObject]) != nil) {
    NSArray *parts = [header componentsSeparatedByString:@";"];
    if ([parts count] == 0)
     continue;

    NSString *nameValue = [[parts objectAtIndex:0] stringByTrimmingCharactersInSet:ws];
    NSRange eqRange = [nameValue rangeOfString:@"="];
    if (eqRange.location == NSNotFound || eqRange.location == 0)
     continue;

    NSString *name = [[nameValue substringToIndex:eqRange.location] stringByTrimmingCharactersInSet:ws];
    NSString *value = [[nameValue substringFromIndex:eqRange.location + 1] stringByTrimmingCharactersInSet:ws];
    if ([name length] == 0)
     continue;

    NSMutableDictionary *props = [NSMutableDictionary dictionary];
    [props setObject:name forKey:NSHTTPCookieName];
    [props setObject:value forKey:NSHTTPCookieValue];
    if (url != nil)
     [props setObject:url forKey:NSHTTPCookieOriginURL];

    NSString *domain = nil;
    NSString *path = nil;
    NSDate *expiresDate = nil;
    BOOL hasMaxAge = NO;
    NSDate *maxAgeExpires = nil;
    BOOL reject = NO;

    NSUInteger partCount = [parts count];
    for (NSUInteger i = 1; i < partCount; i++) {
     NSString *av = [[parts objectAtIndex:i] stringByTrimmingCharactersInSet:ws];
     if ([av length] == 0)
      continue;

     NSRange avEq = [av rangeOfString:@"="];
     NSString *attrName;
     NSString *attrVal = @"";
     if (avEq.location == NSNotFound) {
      attrName = [av lowercaseString];
     } else {
      attrName = [[[av substringToIndex:avEq.location] stringByTrimmingCharactersInSet:ws] lowercaseString];
      attrVal = [[av substringFromIndex:avEq.location + 1] stringByTrimmingCharactersInSet:ws];
     }

     if ([attrName isEqualToString:@"expires"]) {
      NSDate *parsed = parseHTTPDate(attrVal);
      if (parsed != nil)
       expiresDate = parsed;
     } else if ([attrName isEqualToString:@"max-age"]) {
      if ([attrVal length] > 0) {
       const char *cstr = [attrVal UTF8String];
       char *endp = NULL;
       long long secs = strtoll(cstr, &endp, 10);
       if (endp != cstr && *endp == '\0') {
        hasMaxAge = YES;
        [props setObject:[NSString stringWithFormat:@"%lld", secs] forKey:NSHTTPCookieMaximumAge];
        if (secs <= 0)
         maxAgeExpires = [NSDate dateWithTimeIntervalSince1970:0];
        else
         maxAgeExpires = [NSDate dateWithTimeIntervalSinceNow:(NSTimeInterval)secs];
       }
      }
     } else if ([attrName isEqualToString:@"domain"]) {
      if ([attrVal length] > 0) {
       NSString *dom = [attrVal lowercaseString];
       while ([dom hasPrefix:@"."])
        dom = [dom substringFromIndex:1];
       if ([dom length] > 0) {
        if (urlHost != nil && [urlHost length] > 0 && !domainMatchesHost(dom, urlHost)) {
         reject = YES;
         break;
        }
        domain = [@"." stringByAppendingString:dom];
       }
      }
     } else if ([attrName isEqualToString:@"path"]) {
      if ([attrVal hasPrefix:@"/"])
       path = attrVal;
     } else if ([attrName isEqualToString:@"secure"]) {
      [props setObject:@"TRUE" forKey:NSHTTPCookieSecure];
     } else if ([attrName isEqualToString:@"httponly"]) {
      [props setObject:@"TRUE" forKey:kNSHTTPCookieHttpOnlyKey];
     } else if ([attrName isEqualToString:@"version"]) {
      if ([attrVal length] > 0)
       [props setObject:attrVal forKey:NSHTTPCookieVersion];
     } else if ([attrName isEqualToString:@"comment"]) {
      [props setObject:attrVal forKey:NSHTTPCookieComment];
     } else if ([attrName isEqualToString:@"commenturl"]) {
      [props setObject:attrVal forKey:NSHTTPCookieCommentURL];
     } else if ([attrName isEqualToString:@"discard"]) {
      [props setObject:@"TRUE" forKey:NSHTTPCookieDiscard];
     } else if ([attrName isEqualToString:@"port"]) {
      if ([attrVal length] > 0)
       [props setObject:attrVal forKey:NSHTTPCookiePort];
     }
    }

    if (reject)
     continue;

    if (domain == nil) {
     if (urlHost == nil || [urlHost length] == 0)
      continue;
     domain = urlHost;
    }
    [props setObject:domain forKey:NSHTTPCookieDomain];

    if (path == nil)
     path = (url != nil) ? defaultCookiePathForURL(url) : @"/";
    [props setObject:path forKey:NSHTTPCookiePath];

    NSDate *finalExpires = hasMaxAge ? maxAgeExpires : expiresDate;
    if (finalExpires != nil) {
     [props setObject:finalExpires forKey:NSHTTPCookieExpires];
    } else if ([props objectForKey:NSHTTPCookieDiscard] == nil) {
     [props setObject:@"TRUE" forKey:NSHTTPCookieDiscard];
    }

    NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:props];
    if (cookie != nil)
     [cookies addObject:cookie];
   }

   return cookies;
}

+(NSDictionary *)requestHeaderFieldsWithCookies:(NSArray *)cookies {
   if (cookies == nil || [cookies count] == 0)
    return [NSDictionary dictionary];

   NSMutableString *cookieHeader = [NSMutableString string];
   NSEnumerator *e = [cookies objectEnumerator];
   NSHTTPCookie *cookie;
   BOOL first = YES;

   while ((cookie = [e nextObject]) != nil) {
    NSString *name = [cookie name];
    NSString *value = [cookie value];
    if ([name length] == 0)
     continue;
    if (!first)
     [cookieHeader appendString:@"; "];
    [cookieHeader appendString:name];
    [cookieHeader appendString:@"="];
    if (value != nil)
     [cookieHeader appendString:value];
    first = NO;
   }

   if ([cookieHeader length] == 0)
    return [NSDictionary dictionary];

   return [NSDictionary dictionaryWithObject:cookieHeader forKey:@"Cookie"];
}

+cookieWithProperties:(NSDictionary *)properties {
   return [[[self alloc] initWithProperties:properties] autorelease];
}

-initWithProperties:(NSDictionary *)properties {
   if (properties == nil) {
    [self release];
    return nil;
   }

   NSString *name = [properties objectForKey:NSHTTPCookieName];
   NSString *value = [properties objectForKey:NSHTTPCookieValue];
   NSString *path = [properties objectForKey:NSHTTPCookiePath];
   NSString *domain = [properties objectForKey:NSHTTPCookieDomain];
   id originURL = [properties objectForKey:NSHTTPCookieOriginURL];

   if (![name isKindOfClass:[NSString class]] || [name length] == 0 ||
       ![value isKindOfClass:[NSString class]] ||
       ![path isKindOfClass:[NSString class]] || [path length] == 0) {
    [self release];
    return nil;
   }

   NSMutableDictionary *normalized = [properties mutableCopy];

   if (![domain isKindOfClass:[NSString class]] || [domain length] == 0) {
    NSURL *origin = [originURL isKindOfClass:[NSURL class]] ? originURL :
                    ([originURL isKindOfClass:[NSString class]] ? [NSURL URLWithString:originURL] : nil);
    domain = [origin host];
    if ([domain length] == 0) {
     [normalized release];
     [self release];
     return nil;
    }
   }
   [normalized setObject:[domain lowercaseString] forKey:NSHTTPCookieDomain];

   id expiresVal = [normalized objectForKey:NSHTTPCookieExpires];
   if (expiresVal == nil) {
    id maxAgeVal = [normalized objectForKey:NSHTTPCookieMaximumAge];
    if (maxAgeVal != nil) {
     NSTimeInterval secs = [maxAgeVal doubleValue];
     NSDate *exp = (secs <= 0.0) ? [NSDate dateWithTimeIntervalSince1970:0] : [NSDate dateWithTimeIntervalSinceNow:secs];
     [normalized setObject:exp forKey:NSHTTPCookieExpires];
    }
   } else if ([expiresVal isKindOfClass:[NSNumber class]]) {
    [normalized setObject:[NSDate dateWithTimeIntervalSinceReferenceDate:[expiresVal doubleValue]]
                   forKey:NSHTTPCookieExpires];
   } else if ([expiresVal isKindOfClass:[NSString class]]) {
    NSDate *parsed = parseHTTPDate((NSString *)expiresVal);
    if (parsed != nil)
     [normalized setObject:parsed forKey:NSHTTPCookieExpires];
   }

   if ([normalized objectForKey:NSHTTPCookieExpires] == nil &&
       [normalized objectForKey:NSHTTPCookieDiscard] == nil) {
    [normalized setObject:@"TRUE" forKey:NSHTTPCookieDiscard];
   }

   _properties = [[NSDictionary alloc] initWithDictionary:normalized];
   [normalized release];
   return self;
}

-(void)dealloc {
   [_properties release];
   [super dealloc];
}

-copyWithZone:(NSZone *)zone {
   return [self retain];
}

-initWithCoder:(NSCoder *)coder {
   NSDictionary *props = nil;
   if ([coder allowsKeyedCoding])
    props = [coder decodeObjectForKey:@"properties"];
   else
    props = [coder decodeObject];
   return [self initWithProperties:props];
}

-(void)encodeWithCoder:(NSCoder *)coder {
   if ([coder allowsKeyedCoding])
    [coder encodeObject:_properties forKey:@"properties"];
   else
    [coder encodeObject:_properties];
}

-(NSDictionary *)properties {
   return _properties;
}

-(BOOL)isSecure {
   return cookieBoolValue([_properties objectForKey:NSHTTPCookieSecure]);
}

-(BOOL)isHTTPOnly {
   return cookieBoolValue([_properties objectForKey:kNSHTTPCookieHttpOnlyKey]);
}

-(BOOL)isSessionOnly {
   id discard = [_properties objectForKey:NSHTTPCookieDiscard];
   if (discard != nil && cookieBoolValue(discard))
    return YES;
   return ([self expiresDate] == nil);
}

-(NSDate *)expiresDate {
   id discard = [_properties objectForKey:NSHTTPCookieDiscard];
   if (discard != nil && cookieBoolValue(discard))
    return nil;
   id val = [_properties objectForKey:NSHTTPCookieExpires];
   if ([val isKindOfClass:[NSDate class]])
    return val;
   if ([val isKindOfClass:[NSNumber class]])
    return [NSDate dateWithTimeIntervalSinceReferenceDate:[val doubleValue]];
   if ([val isKindOfClass:[NSString class]])
    return parseHTTPDate((NSString *)val);
   return nil;
}

-(NSUInteger)version {
   id val = [_properties objectForKey:NSHTTPCookieVersion];
   if (val == nil)
    return 0;
   return (NSUInteger)[val integerValue];
}

-(NSString *)domain {
   return [_properties objectForKey:NSHTTPCookieDomain];
}

-(NSString *)path {
   return [_properties objectForKey:NSHTTPCookiePath];
}

-(NSString *)name {
   return [_properties objectForKey:NSHTTPCookieName];
}

-(NSArray *)portList {
   id val = [_properties objectForKey:NSHTTPCookiePort];
   if ([val isKindOfClass:[NSArray class]])
    return val;
   if ([val isKindOfClass:[NSString class]]) {
    NSArray *parts = [(NSString *)val componentsSeparatedByString:@","];
    NSMutableArray *ports = [NSMutableArray arrayWithCapacity:[parts count]];
    NSEnumerator *e = [parts objectEnumerator];
    NSString *p;
    while ((p = [e nextObject]) != nil) {
     NSString *trimmed = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
     if ([trimmed length] > 0)
      [ports addObject:[NSNumber numberWithInteger:[trimmed integerValue]]];
    }
    return ports;
   }
   return nil;
}

-(NSString *)value {
   return [_properties objectForKey:NSHTTPCookieValue];
}

-(NSString *)comment {
   return [_properties objectForKey:NSHTTPCookieComment];
}

-(NSURL *)commentURL {
   id val = [_properties objectForKey:NSHTTPCookieCommentURL];
   if ([val isKindOfClass:[NSURL class]])
    return val;
   if ([val isKindOfClass:[NSString class]])
    return [NSURL URLWithString:(NSString *)val];
   return nil;
}

-(BOOL)isEqual:(id)other {
   if (other == self)
    return YES;
   if (![other isKindOfClass:[NSHTTPCookie class]])
    return NO;
   NSHTTPCookie *o = (NSHTTPCookie *)other;
   return [[self name] isEqualToString:[o name]] &&
          [[[self domain] lowercaseString] isEqualToString:[[o domain] lowercaseString]] &&
          [[self path] isEqualToString:[o path]] &&
          [[self value] isEqualToString:[o value]];
}

-(NSUInteger)hash {
   return [[self name] hash] ^ [[[self domain] lowercaseString] hash] ^ [[self path] hash];
}

-(NSString *)description {
   return [NSString stringWithFormat:@"<NSHTTPCookie version:%lu name:\"%@\" value:\"%@\" expiresDate:%@ domain:\"%@\" path:\"%@\" isSecure:%s>",
           (unsigned long)[self version], [self name], [self value], [self expiresDate],
           [self domain], [self path], [self isSecure] ? "TRUE" : "FALSE"];
}

@end
