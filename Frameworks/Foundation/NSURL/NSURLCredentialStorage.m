/* Copyright (c) 2006-2007 Christopher J. W. Lloyd

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import <Foundation/NSURLCredentialStorage.h>
#import <Foundation/NSURLCredential.h>
#import <Foundation/NSURLProtectionSpace.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSData.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSEnumerator.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSLock.h>
#import <Foundation/NSNotificationCenter.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSPropertyList.h>
#import <Foundation/NSString.h>

NSString * const NSURLCredentialStorageChangedNotification = @"NSURLCredentialStorageChangedNotification";

static NSURLCredentialStorage *_sharedCredentialStorage = nil;
static NSRecursiveLock *_credentialLock = nil;
static NSMutableDictionary *_spaceObjects = nil;
static NSMutableDictionary *_spaceCredentials = nil;
static NSMutableDictionary *_defaultUsers = nil;
static NSString *_credentialFilePath = nil;

static NSString *protectionSpaceKey(NSURLProtectionSpace *space) {
   if (space == nil)
    return nil;
   NSString *host = [[space host] lowercaseString] ?: @"";
   NSString *proto = [[space protocol] lowercaseString] ?: @"";
   NSString *realm = [space realm] ?: @"";
   NSString *auth = [space authenticationMethod] ?: @"";
   return [NSString stringWithFormat:@"%d|%@|%d|%@|%@|%@",
           [space isProxy] ? 1 : 0, host, [space port], proto, realm, auth];
}

@implementation NSURLCredentialStorage

+(void)initialize {
   if (self == [NSURLCredentialStorage class]) {
    _credentialLock = [[NSRecursiveLock alloc] init];
   }
}

-(NSString *)_storagePath {
   if (_credentialFilePath == nil) {
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Keychains"];
    _credentialFilePath = [[dir stringByAppendingPathComponent:@"NSURLCredentialStorage.plist"] retain];
   }
   return _credentialFilePath;
}

-(void)_loadLocked {
   if (_spaceObjects == nil)
    _spaceObjects = [[NSMutableDictionary alloc] init];
   else
    [_spaceObjects removeAllObjects];

   if (_spaceCredentials == nil)
    _spaceCredentials = [[NSMutableDictionary alloc] init];
   else
    [_spaceCredentials removeAllObjects];

   if (_defaultUsers == nil)
    _defaultUsers = [[NSMutableDictionary alloc] init];
   else
    [_defaultUsers removeAllObjects];

   NSData *data = [NSData dataWithContentsOfFile:[self _storagePath]];
   if (data == nil || [data length] == 0)
    return;

   id plist = [NSPropertyListSerialization propertyListFromData:data
                                               mutabilityOption:NSPropertyListMutableContainersAndLeaves
                                                         format:NULL
                                               errorDescription:NULL];
   if (![plist isKindOfClass:[NSArray class]])
    return;

   NSEnumerator *e = [(NSArray *)plist objectEnumerator];
   id entryObj;
   while ((entryObj = [e nextObject]) != nil) {
    if (![entryObj isKindOfClass:[NSDictionary class]])
     continue;
    NSDictionary *entry = (NSDictionary *)entryObj;
    NSString *host = [entry objectForKey:@"host"];
    int port = [[entry objectForKey:@"port"] intValue];
    NSString *protocol = [entry objectForKey:@"protocol"];
    NSString *realm = [entry objectForKey:@"realm"];
    NSString *authMethod = [entry objectForKey:@"authenticationMethod"];
    BOOL isProxy = [[entry objectForKey:@"isProxy"] boolValue];

    NSURLProtectionSpace *space;
    if (isProxy) {
     space = [[[NSURLProtectionSpace alloc] initWithProxyHost:host port:port protocol:protocol realm:realm authenticationMethod:authMethod] autorelease];
    } else {
     space = [[[NSURLProtectionSpace alloc] initWithHost:host port:port protocol:protocol realm:realm authenticationMethod:authMethod] autorelease];
    }
    NSString *key = protectionSpaceKey(space);
    if (key == nil)
     continue;

    NSDictionary *credsDict = [entry objectForKey:@"credentials"];
    if (![credsDict isKindOfClass:[NSDictionary class]] || [credsDict count] == 0)
     continue;

    NSMutableDictionary *loadedCreds = [NSMutableDictionary dictionary];
    NSEnumerator *ce = [credsDict keyEnumerator];
    NSString *userKey;
    while ((userKey = [ce nextObject]) != nil) {
     NSDictionary *cInfo = [credsDict objectForKey:userKey];
     if (![cInfo isKindOfClass:[NSDictionary class]])
      continue;
     NSString *user = [cInfo objectForKey:@"user"];
     NSString *password = [cInfo objectForKey:@"password"];
     NSURLCredentialPersistence persistence = [[cInfo objectForKey:@"persistence"] intValue];
     NSURLCredential *cred = [NSURLCredential credentialWithUser:user password:password persistence:persistence];
     if (cred != nil)
      [loadedCreds setObject:cred forKey:(user ?: @"")];
    }

    if ([loadedCreds count] > 0) {
     [_spaceObjects setObject:space forKey:key];
     [_spaceCredentials setObject:loadedCreds forKey:key];
     NSString *defUser = [entry objectForKey:@"defaultUser"];
     if ([defUser isKindOfClass:[NSString class]] && [loadedCreds objectForKey:defUser] != nil)
      [_defaultUsers setObject:defUser forKey:key];
    }
   }
}

-(void)_saveLocked {
   NSString *path = [self _storagePath];
   NSString *dir = [path stringByDeletingLastPathComponent];
   NSDictionary *dirAttrs = [NSDictionary dictionaryWithObject:[NSNumber numberWithInt:0700] forKey:NSFilePosixPermissions];
   [[NSFileManager defaultManager] createDirectoryAtPath:dir
                             withIntermediateDirectories:YES
                                              attributes:dirAttrs
                                                   error:NULL];

   NSMutableArray *entries = [NSMutableArray array];
   NSEnumerator *ke = [_spaceCredentials keyEnumerator];
   NSString *key;
   while ((key = [ke nextObject]) != nil) {
    NSURLProtectionSpace *space = [_spaceObjects objectForKey:key];
    NSDictionary *creds = [_spaceCredentials objectForKey:key];
    if (space == nil || creds == nil)
     continue;

    NSMutableDictionary *persistedCreds = [NSMutableDictionary dictionary];
    NSEnumerator *ce = [creds keyEnumerator];
    NSString *userKey;
    while ((userKey = [ce nextObject]) != nil) {
     NSURLCredential *cred = [creds objectForKey:userKey];
     if ([cred persistence] >= 2) { // NSURLCredentialPersistencePermanent or Synchronizable
      NSMutableDictionary *cInfo = [NSMutableDictionary dictionary];
      if ([cred user] != nil)
       [cInfo setObject:[cred user] forKey:@"user"];
      if ([cred password] != nil)
       [cInfo setObject:[cred password] forKey:@"password"];
      [cInfo setObject:[NSNumber numberWithInt:[cred persistence]] forKey:@"persistence"];
      [persistedCreds setObject:cInfo forKey:userKey];
     }
    }

    if ([persistedCreds count] > 0) {
     NSMutableDictionary *entry = [NSMutableDictionary dictionary];
     if ([space host] != nil)
      [entry setObject:[space host] forKey:@"host"];
     [entry setObject:[NSNumber numberWithInt:[space port]] forKey:@"port"];
     if ([space protocol] != nil)
      [entry setObject:[space protocol] forKey:@"protocol"];
     if ([space realm] != nil)
      [entry setObject:[space realm] forKey:@"realm"];
     if ([space authenticationMethod] != nil)
      [entry setObject:[space authenticationMethod] forKey:@"authenticationMethod"];
     [entry setObject:[NSNumber numberWithBool:[space isProxy]] forKey:@"isProxy"];
     [entry setObject:persistedCreds forKey:@"credentials"];

     NSString *defUser = [_defaultUsers objectForKey:key];
     if (defUser != nil && [persistedCreds objectForKey:defUser] != nil)
      [entry setObject:defUser forKey:@"defaultUser"];

     [entries addObject:entry];
    }
   }

   NSData *data = [NSPropertyListSerialization dataFromPropertyList:entries
                                                             format:NSPropertyListXMLFormat_v1_0
                                                   errorDescription:NULL];
   if (data != nil && [data writeToFile:path atomically:YES]) {
    NSDictionary *fileAttrs = [NSDictionary dictionaryWithObject:[NSNumber numberWithInt:0600] forKey:NSFilePosixPermissions];
    [[NSFileManager defaultManager] setAttributes:fileAttrs ofItemAtPath:path error:NULL];
   }
}

+(NSURLCredentialStorage *)sharedCredentialStorage {
   [_credentialLock lock];
   if (_sharedCredentialStorage == nil) {
    _sharedCredentialStorage = [[NSURLCredentialStorage alloc] init];
    [_sharedCredentialStorage _loadLocked];
   }
   [_credentialLock unlock];
   return _sharedCredentialStorage;
}

-init {
   return [super init];
}

-(NSDictionary *)allCredentials {
   NSMutableDictionary *result = [NSMutableDictionary dictionary];
   [_credentialLock lock];
   NSEnumerator *e = [_spaceCredentials keyEnumerator];
   NSString *key;
   while ((key = [e nextObject]) != nil) {
    NSURLProtectionSpace *space = [_spaceObjects objectForKey:key];
    NSDictionary *creds = [_spaceCredentials objectForKey:key];
    if (space != nil && [creds count] > 0)
     [result setObject:[NSDictionary dictionaryWithDictionary:creds] forKey:space];
   }
   [_credentialLock unlock];
   return result;
}

-(NSDictionary *)credentialsForProtectionSpace:(NSURLProtectionSpace *)protectionSpace {
   NSString *key = protectionSpaceKey(protectionSpace);
   if (key == nil)
    return nil;

   NSDictionary *result = nil;
   [_credentialLock lock];
   NSDictionary *creds = [_spaceCredentials objectForKey:key];
   if (creds != nil && [creds count] > 0)
    result = [NSDictionary dictionaryWithDictionary:creds];
   [_credentialLock unlock];
   return result;
}

-(NSURLCredential *)defaultCredentialForProtectionSpace:(NSURLProtectionSpace *)protectionSpace {
   NSString *key = protectionSpaceKey(protectionSpace);
   if (key == nil)
    return nil;

   NSURLCredential *result = nil;
   [_credentialLock lock];
   NSDictionary *creds = [_spaceCredentials objectForKey:key];
   if (creds != nil && [creds count] > 0) {
    NSString *defUser = [_defaultUsers objectForKey:key];
    if (defUser != nil)
     result = [creds objectForKey:defUser];
    if (result == nil)
     result = [[creds allValues] objectAtIndex:0];
   }
   [_credentialLock unlock];
   return result;
}

-(void)setCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)protectionSpace {
   if (credential == nil || protectionSpace == nil)
    return;
   if ([credential persistence] == 0) // NSURLCredentialPersistenceNone
    return;

   NSString *key = protectionSpaceKey(protectionSpace);
   if (key == nil)
    return;

   NSString *userKey = [credential user] ?: @"";

   [_credentialLock lock];
   [_spaceObjects setObject:protectionSpace forKey:key];
   NSMutableDictionary *creds = [_spaceCredentials objectForKey:key];
   if (creds == nil) {
    creds = [NSMutableDictionary dictionary];
    [_spaceCredentials setObject:creds forKey:key];
   }
   [creds setObject:credential forKey:userKey];
   if ([credential persistence] >= 2)
    [self _saveLocked];
   [_credentialLock unlock];

   [[NSNotificationCenter defaultCenter] postNotificationName:NSURLCredentialStorageChangedNotification
                                                       object:self];
}

-(void)setDefaultCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)protectionSpace {
   if (credential == nil || protectionSpace == nil)
    return;

   NSString *key = protectionSpaceKey(protectionSpace);
   if (key == nil)
    return;

   NSString *userKey = [credential user] ?: @"";

   [_credentialLock lock];
   [_spaceObjects setObject:protectionSpace forKey:key];
   NSMutableDictionary *creds = [_spaceCredentials objectForKey:key];
   if (creds == nil) {
    creds = [NSMutableDictionary dictionary];
    [_spaceCredentials setObject:creds forKey:key];
   }
   [creds setObject:credential forKey:userKey];
   [_defaultUsers setObject:userKey forKey:key];
   if ([credential persistence] >= 2)
    [self _saveLocked];
   [_credentialLock unlock];

   [[NSNotificationCenter defaultCenter] postNotificationName:NSURLCredentialStorageChangedNotification
                                                       object:self];
}

-(void)removeCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)protectionSpace {
   if (credential == nil || protectionSpace == nil)
    return;

   NSString *key = protectionSpaceKey(protectionSpace);
   if (key == nil)
    return;

   NSString *userKey = [credential user] ?: @"";
   BOOL changed = NO;
   BOOL wasPersistent = ([credential persistence] >= 2);

   [_credentialLock lock];
   NSMutableDictionary *creds = [_spaceCredentials objectForKey:key];
   if (creds != nil && [creds objectForKey:userKey] != nil) {
    [creds removeObjectForKey:userKey];
    changed = YES;

    NSString *defUser = [_defaultUsers objectForKey:key];
    if (defUser != nil && [defUser isEqualToString:userKey])
     [_defaultUsers removeObjectForKey:key];

    if ([creds count] == 0) {
     [_spaceCredentials removeObjectForKey:key];
     [_spaceObjects removeObjectForKey:key];
    }
    if (wasPersistent)
     [self _saveLocked];
   }
   [_credentialLock unlock];

   if (changed) {
    [[NSNotificationCenter defaultCenter] postNotificationName:NSURLCredentialStorageChangedNotification
                                                        object:self];
   }
}

@end
