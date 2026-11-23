/* Copyright (c) 2008 Johannes Fortmann
   Copyright (c) 2009 Christopher J. W. Lloyd - <cjwl@objc.net>
 
 Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:
 
 The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
 
 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import "O2Font_FT.h"
#import <Onyx2D/O2Font_freetype.h>
#include <freetype2/freetype/tttables.h>
#include <freetype2/freetype/ftadvanc.h>

O2FontRef O2FontCreateWithFontName_platform(NSString *name) {
    return [[O2Font_FT alloc] initWithFontName:name];
}

O2FontRef O2FontCreateWithDataProvider_platform(O2DataProviderRef provider) {
#ifdef FREETYPE_PRESENT
    return [[O2Font_freetype alloc] initWithDataProvider:provider];
#else
    return nil;
#endif
    
}

@implementation O2Font(FreeType)

/* This category exists only to install the FreeType-backed concrete class.
 * Without a receiver guard it would also hijack [O2FontSubclass alloc].
 */
+allocWithZone:(NSZone *)zone {
   if (self == [O2Font class])
      return NSAllocateObject([O2Font_FT class],0,zone);

   return NSAllocateObject(self,0,zone);
}

@end

static NSMutableDictionary *sFileForName = nil;
static NSMutableDictionary *sCharSetForName = nil;

@interface O2Font_FT (FontNameMap)
+ (void)_buildFontFileMap;
@end

int O2FontNameCoverage(NSString *name, unichar c);

@implementation O2Font_FT

FT_Library O2FontSharedFreeTypeLibrary(){
   static FT_Library library=NULL;
   
   if(library==NULL){
    if(FT_Init_FreeType(&library)!=0)
     NSLog(@"FT_Init_FreeType failed");
   }
        
   return library;
}

FcConfig *O2FontSharedFontConfig() {
   static FcConfig *fontConfig=NULL;
   
   if(fontConfig==NULL){    fontConfig=FcInitLoadConfigAndFonts();   }
   
   return fontConfig;
}

/* One FcFontList per name is not cheap: measured 120-250 ms per call on this
 * image, and font substitution asks for every installed face in turn, so a
 * single CJK character in a Dock label cost 161 lookups -- 32 s of fontconfig
 * scanning inside a repaint.  The cache list is static, so build the whole
 * name table with one FcFontList and answer every lookup from memory; the
 * single-name query stays as the fallback for patterns the table misses. */
