/* Copyright (c) 2006-2007 Christopher J. W. Lloyd

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import <AppKit/NSOpenPanel.h>
#import <AppKit/NSApplication.h>
#import <AppKit/NSDisplay.h>
#import <Foundation/NSURL.h>

@interface NSSavePanel (Private) 
-(void)_setFilename:(NSString*)filename;
@end

@implementation NSOpenPanel

+(NSOpenPanel *)openPanel {
   return [[self new] autorelease];
}

-init {
   [super init];
   _filenames=[NSArray new];
   [_dialogTitle release];
   _dialogTitle= [NSLocalizedStringFromTableInBundle(@"Open", nil, [NSBundle bundleForClass: [NSOpenPanel class]], @"The title of the open panel") copy];
   _allowsMultipleSelection=NO;
   _canChooseDirectories=NO;
   _canChooseFiles=YES;
   _resolvesAliases=YES;
   return self;
}

-(void)dealloc {
   [_filenames release];
   [super dealloc];
}

-(NSArray *)filenames {
   id ret=nil;
   @synchronized(self)
   {
      ret=[[_filenames copy] autorelease];
   }
   return ret;
}

-(NSArray *)URLs {
   NSArray        *paths=[self filenames];
   NSMutableArray *result=[NSMutableArray arrayWithCapacity:[paths count]];
   int             i,count=[paths count];
   
   for(i=0;i<count;i++)
    [result addObject:[NSURL fileURLWithPath:[paths objectAtIndex:i]]];
    
   return result;
}

-(int)runModalForDirectory:(NSString *)directory file:(NSString *)file types:(NSArray *)types {
   [self _setFilename:file];
   if(directory!=nil)
    [self setDirectory:directory];
   else
    directory=[self directory];
   return [[NSDisplay currentDisplay] openPanel:self runModalForDirectory:directory file:file types:types];
}

-(int)runModalForTypes:(NSArray *)types {
   return [self runModalForDirectory:[self directory] file:nil types:types];
}

-(int)runModalForDirectory:(NSString *)directory file:(NSString *)file {
   return [self runModalForDirectory:directory file:file types:nil];
}

-(int)runModal {
   return [self runModalForDirectory:nil file:nil types:nil];
}

-(BOOL)allowsMultipleSelection {
   return _allowsMultipleSelection;
}

-(BOOL)canChooseDirectories {
   return _canChooseDirectories;
}

-(BOOL)canChooseFiles {
   return _canChooseFiles;
}

-(BOOL)resolvesAliases {
   return _resolvesAliases;
}

-(void)setAllowsMultipleSelection:(BOOL)flag {
   _allowsMultipleSelection=flag;
}

-(void)setCanChooseDirectories:(BOOL)flag {
   _canChooseDirectories=flag;
}

-(void)setCanChooseFiles:(BOOL)flag {
   _canChooseFiles=flag;
}

-(void)setResolvesAliases:(BOOL)value {
   _resolvesAliases=value;
}

#pragma mark -
#pragma mark Sheet methods
- (void)beginSheetForDirectory:(NSString *)path
                          file:(NSString *)name 
                         types:(NSArray *)fileTypes
                modalForWindow:(NSWindow *)docWindow
                 modalDelegate:(id)modalDelegate 
                didEndSelector:(SEL)didEndSelector 
                   contextInfo:(void *)contextInfo
{
	/* A sheet is presented on the main thread: the panel runs modally and
	 * the delegate callback has to arrive on the main run loop. */
	int ret=[self runModalForDirectory:path file:name types:fileTypes];

	if(modalDelegate != nil && didEndSelector != NULL) {
		NSMethodSignature *signature=[modalDelegate methodSignatureForSelector:didEndSelector];
		if(signature != nil) {
			NSInvocation *inv=[NSInvocation invocationWithMethodSignature:signature];
			[inv setTarget:modalDelegate];
			[inv setSelector:didEndSelector];
			[inv setArgument:&self atIndex:2];
			[inv setArgument:&ret atIndex:3];
			[inv setArgument:&contextInfo atIndex:4];
			[inv retainArguments];
			[inv invoke];
		}
	}
}

/* The file browser asks the panel how it has to behave. */
- (BOOL)_panelIsOpenPanel {
   return YES;
}

- (BOOL)_panelCanChooseFiles {
   return _canChooseFiles;
}

- (BOOL)_panelCanChooseDirectories {
   return _canChooseDirectories;
}

- (BOOL)_panelAllowsMultipleSelection {
   return _allowsMultipleSelection;
}

- (void)_panelDidChoosePaths:(NSArray *)paths {
   @synchronized(self) {
      [_filenames release];
      _filenames=[paths copy];
   }
   if([paths count] > 0)
      [super _panelDidChoosePaths:paths];
}

@end
