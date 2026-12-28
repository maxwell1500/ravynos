/* Copyright (c) 2006-2009 Christopher J. W. Lloyd <cjwl@objc.net>

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */

#import <AppKit/NSAttributedString.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSParagraphStyle.h>
#import <AppKit/NSStringDrawer.h>
#import <AppKit/NSTextAttachment.h>
#import <AppKit/NSRichTextReader.h>
#import <AppKit/NSRichTextWriter.h>
#import <AppKit/NSFileWrapper.h>
#import <AppKit/NSPasteboard.h>
#import <AppKit/NSTextList.h>
#import <AppKit/NSTextTable.h>
#import <AppKit/NSTextTableBlock.h>
#import <AppKit/NSRaise.h>
#import <Foundation/NSError.h>

NSString * const NSFontAttributeName=@"NSFontAttributeName"; 
NSString * const NSParagraphStyleAttributeName=@"NSParagraphStyleAttributeName";
NSString * const NSForegroundColorAttributeName=@"NSForegroundColorAttributeName";
NSString * const NSBackgroundColorAttributeName=@"NSBackgroundColorAttributeName";
NSString * const NSUnderlineStyleAttributeName=@"NSUnderlineStyleAttributeName";
NSString * const NSUnderlineColorAttributeName=@"NSUnderlineColorAttributeName";
NSString * const NSAttachmentAttributeName=@"NSAttachmentAttributeName";
NSString * const NSKernAttributeName=@"NSKernAttributeName";
NSString * const NSLigatureAttributeName=@"NSLigatureAttributeName";
NSString * const NSStrikethroughStyleAttributeName=@"NSStrikethroughStyleAttributeName";
NSString * const NSStrikethroughColorAttributeName=@"NSStrikethroughColorAttributeName";
NSString * const NSObliquenessAttributeName=@"NSObliquenessAttributeName";
NSString * const NSStrokeWidthAttributeName=@"NSStrokeWidthAttributeName";
NSString * const NSStrokeColorAttributeName=@"NSStrokeColorAttributeName";
NSString * const NSBaselineOffsetAttributeName=@"NSBaselineOffsetAttributeName";
NSString * const NSSuperscriptAttributeName=@"NSSuperscriptAttributeName";
NSString * const NSLinkAttributeName=@"NSLinkAttributeName";
NSString * const NSShadowAttributeName=@"NSShadowAttributeName";
NSString * const NSExpansionAttributeName=@"NSExpansionAttributeName";
NSString * const NSCursorAttributeName=@"NSCursorAttributeName";
NSString * const NSToolTipAttributeName=@"NSToolTipAttributeName";
NSString * const NSBackgroundColorDocumentAttribute=@"NSBackgroundColorDocumentAttribute";
NSString * const NSSpellingStateAttributeName=@"NSSpellingStateAttributeName"; // temporary attribute

@implementation NSAttributedString(NSAttributedString_AppKit)

#pragma mark -
#pragma mark Creating an NSAttributedString

+(NSAttributedString *)attributedStringWithAttachment:(NSTextAttachment *)attachment {
   unichar       unicode=NSAttachmentCharacter;
   NSString     *string=[NSString stringWithCharacters:&unicode length:1];
   NSDictionary *attributes=[NSDictionary dictionaryWithObject:attachment forKey:NSAttachmentAttributeName];
   
   return [[[self alloc] initWithString:string attributes:attributes] autorelease];
}

static NSStringEncoding _NSAttributedStringEncodingFromOptions(NSDictionary *options) {
   id encodingObj = [options objectForKey:@"CharacterEncoding"];
   if (encodingObj == nil)
      encodingObj = [options objectForKey:@"NSCharacterEncodingDocumentAttribute"];
   if ([encodingObj isKindOfClass:[NSNumber class]])
      return [encodingObj unsignedIntegerValue];
   return NSUTF8StringEncoding;
}