+(void)_buildFontFileMap {
   FcPattern   *pat = FcPatternCreate();
   FcObjectSet *props = FcObjectSetBuild(FC_FILE, FC_POSTSCRIPT_NAME, FC_FAMILY, FC_STYLE, FC_CHARSET, NULL);
   FcFontSet   *set = FcFontList(O2FontSharedFontConfig(), pat, props);

   sFileForName = [[NSMutableDictionary alloc] initWithCapacity:512];
   sCharSetForName = [[NSMutableDictionary alloc] initWithCapacity:512];
   if(set != NULL) {
      int i;
      for(i = 0; i < set->nfont; i++) {
         FcChar8 *file = NULL, *ps = NULL, *family = NULL, *style = NULL;
         if(FcPatternGetString(set->fonts[i], FC_FILE, 0, &file) != FcResultMatch || file == NULL)
            continue;
         FcPatternGetString(set->fonts[i], FC_POSTSCRIPT_NAME, 0, &ps);
         FcPatternGetString(set->fonts[i], FC_FAMILY, 0, &family);
         FcPatternGetString(set->fonts[i], FC_STYLE, 0, &style);

         NSString   *path = [NSString stringWithUTF8String:(const char *)file];
         FcCharSet  *cset = NULL;
         NSMutableArray *keys = [NSMutableArray array];

         if(path == nil)
            continue;
         FcPatternGetCharSet(set->fonts[i], FC_CHARSET, 0, &cset);
         if(ps != NULL)
            [keys addObject:[[NSString stringWithUTF8String:(const char *)ps] lowercaseString]];
         if(family != NULL) {
            NSString *fam = [NSString stringWithUTF8String:(const char *)family];
            [keys addObject:[fam lowercaseString]];
            if(style != NULL) {
               NSString *sty = [NSString stringWithUTF8String:(const char *)style];
               [keys addObject:[[NSString stringWithFormat:@"%@-%@", fam, sty] lowercaseString]];
               [keys addObject:[[NSString stringWithFormat:@"%@ %@", fam, sty] lowercaseString]];
            }
         }
         /* PostScript names are not always in fontconfig's cache, so also key
          * the table by the file's own name: substitution asks for faces by
          * PS name and a miss costs a full FcFontList. */
         {
            NSString *base = [[path lastPathComponent] stringByDeletingPathExtension];
            if([base length] > 0) {
               [keys addObject:[base lowercaseString]];
               [keys addObject:[[base stringByReplacingOccurrencesOfString:@" " withString:@""] lowercaseString]];
               if([base rangeOfString:@" "].location != NSNotFound)
                  [keys addObject:[[base stringByReplacingOccurrencesOfString:@" " withString:@"-"] lowercaseString]];
            }
         }
         for(NSString *key in keys) {
            if([sFileForName objectForKey:key] != nil && cset == NULL)
               continue;                    /* first face for this name wins */
            [sFileForName setObject:path forKey:key];
            if(cset != NULL)
               [sCharSetForName setObject:[NSValue valueWithPointer:FcCharSetCopy(cset)] forKey:key];
         }
      }
      FcFontSetDestroy(set);
   }
   FcPatternDestroy(pat);
   FcObjectSetDestroy(props);
}

+(NSString*)filenameForPattern:(NSString *)pattern {
   int i;

   pattern = [self nativeFontNameForPostscriptName:pattern];

   if(sFileForName == nil)
      [self _buildFontFileMap];

   {
      NSString *hit = [sFileForName objectForKey:[pattern lowercaseString]];
      if(hit != nil)
         return hit;
   }

   FcPattern *pat=FcNameParse((unsigned char*)[pattern UTF8String]);

   FcObjectSet *props=FcObjectSetBuild(FC_FILE, NULL);

   FcFontSet *set = FcFontList (O2FontSharedFontConfig(), pat, props);
   NSString* ret=NULL;
   for(i = 0; i < set->nfont && !ret; i++) {
      FcChar8 *filename;

      if (FcPatternGetString (set->fonts[i], FC_FILE, 0, &filename) == FcResultMatch) {
         ret=[NSString stringWithUTF8String:(char*)filename];
      }
   }

   if(ret != nil)
      [sFileForName setObject:ret forKey:[pattern lowercaseString]];

   FcPatternDestroy(pat);
   FcObjectSetDestroy(props);
   FcFontSetDestroy(set);
   return ret;
}

-initWithFontName:(NSString *)name {
   self = [super initWithFontName:name];

   NSString *filename=[[self class] filenameForPattern:name];
   if(filename==nil) {
    filename=[[self class] filenameForPattern:@""];
    
    if(filename==nil) {
      filename=@"/System/Library/Fonts/TTF/NimbusSans-Regular.ttf";
    }
   }
      
   FT_Error ret=FT_New_Face(O2FontSharedFreeTypeLibrary(),[filename fileSystemRepresentation],0,&_face);

   if(ret!=0)
    NSLog(@"FT_New_Face returned %d",ret);

   FT_Select_Charmap(_face, FT_ENCODING_UNICODE);
 //  FT_Set_Char_Size(_face,0,2048*64,72,72);

   if(!(_face->face_flags&FT_FACE_FLAG_SCALABLE))
    NSLog(@"FreeType font face is not scalable: %@", name);
    
   _unitsPerEm=(float)_face->units_per_EM;
   _ascent=_face->ascender;
   _descent=_face->descender;
   _leading=0;
   _capHeight=_face->height;
   _xHeight=_face->height;
   _italicAngle=0;
   _stemV=0;
   _bbox.origin.x=_face->bbox.xMin;
   _bbox.origin.y=_face->bbox.yMin;
   _bbox.size.width=_face->bbox.xMax-_face->bbox.xMin;
   _bbox.size.height=_face->bbox.yMax-_face->bbox.yMin;
   _numberOfGlyphs=_face->num_glyphs;
   _advances=NULL;

   return self;
}

