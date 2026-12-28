/* Copyright (c) 2006-2007 Christopher J. W. Lloyd

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import <Foundation/NSURLProtocol.h>
#import <Foundation/NSRaise.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSLock.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSURLRequest.h>
#import <objc/runtime.h>
#import "NSURLProtocol_http.h"

@implementation NSURLProtocol

static NSMutableArray *_registeredClasses=nil;
static NSRecursiveLock *_registryLock=nil;
static char kNSURLProtocolRequestPropertiesKey;

+(void)initialize {
   if(self==[NSURLProtocol class]){
    _registryLock=[[NSRecursiveLock alloc] init];
    _registeredClasses=[NSMutableArray new];
    [_registeredClasses addObject:[NSURLProtocol_http class]];
   }
}

+(NSArray *)_registeredClasses {
   [_registryLock lock];
   NSArray *snapshot=[NSArray arrayWithArray:_registeredClasses];
   [_registryLock unlock];
   return snapshot;
}

+(BOOL)registerClass:(Class)cls {
   if(cls==Nil || ![cls isSubclassOfClass:[NSURLProtocol class]])
    return NO;

   [_registryLock lock];
   [_registeredClasses removeObjectIdenticalTo:cls];
   [_registeredClasses addObject:cls];
   [_registryLock unlock];
   return YES;
}

+(Class)_URLProtocolClassForRequest:(NSURLRequest *)request {
   NSArray  *classes=[NSURLProtocol _registeredClasses];
   NSInteger count=[classes count];
   
   while(--count>=0){
    Class check=[classes objectAtIndex:count];
    
    if([check canInitWithRequest:request])
     return check;
   }
   return nil;
}

+(void)unregisterClass:(Class)cls {
   if(cls==Nil)
    return;
   [_registryLock lock];
   [_registeredClasses removeObjectIdenticalTo:cls];
   [_registryLock unlock];
}

+propertyForKey:(NSString *)key inRequest:(NSURLRequest *)request {
   if(key==nil || request==nil)
    return nil;
   id result=nil;
   @synchronized(request){
    NSMutableDictionary *props=objc_getAssociatedObject(request,&kNSURLProtocolRequestPropertiesKey);
    result=[[[props objectForKey:key] retain] autorelease];
   }
   return result;
}

+(void)removePropertyForKey:(NSString *)key inRequest:(NSMutableURLRequest *)request {
   if(key==nil || request==nil)
    return;
   @synchronized(request){
    NSMutableDictionary *props=objc_getAssociatedObject(request,&kNSURLProtocolRequestPropertiesKey);
    [props removeObjectForKey:key];
   }
}

+(void)setProperty:value forKey:(NSString *)key inRequest:(NSMutableURLRequest *)request {
   if(key==nil || request==nil)
    return;
   @synchronized(request){
    NSMutableDictionary *props=objc_getAssociatedObject(request,&kNSURLProtocolRequestPropertiesKey);
    if(props==nil){
     if(value==nil)
      return;
     props=[NSMutableDictionary dictionary];
     objc_setAssociatedObject(request,&kNSURLProtocolRequestPropertiesKey,props,OBJC_ASSOCIATION_RETAIN);
    }
    if(value!=nil)
     [props setObject:value forKey:key];
    else
     [props removeObjectForKey:key];
   }
}

+(BOOL)canInitWithRequest:(NSURLRequest *)request {
   return NO;
}

+(NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
   return request;
}

+(BOOL)requestIsCacheEquivalent:(NSURLRequest *)request toRequest:(NSURLRequest *)other {
   if(request==other)
    return YES;
   if(request==nil || other==nil)
    return NO;
   NSURL *u1=[request URL];
   NSURL *u2=[other URL];
   if(u1==u2)
    return YES;
   return [u1 isEqual:u2];
}

-initWithRequest:(NSURLRequest *)request cachedResponse:(NSCachedURLResponse *)response client:(id <NSURLProtocolClient>)client {
   _request=[request retain];
   _cachedResponse=[response retain];
   // Unknown whether the client should be retained
   // It will create a retain loop with NSURLConnection if it is, so if you retain it
   // Clear the loop at some point or itll leak
   _client=client;
   return self;
}

-(void)dealloc {
   [_request release];
   [_cachedResponse release];
   [super dealloc];
}

-(NSURLRequest *)request {
   return _request;
}

-(NSCachedURLResponse *)cachedResponse {
   return _cachedResponse;
}

-(id <NSURLProtocolClient>)client {
   return _client;
}

-(void)startLoading {
   NSInvalidAbstractInvocation();
}

-(void)stopLoading {
   NSInvalidAbstractInvocation();
}

@end
