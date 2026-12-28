/* Copyright (c) 2006-2007 Christopher J. W. Lloyd

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import <Foundation/NSURLResponse.h>
#import <Foundation/NSHTTPURLResponse.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSString.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSEnumerator.h>
#import <Foundation/NSCharacterSet.h>
#import <Foundation/NSCoder.h>
#import <Foundation/NSRaise.h>

@implementation NSURLResponse

-initWithURL:(NSURL *)url MIMEType:(NSString *)mimeType expectedContentLength:(NSInteger)expectedLength textEncodingName:(NSString *)encoding {
   _url=[url retain];
   _mimeType=[mimeType retain];
   _expectedContentLength=expectedLength;
   _encoding=[encoding retain];
   return self;
}

-(void)dealloc {
   [_url release];
   [_mimeType release];
   [_encoding release];
   [super dealloc];
}

-copyWithZone:(NSZone *)zone {
   return [self retain];
}

-initWithCoder:(NSCoder *)coder {
   if([coder allowsKeyedCoding]){
    _url=[[coder decodeObjectForKey:@"URL"] retain];
    _mimeType=[[coder decodeObjectForKey:@"MIMEType"] retain];
    _expectedContentLength=[coder decodeIntegerForKey:@"expectedContentLength"];
    _encoding=[[coder decodeObjectForKey:@"textEncodingName"] retain];
   }
   else {
    _url=[[coder decodeObject] retain];
    _mimeType=[[coder decodeObject] retain];
    long long len=0;
    [coder decodeValueOfObjCType:@encode(long long) at:&len];
    _expectedContentLength=(NSInteger)len;
    _encoding=[[coder decodeObject] retain];
   }
   return self;
}

-(void)encodeWithCoder:(NSCoder *)coder {
   if([coder allowsKeyedCoding]){
    [coder encodeObject:_url forKey:@"URL"];
    [coder encodeObject:_mimeType forKey:@"MIMEType"];
    [coder encodeInteger:_expectedContentLength forKey:@"expectedContentLength"];
    [coder encodeObject:_encoding forKey:@"textEncodingName"];
   }
   else {
    [coder encodeObject:_url];
    [coder encodeObject:_mimeType];
    long long len=(long long)_expectedContentLength;
    [coder encodeValueOfObjCType:@encode(long long) at:&len];
    [coder encodeObject:_encoding];
   }
}


- (NSURL *)URL
{
   return _url;
}


-(NSString *)MIMEType {
   return _mimeType;
}

-(long long)expectedContentLength {
   return _expectedContentLength;
}

-(NSString *)textEncodingName {
   return _encoding;
}

-(NSString *)suggestedFilename {
   if([self isKindOfClass:[NSHTTPURLResponse class]]){
    NSDictionary *headers=[(NSHTTPURLResponse *)self allHeaderFields];
    NSEnumerator *e=[headers keyEnumerator];
    NSString *key;
    while((key=[e nextObject])!=nil){
     if([[key lowercaseString] isEqualToString:@"content-disposition"]){
      NSString *cd=[headers objectForKey:key];
      NSRange fnRange=[cd rangeOfString:@"filename=" options:NSCaseInsensitiveSearch];
      if(fnRange.location!=NSNotFound){
       NSString *rest=[cd substringFromIndex:NSMaxRange(fnRange)];
       rest=[rest stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
       if([rest hasPrefix:@"\""]){
        rest=[rest substringFromIndex:1];
        NSRange endQ=[rest rangeOfString:@"\""];
        if(endQ.location!=NSNotFound)
         rest=[rest substringToIndex:endQ.location];
       }
       else {
        NSRange semi=[rest rangeOfString:@";"];
        if(semi.location!=NSNotFound)
         rest=[rest substringToIndex:semi.location];
        rest=[rest stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
       }
       NSString *base=[rest lastPathComponent];
       if([base length]>0 && ![base isEqualToString:@"/"])
        return base;
      }
     }
    }
   }

   NSString *last=[[_url path] lastPathComponent];
   if([last length]>0 && ![last isEqualToString:@"/"])
    return last;

   NSString *host=[_url host];
   if([host length]>0)
    return host;

   return @"unknown";
}


@end