static NSString *_NSAttributedStringDecodeData(NSData *data, NSDictionary *options) {
   if (data == nil)
      return nil;
   NSStringEncoding enc = _NSAttributedStringEncodingFromOptions(options);
   NSString *str = [[[NSString alloc] initWithData:data encoding:enc] autorelease];
   if (str == nil && enc != NSUTF8StringEncoding)
      str = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
   if (str == nil)
      str = [[[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] autorelease];
   return str;
}

static BOOL _NSDataHasASCIIPrefix(NSData *data, const char *prefix) {
   NSUInteger len = strlen(prefix);
   if (data == nil || [data length] < len)
      return NO;
   const unsigned char *bytes = [data bytes];
   return strncasecmp((const char *)bytes, prefix, len) == 0;
}

static NSString *_NSStripHTMLAndDecodeEntities(NSString *html) {
   if (html == nil)
      return nil;
   NSMutableString *out = [NSMutableString stringWithCapacity:[html length]];
   NSUInteger len = [html length];
   NSUInteger i = 0;

   while (i < len) {
      unichar ch = [html characterAtIndex:i];
      if (ch == '<') {
         NSRange closeRange = [html rangeOfString:@">" options:0 range:NSMakeRange(i, len - i)];
         if (closeRange.location == NSNotFound) {
            break;
         }
         NSString *tagContent = [[html substringWithRange:NSMakeRange(i + 1, closeRange.location - (i + 1))] lowercaseString];
         NSString *trimmed = [tagContent stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
         if ([trimmed hasPrefix:@"script"] || [trimmed hasPrefix:@"style"]) {
            NSString *endTag = [trimmed hasPrefix:@"script"] ? @"</script" : @"</style";
            NSRange endRange = [html rangeOfString:endTag options:NSCaseInsensitiveSearch range:NSMakeRange(NSMaxRange(closeRange), len - NSMaxRange(closeRange))];
            if (endRange.location != NSNotFound) {
               NSRange endClose = [html rangeOfString:@">" options:0 range:NSMakeRange(endRange.location, len - endRange.location)];
               if (endClose.location != NSNotFound) {
                  i = NSMaxRange(endClose);
                  continue;
               }
            }
         }
         if ([trimmed hasPrefix:@"br"] || [trimmed hasPrefix:@"/p"] || [trimmed hasPrefix:@"/div"] ||
             [trimmed hasPrefix:@"/li"] || [trimmed hasPrefix:@"/tr"] || [trimmed hasPrefix:@"/h1"] ||
             [trimmed hasPrefix:@"/h2"] || [trimmed hasPrefix:@"/h3"] || [trimmed hasPrefix:@"/h4"] ||
             [trimmed hasPrefix:@"/h5"] || [trimmed hasPrefix:@"/h6"]) {
            if ([out length] > 0 && [out characterAtIndex:[out length] - 1] != '\n')
               [out appendString:@"\n"];
         }
         i = NSMaxRange(closeRange);
         continue;
      } else if (ch == '&') {
         NSRange semiRange = [html rangeOfString:@";" options:0 range:NSMakeRange(i, MIN((NSUInteger)12, len - i))];
         if (semiRange.location != NSNotFound) {
            NSString *entity = [html substringWithRange:NSMakeRange(i + 1, semiRange.location - (i + 1))];
            unichar decoded = 0;
            BOOL matched = YES;
            if ([entity isEqualToString:@"amp"]) decoded = '&';
            else if ([entity isEqualToString:@"lt"]) decoded = '<';
            else if ([entity isEqualToString:@"gt"]) decoded = '>';
            else if ([entity isEqualToString:@"quot"]) decoded = '"';
            else if ([entity isEqualToString:@"apos"] || [entity isEqualToString:@"#39"]) decoded = '\'';
            else if ([entity isEqualToString:@"nbsp"]) decoded = ' ';
            else if ([entity hasPrefix:@"#x"] || [entity hasPrefix:@"#X"]) {
               NSScanner *scanner = [NSScanner scannerWithString:[entity substringFromIndex:2]];
               unsigned val = 0;
               if ([scanner scanHexInt:&val] && val > 0 && val <= 0xFFFF)
                  decoded = (unichar)val;
               else
                  matched = NO;
            } else if ([entity hasPrefix:@"#"]) {
               int val = [[entity substringFromIndex:1] intValue];
               if (val > 0 && val <= 0xFFFF)
                  decoded = (unichar)val;
               else
                  matched = NO;
            } else {
               matched = NO;
            }
            if (matched) {
               [out appendFormat:@"%C", decoded];
               i = NSMaxRange(semiRange);
               continue;
            }
         }
      }
      [out appendFormat:@"%C", ch];
      i++;
   }
   return out;
}

-initWithData:(NSData *)data options:(NSDictionary *)options documentAttributes:(NSDictionary **)attributes error:(NSError **)error {
   if (data == nil) {
      if (error != NULL)
         *error = [NSError errorWithDomain:NSCocoaErrorDomain code:256 userInfo:nil];
      [self release];
      return nil;
   }

   NSString *docType = [options objectForKey:@"DocumentType"];
   if (docType == nil)
      docType = [options objectForKey:@"NSDocumentTypeDocumentAttribute"];

   if ([docType isEqualToString:@"NSRTF"] || [docType isEqualToString:@"NSRTFTextDocumentType"] ||
       (docType == nil && _NSDataHasASCIIPrefix(data, "{\\rtf"))) {
      id result = [self initWithRTF:data documentAttributes:attributes];
      if (result == nil && error != NULL)
         *error = [NSError errorWithDomain:NSCocoaErrorDomain code:259 userInfo:nil];
      return result;
   }

   if ([docType isEqualToString:@"NSRTFD"] || [docType isEqualToString:@"NSRTFDTextDocumentType"]) {
      id result = [self initWithRTFD:data documentAttributes:attributes];
      if (result == nil && error != NULL)
         *error = [NSError errorWithDomain:NSCocoaErrorDomain code:259 userInfo:nil];
      return result;
   }

   if ([docType isEqualToString:@"NSHTML"] || [docType isEqualToString:@"NSHTMLTextDocumentType"] ||
       (docType == nil && (_NSDataHasASCIIPrefix(data, "<html") || _NSDataHasASCIIPrefix(data, "<!doctype") || _NSDataHasASCIIPrefix(data, "<body")))) {
      id result = [self initWithHTML:data options:options documentAttributes:attributes];
      if (result == nil && error != NULL)
         *error = [NSError errorWithDomain:NSCocoaErrorDomain code:259 userInfo:nil];
      return result;
   }

   NSString *text = _NSAttributedStringDecodeData(data, options);
   if (text == nil) {
      if (error != NULL)
         *error = [NSError errorWithDomain:NSCocoaErrorDomain code:261 userInfo:nil];
      [self release];
      return nil;
   }
   if (attributes != NULL)
      *attributes = [NSDictionary dictionaryWithObject:@"NSPlainText" forKey:@"DocumentType"];
   return [self initWithString:text];
}

-initWithDocFormat:(NSData *)werd documentAttributes:(NSDictionary **)attributes {
   if (_NSDataHasASCIIPrefix(werd, "{\\rtf"))
      return [self initWithRTF:werd documentAttributes:attributes];
   [self release];
   return nil;
}

-initWithHTML:(NSData *)html baseURL:(NSURL *)url documentAttributes:(NSDictionary **)attributes {
   NSDictionary *options = (url != nil) ? [NSDictionary dictionaryWithObject:url forKey:@"BaseURL"] : nil;
   return [self initWithHTML:html options:options documentAttributes:attributes];
}

-initWithHTML:(NSData *)html documentAttributes:(NSDictionary **)attributes {
   return [self initWithHTML:html options:nil documentAttributes:attributes];
}

-initWithHTML:(NSData *)html options:(NSDictionary *)options documentAttributes:(NSDictionary **)attributes {
   NSString *raw = _NSAttributedStringDecodeData(html, options);
   if (raw == nil) {
      [self release];
      return nil;
   }
   NSString *plain = _NSStripHTMLAndDecodeEntities(raw);
   if (attributes != NULL)
      *attributes = [NSDictionary dictionaryWithObject:@"NSHTML" forKey:@"DocumentType"];
   return [self initWithString:(plain != nil ? plain : @"")];
}

-initWithPath:(NSString *)path documentAttributes:(NSDictionary **)attributes {
   NSAttributedString *string=[NSRichTextReader attributedStringWithContentsOfFile:path];
   if(string==nil){
    [self release];
    return nil;
   }
   if (attributes != NULL)
      *attributes = [NSDictionary dictionaryWithObject:@"NSRTF" forKey:@"DocumentType"];
   return [self initWithAttributedString:string];
}

-initWithRTF:(NSData *)rtf documentAttributes:(NSDictionary **)attributes {
    NSAttributedString *string=[NSRichTextReader attributedStringWithData:rtf];
    if(string==nil){
        [self release];
        return nil;
    }
    if (attributes != NULL)
       *attributes = [NSDictionary dictionaryWithObject:@"NSRTF" forKey:@"DocumentType"];
    return [self initWithAttributedString:string];
}

-initWithRTFD:(NSData *)rtfd documentAttributes:(NSDictionary **)attributes {
   if (rtfd == nil) {
      [self release];
      return nil;
   }
   if (_NSDataHasASCIIPrefix(rtfd, "{\\rtf"))
      return [self initWithRTF:rtfd documentAttributes:attributes];
   NSAttributedString *string = [NSRichTextReader attributedStringWithData:rtfd];
   if (string == nil) {
      [self release];
      return nil;
   }
   if (attributes != NULL)
      *attributes = [NSDictionary dictionaryWithObject:@"NSRTFD" forKey:@"DocumentType"];
   return [self initWithAttributedString:string];
}

-initWithRTFDFileWrapper:(NSFileWrapper *)wrapper documentAttributes:(NSDictionary **)attributes {
   if (wrapper == nil) {
      [self release];
      return nil;
   }
   NSData *rtfData = nil;
   if ([wrapper isDirectory]) {
      NSFileWrapper *txtWrapper = [[wrapper fileWrappers] objectForKey:@"TXT.rtf"];
      if ([txtWrapper isRegularFile])
         rtfData = [txtWrapper regularFileContents];
   } else if ([wrapper isRegularFile]) {
      rtfData = [wrapper regularFileContents];
   }
   if (rtfData == nil) {
      [self release];
      return nil;
   }
   id result = [self initWithRTF:rtfData documentAttributes:attributes];
   if (result != nil && attributes != NULL)
      *attributes = [NSDictionary dictionaryWithObject:@"NSRTFD" forKey:@"DocumentType"];
   return result;
}

-initWithURL:(NSURL *)url documentAttributes:(NSDictionary **)attributes {
   return [self initWithURL:url options:nil documentAttributes:attributes error:NULL];
}

-initWithURL:(NSURL *)url options:(NSDictionary *)options documentAttributes:(NSDictionary **)attributes error:(NSError **)error {
   if (url == nil) {
      if (error != NULL)
         *error = [NSError errorWithDomain:NSCocoaErrorDomain code:256 userInfo:nil];
      [self release];
      return nil;
   }
   if ([url isFileURL]) {
      NSString *path = [url path];
      BOOL isDir = NO;
      if ([[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDir] && isDir) {
         NSFileWrapper *wrapper = [[[NSFileWrapper alloc] initWithPath:path] autorelease];
         id result = [self initWithRTFDFileWrapper:wrapper documentAttributes:attributes];
         if (result == nil && error != NULL)
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:259 userInfo:nil];
         return result;
      }
   }
   NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
   if (data == nil) {
      [self release];
      return nil;
   }
   return [self initWithData:data options:options documentAttributes:attributes error:error];
}

#pragma mark -
#pragma mark Retrieving Font Attribute Information

-(BOOL)containsAttachments {
   NSUInteger length = [self length];
   NSUInteger index = 0;
   while (index < length) {
      NSRange effectiveRange;
      if ([self attribute:NSAttachmentAttributeName atIndex:index effectiveRange:&effectiveRange] != nil)
         return YES;
      if (effectiveRange.length == 0)
         index++;
      else
         index = NSMaxRange(effectiveRange);
   }
   return NO;
}

-(NSDictionary *)fontAttributesInRange:(NSRange)range {
   if (range.location >= [self length])
      return [NSDictionary dictionary];

   NSDictionary *attrs = [self attributesAtIndex:range.location effectiveRange:NULL];
   static NSSet *fontKeys = nil;
   if (fontKeys == nil) {
      fontKeys = [[NSSet alloc] initWithObjects:
         NSFontAttributeName,
         NSForegroundColorAttributeName,
         NSBackgroundColorAttributeName,
         NSUnderlineStyleAttributeName,
         NSUnderlineColorAttributeName,
         NSSuperscriptAttributeName,
         NSBaselineOffsetAttributeName,
         NSKernAttributeName,
         NSLigatureAttributeName,
         NSStrikethroughStyleAttributeName,
         NSStrikethroughColorAttributeName,
         NSObliquenessAttributeName,
         NSStrokeWidthAttributeName,
         NSStrokeColorAttributeName,
         NSShadowAttributeName,
         NSExpansionAttributeName,
         nil];
   }
   NSMutableDictionary *result = [NSMutableDictionary dictionary];
   for (NSString *key in attrs) {
      if ([fontKeys containsObject:key])
         [result setObject:[attrs objectForKey:key] forKey:key];
   }
   return result;
}

-(NSDictionary *)rulerAttributesInRange:(NSRange)range {
   if (range.location >= [self length])
      return [NSDictionary dictionary];

   id style = [self attribute:NSParagraphStyleAttributeName atIndex:range.location effectiveRange:NULL];
   if (style == nil)
      return [NSDictionary dictionary];
   return [NSDictionary dictionaryWithObject:style forKey:NSParagraphStyleAttributeName];
}

#pragma mark -
#pragma mark Calculating Linguistic Units

-(NSRange)doubleClickAtIndex:(unsigned)location {
	NSRange   result=NSMakeRange(location,0);
	NSString *string=[self string];
	unsigned  length=[string length];
	unichar   character=[string characterAtIndex:location];
	NSCharacterSet *set;
	BOOL      expand=NO;
	
	set=[NSCharacterSet alphanumericCharacterSet];
	if([set characterIsMember:character])
		expand=YES;
	else {
		set=[NSCharacterSet whitespaceCharacterSet];
		if([set characterIsMember:character])
			expand=YES;
	}
	
	if(expand){
		for(;result.location!=0;result.location--,result.length++) {
			if(![set characterIsMember:[string characterAtIndex:result.location-1]])
				break;
		}
		
		for(;NSMaxRange(result)<length;result.length++){
			if(![set characterIsMember:[string characterAtIndex:NSMaxRange(result)]])
				break;
		}
	}
	else if(location<length)
		result.length=1;
	
	return result;
}

-(unsigned)lineBreakBeforeIndex:(unsigned)index withinRange:(NSRange)range {
   NSUInteger length = [self length];
   if (range.location >= length || NSMaxRange(range) > length || index <= range.location)
      return (unsigned)NSNotFound;

   NSUInteger limit = MIN((NSUInteger)index, NSMaxRange(range));
   NSString *string = [self string];
   NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];

   for (NSUInteger i = limit; i > range.location; i--) {
      unichar ch = [string characterAtIndex:i - 1];
      if ([whitespace characterIsMember:ch] || ch == '-' || ch == '/') {
         if (i <= index)
            return (unsigned)i;
      }
   }
   return (unsigned)NSNotFound;
}

-(unsigned)lineBreakByHyphenatingBeforeIndex:(unsigned)index withinRange:(NSRange)range {
   return [self lineBreakBeforeIndex:index withinRange:range];
}

/* as usual, the documentation says one thing and the system behaves differently, this is the way i think it should work... (dwy 5/11/2003) */
-(unsigned)nextWordFromIndex:(unsigned)location forward:(BOOL)forward {
    NSCharacterSet *alpha = [NSCharacterSet alphanumericCharacterSet];
    NSString *string = [self string];
    int i = location, length = [self length];
    enum {
        STATE_INIT,	// skipping all whitespace
        STATE_ALNUM,	// body of word
        STATE_SPACE	// word delimiter
    } state = STATE_ALNUM;
	
    if (location == 0 && forward == NO) {
		//        NSLog(@"sanity check: location == 0 && forward == NO");
        return location;
    }
    if (location >= [self length]) {
		//        NSLog(@"sanity check: location >= [self length] && forward == YES");
        if (forward == YES)
            return [self length];
        else
            location = [self length]-1;
    }
	
    if (forward) {
        if (![alpha characterIsMember:[string characterAtIndex:location]])
            state = STATE_INIT;
        
        for (; i < length; ++i) {
            unichar ch = [string characterAtIndex:i];
            switch (state) {
                case STATE_INIT:
                    if (![alpha characterIsMember:ch])
                        state = STATE_ALNUM;
                    break;
                case STATE_ALNUM:
                    if ([alpha characterIsMember:ch])
                        state = STATE_SPACE;
                    break;
                case STATE_SPACE:
                    if (![alpha characterIsMember:ch])
                        return i;
            }
        }
		
        return length;
    }
    else {
        i--;
        if (![alpha characterIsMember:[string characterAtIndex:location]])
            state = STATE_INIT;
		
        for (; i >= 0; i--) {
            unichar ch = [string characterAtIndex:i];
            switch (state) {
                case STATE_INIT:
                    if (![alpha characterIsMember:ch])
                        state = STATE_ALNUM;
                    break;
                case STATE_ALNUM:
                    if ([alpha characterIsMember:ch])
                        state = STATE_SPACE;
                    break;
                case STATE_SPACE:
                    if (![alpha characterIsMember:ch])
                        return i+1;
            }
        }
		
        return 0;
    }
	
    return NSNotFound;
}

#pragma mark -
#pragma mark Calculating Ranges

static BOOL _NSParagraphContainsTextBlock(NSParagraphStyle *style, NSTextBlock *block) {
   return style != nil && block != nil && [[style textBlocks] containsObject:block];
}

static BOOL _NSParagraphContainsTextTable(NSParagraphStyle *style, NSTextTable *table) {
   if (style == nil || table == nil)
      return NO;
   for (id block in [style textBlocks]) {
      if (block == table)
         return YES;
      if ([block isKindOfClass:[NSTextTableBlock class]] && [(NSTextTableBlock *)block table] == table)
         return YES;
   }
   return NO;
}

-(int)itemNumberInTextList:(NSTextList *)list atIndex:(unsigned)index {
   NSRange listRange = [self rangeOfTextList:list atIndex:index];
   if (listRange.location == NSNotFound || index < listRange.location)
      return 0;

   NSString *str = [self string];
   NSUInteger limit = MIN((NSUInteger)index, NSMaxRange(listRange));
   int itemNumber = 1;
   NSUInteger pos = listRange.location;
   while (pos < limit) {
      NSRange nl = [str rangeOfString:@"\n" options:0 range:NSMakeRange(pos, limit - pos)];
      if (nl.location == NSNotFound)
         break;
      itemNumber++;
      pos = NSMaxRange(nl);
   }
   return itemNumber;
}

-(NSRange)rangeOfTextBlock:(NSTextBlock *)block atIndex:(unsigned)index {
   NSUInteger length = [self length];
   if (block == nil || index >= length)
      return NSMakeRange(NSNotFound, 0);

   NSRange eff;
   NSParagraphStyle *style = [self attribute:NSParagraphStyleAttributeName atIndex:index effectiveRange:&eff];
   if (!_NSParagraphContainsTextBlock(style, block))
      return NSMakeRange(NSNotFound, 0);

   NSUInteger start = eff.location;
   NSUInteger end = NSMaxRange(eff);
   while (start > 0) {
      NSRange prevEff;
      NSParagraphStyle *prevStyle = [self attribute:NSParagraphStyleAttributeName atIndex:start - 1 effectiveRange:&prevEff];
      if (!_NSParagraphContainsTextBlock(prevStyle, block))
         break;
      start = prevEff.location;
   }
   while (end < length) {
      NSRange nextEff;
      NSParagraphStyle *nextStyle = [self attribute:NSParagraphStyleAttributeName atIndex:end effectiveRange:&nextEff];
      if (!_NSParagraphContainsTextBlock(nextStyle, block))
         break;
      end = NSMaxRange(nextEff);
   }
   return NSMakeRange(start, end - start);
}

-(NSRange)rangeOfTextList:(NSTextList *)list atIndex:(unsigned)index {
   NSUInteger length = [self length];
   if (list == nil || index >= length)
      return NSMakeRange(NSNotFound, 0);

   NSRange eff;
   NSParagraphStyle *style = [self attribute:NSParagraphStyleAttributeName atIndex:index effectiveRange:&eff];
   if (style == nil || ![[style textLists] containsObject:list])
      return NSMakeRange(NSNotFound, 0);

   NSUInteger start = eff.location;
   NSUInteger end = NSMaxRange(eff);
   while (start > 0) {
      NSRange prevEff;
      NSParagraphStyle *prevStyle = [self attribute:NSParagraphStyleAttributeName atIndex:start - 1 effectiveRange:&prevEff];
      if (prevStyle == nil || ![[prevStyle textLists] containsObject:list])
         break;
      start = prevEff.location;
   }
   while (end < length) {
      NSRange nextEff;
      NSParagraphStyle *nextStyle = [self attribute:NSParagraphStyleAttributeName atIndex:end effectiveRange:&nextEff];
      if (nextStyle == nil || ![[nextStyle textLists] containsObject:list])
         break;
      end = NSMaxRange(nextEff);
   }
   return NSMakeRange(start, end - start);
}

-(NSRange)rangeOfTextTable:(NSTextTable *)table atIndex:(unsigned)index {
   NSUInteger length = [self length];
   if (table == nil || index >= length)
      return NSMakeRange(NSNotFound, 0);

   NSRange eff;
   NSParagraphStyle *style = [self attribute:NSParagraphStyleAttributeName atIndex:index effectiveRange:&eff];
   if (!_NSParagraphContainsTextTable(style, table))
      return NSMakeRange(NSNotFound, 0);

   NSUInteger start = eff.location;
   NSUInteger end = NSMaxRange(eff);
   while (start > 0) {
      NSRange prevEff;
      NSParagraphStyle *prevStyle = [self attribute:NSParagraphStyleAttributeName atIndex:start - 1 effectiveRange:&prevEff];
      if (!_NSParagraphContainsTextTable(prevStyle, table))
         break;
      start = prevEff.location;
   }
   while (end < length) {
      NSRange nextEff;
      NSParagraphStyle *nextStyle = [self attribute:NSParagraphStyleAttributeName atIndex:end effectiveRange:&nextEff];
      if (!_NSParagraphContainsTextTable(nextStyle, table))
         break;
      end = NSMaxRange(nextEff);
   }
   return NSMakeRange(start, end - start);
}

#pragma mark -
#pragma mark Generating Data

-(NSFileWrapper *)RTFDFileWrapperFromRange:(NSRange)range documentAttributes:(NSDictionary *)attributes {
   NSData *rtfData = [self RTFFromRange:range documentAttributes:attributes];
   if (rtfData == nil)
      return nil;

   NSFileWrapper *txtWrapper = [[[NSFileWrapper alloc] initRegularFileWithContents:rtfData] autorelease];
   [txtWrapper setPreferredFilename:@"TXT.rtf"];
   NSDictionary *wrappers = [NSDictionary dictionaryWithObject:txtWrapper forKey:@"TXT.rtf"];
   NSFileWrapper *dirWrapper = [[[NSFileWrapper alloc] initDirectoryWithFileWrappers:wrappers] autorelease];

   NSUInteger end = MIN(NSMaxRange(range), [self length]);
   NSUInteger idx = range.location;
   while (idx < end) {
      NSRange eff;
      NSTextAttachment *attachment = [self attribute:NSAttachmentAttributeName atIndex:idx effectiveRange:&eff];
      if (attachment != nil && [attachment fileWrapper] != nil)
         [dirWrapper addFileWrapper:[attachment fileWrapper]];
      idx = (eff.length == 0) ? idx + 1 : NSMaxRange(eff);
   }
   return dirWrapper;
}

-(NSData *)RTFDFromRange:(NSRange)range documentAttributes:(NSDictionary *)attributes {
    return [NSRichTextWriter dataWithAttributedString: self range:range];
}

-(NSData *)RTFFromRange:(NSRange)range documentAttributes:(NSDictionary *)attributes {
    return [NSRichTextWriter dataWithAttributedString: self range:range];
}


-(NSData *)dataFromRange:(NSRange)range documentAttributes:(NSDictionary *)attributes error:(NSError **)error {
   if (NSMaxRange(range) > [self length]) {
      if (error != NULL)
         *error = [NSError errorWithDomain:NSCocoaErrorDomain code:256 userInfo:nil];
      return nil;
   }
   NSString *docType = [attributes objectForKey:@"DocumentType"];
   if (docType == nil)
      docType = [attributes objectForKey:@"NSDocumentTypeDocumentAttribute"];

   NSData *data = nil;
   if ([docType isEqualToString:@"NSPlainText"] || [docType isEqualToString:@"NSPlainTextDocumentType"]) {
      NSString *sub = [[self string] substringWithRange:range];
      data = [sub dataUsingEncoding:NSUTF8StringEncoding];
   } else if ([docType isEqualToString:@"NSHTML"] || [docType isEqualToString:@"NSHTMLTextDocumentType"]) {
      NSMutableString *sub = [[[[self string] substringWithRange:range] mutableCopy] autorelease];
      [sub replaceOccurrencesOfString:@"&" withString:@"&amp;" options:0 range:NSMakeRange(0, [sub length])];
      [sub replaceOccurrencesOfString:@"<" withString:@"&lt;" options:0 range:NSMakeRange(0, [sub length])];
      [sub replaceOccurrencesOfString:@">" withString:@"&gt;" options:0 range:NSMakeRange(0, [sub length])];
      [sub replaceOccurrencesOfString:@"\n" withString:@"<br>\n" options:0 range:NSMakeRange(0, [sub length])];
      NSString *html = [NSString stringWithFormat:@"<!DOCTYPE html><html><body>%@</body></html>", sub];
      data = [html dataUsingEncoding:NSUTF8StringEncoding];
   } else if ([docType isEqualToString:@"NSRTFD"] || [docType isEqualToString:@"NSRTFDTextDocumentType"]) {
      data = [self RTFDFromRange:range documentAttributes:attributes];
   } else {
      data = [self RTFFromRange:range documentAttributes:attributes];
   }
   if (data == nil && error != NULL)
      *error = [NSError errorWithDomain:NSCocoaErrorDomain code:512 userInfo:nil];
   return data;
}

-(NSData *)docFormatFromRange:(NSRange)range documentAttributes:(NSDictionary *)attributes {
   return [self RTFFromRange:range documentAttributes:attributes];
}

-(NSFileWrapper *)fileWrapperFromRange:(NSRange)range documentAttributes:(NSDictionary *)attributes error:(NSError **)error {
   NSString *docType = [attributes objectForKey:@"DocumentType"];
   if (docType == nil)
      docType = [attributes objectForKey:@"NSDocumentTypeDocumentAttribute"];
   if ([docType isEqualToString:@"NSRTFD"] || [docType isEqualToString:@"NSRTFDTextDocumentType"]) {
      NSFileWrapper *wrapper = [self RTFDFileWrapperFromRange:range documentAttributes:attributes];
      if (wrapper == nil && error != NULL)
         *error = [NSError errorWithDomain:NSCocoaErrorDomain code:512 userInfo:nil];
      return wrapper;
   }
   NSData *data = [self dataFromRange:range documentAttributes:attributes error:error];
   if (data == nil)
      return nil;
   return [[[NSFileWrapper alloc] initRegularFileWithContents:data] autorelease];
}

#pragma mark -
#pragma mark Drawing the string

- (void)drawAtPoint:(NSPoint)point
{
	NSStringDrawer* drawer = [NSStringDrawer sharedStringDrawer];
	[drawer drawAttributedString: self atPoint: point inSize: NSZeroSize];
}

- (void)drawInRect:(NSRect)rect
{
	NSStringDrawer* drawer = [NSStringDrawer sharedStringDrawer];
	[drawer drawAttributedString: self inRect: rect];
}

- (void)drawWithRect:(NSRect)rect options:(NSStringDrawingOptions)options
{
	NSStringDrawer* drawer = [NSStringDrawer sharedStringDrawer];
	[drawer drawAttributedString: self inRect: rect];
}

- (NSSize)size
{
	NSStringDrawer* drawer = [NSStringDrawer sharedStringDrawer];
	NSSize size = [drawer sizeOfAttributedString: self inSize:NSZeroSize];
	return size;
}

#pragma mark -
#pragma mark Getting the Bounding Rectangle of Rendered Strings

-(NSRect)boundingRectWithSize:(NSSize)size options:(NSStringDrawingOptions)options {
   NSSize constraint = size;
   if (constraint.width <= 0 && constraint.height <= 0) {
      constraint = NSZeroSize;
   } else {
      if (constraint.width <= 0)
         constraint.width = NSStringDrawerLargeDimension;
      if (constraint.height <= 0)
         constraint.height = NSStringDrawerLargeDimension;
   }
   NSSize measured = [[NSStringDrawer sharedStringDrawer] sizeOfAttributedString:self inSize:constraint];
   return NSMakeRect(0, 0, measured.width, measured.height);
}

#pragma mark -
#pragma mark Testing String Data Sources

+ (NSArray*)textTypes
{
   return [NSArray arrayWithObjects:@"public.rtf", @"public.rtfd", @"com.apple.rtfd", @"public.html", @"public.plain-text", nil];
}

+ (NSArray*)textUnfilteredTypes
{
   return [NSArray arrayWithObjects:@"public.rtf", @"public.rtfd", @"com.apple.rtfd", @"public.html", @"public.plain-text", nil];
}

#pragma mark -
#pragma mark Deprecated in 10.5

+(NSArray *)textFileTypes {
   return [NSArray arrayWithObjects:@"rtf", @"rtfd", @"html", @"htm", @"txt", @"text", nil];
}

+(NSArray *)textPasteboardTypes {
   return [NSArray arrayWithObjects:NSPasteboardTypeRTF, NSPasteboardTypeRTFD, NSPasteboardTypeHTML, NSPasteboardTypeString,
                                      NSRTFPboardType, NSRTFDPboardType, NSStringPboardType, nil];
}

+(NSArray *)textUnfilteredFileTypes {
   return [self textFileTypes];
}

+(NSArray *)textUnfilteredPasteboardTypes {
   return [self textPasteboardTypes];
}


@end

#pragma mark -
#pragma mark Private

NSFont *NSFontAttributeInDictionary(NSDictionary *dictionary) {
   NSFont *font=[dictionary objectForKey:NSFontAttributeName];

   if(font==nil)
    font=[NSFont fontWithName:@"Inter-Regular" size:12.0];

   return font;
}

NSColor *NSForegroundColorAttributeInDictionary(NSDictionary *dictionary) {
   NSColor *color=[dictionary objectForKey:NSForegroundColorAttributeName];

   if(color==nil)
    color=[NSColor blackColor];

   return color;
}

NSParagraphStyle *NSParagraphStyleAttributeInDictionary(NSDictionary *dictionary) {
   NSParagraphStyle  *style=[dictionary objectForKey:NSParagraphStyleAttributeName];

   if(style==nil)
    style=[NSParagraphStyle defaultParagraphStyle];

   return style;
}