-(void)dealloc {
   FT_Done_Face(_face);
}

-(FT_Face)face {
   return _face;
}

-(NSData *)copyTableForTag:(uint32_t)tag {
   FT_ULong length = 0;
   if (_face == NULL)
      return nil;
   if (FT_Load_Sfnt_Table(_face, (FT_ULong)tag, 0, NULL, &length) != 0 || length == 0)
      return nil;
   void *bytes = malloc(length);
   if (bytes == NULL)
      return nil;
   if (FT_Load_Sfnt_Table(_face, (FT_ULong)tag, 0, (FT_Byte *)bytes, &length) != 0) {
      free(bytes);
      return nil;
   }
   NSData *data = [NSData dataWithBytes:bytes length:(NSUInteger)length];
   free(bytes);
   return data;
}

-(O2Glyph)glyphWithGlyphName:(NSString *)name {
// FIXME: implement
   return 0;
}

-(void)fetchAdvances {
   O2Glyph glyph;

   FT_Set_Char_Size(_face,0,_unitsPerEm*64,72,72);

   _advances=NSZoneMalloc(NULL,sizeof(int)*_numberOfGlyphs);

   /* See the twin in Frameworks/Onyx2D/O2Font_freetype.m: decoding every
    * outline to read its advance turned the first string measurement of a
    * font into a minute-long stall. */
   for(glyph=0;glyph<_numberOfGlyphs;glyph++){
    FT_Fixed advance = 0;
    if(FT_Get_Advance(_face, glyph, FT_LOAD_DEFAULT, &advance) != 0)
        advance = 0;
    _advances[glyph] = (int)(advance >> 16);
   }
}

-(BOOL)coversCharacter:(unichar)c {
   if(_face == NULL)
      return NO;
   return FT_Get_Char_Index(_face, (FT_ULong)c) != 0;
}

@end

/* Does the face fontconfig knows by this name cover this character?  The
 * substitution walk asks that question of every installed face, and answering
 * it by loading the face (FT_New_Face + a coveredCharacterSet sweep) made one
 * unsupported character cost a minute.  The charsets are already in the font
 * list, so answer from memory: 1 covers, 0 does not, -1 unknown name. */
int O2FontNameCoverage(NSString *name, unichar c) {
   NSValue *v;

   if(sCharSetForName == nil)
      [O2Font_FT _buildFontFileMap];
   v = [sCharSetForName objectForKey:[name lowercaseString]];
   if(v == nil)
      return -1;
   return FcCharSetHasChar((FcCharSet *)[v pointerValue], (FcChar32)c) ? 1 : 0;
}

@implementation O2Font(FT)

+ (NSString *)nativeFontNameForPostscriptName:(NSString *)name
{
    if([name rangeOfString:@"-"].length == NSNotFound)
        return [NSString stringWithFormat:@"%@:style=Regular", name];
    return [name stringByReplacingOccurrencesOfString:@"-" withString:@":style="];
}

+ (NSString *)postscriptNameForNativeName:(NSString *)name
{
	return [[name stringByReplacingOccurrencesOfString:@":style="
        withString:@"-"] stringByReplacingOccurrencesOfString:@"-Regular"
        withString:@""];
}

+ (NSString *)postscriptNameForDisplayName:(NSString *)name
{
	return name;
}

+ (NSString *)displayNameForPostscriptName:(NSString *)name
{
	return name;
}

+ (NSString *)postscriptNameForFontName:(NSString *)name
{
	return name;
}

@end
