/*
 * Copyright (c) 2006-2007 Christopher J. W. Lloyd <cjwl@objc.net>
 *               2009 Markus Hitter <mah@jump-ing.de>
 * Copyright (C) 2024 Zoe Knox <zoe@ravynsoft.com>
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to
 * deal in the Software without restriction, including without limitation the
 * rights to use, copy, modify, merge, publish, distribute, sublicense, and/or
 * sell copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
 * FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS
 * IN THE SOFTWARE.
 */

#include <fcntl.h>
#include <errno.h>
#include <unistd.h>
#include <stdio.h>
#include <time.h>
#include <sys/types.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <string.h>
#import <CoreGraphics/CGDirectDisplay.h>
#import <Onyx2D/O2Surface.h>
#import <Onyx2D/O2GraphicsState.h>
#import <AppKit/NSWindow.h>
#import <AppKit/NSWindow-Private.h>
#import <AppKit/NSThemeFrame.h>
#import <AppKit/NSSheetContext.h>
#import <AppKit/NSApplication.h>
#import <AppKit/NSScreen.h>
#import <AppKit/NSEvent.h>
#import <AppKit/NSEvent_CoreGraphics.h>
#import <objc/runtime.h>
#import <AppKit/NSColor.h>
#import <ApplicationServices/ApplicationServices.h>
#import <AppKit/NSGraphics.h>
#import <AppKit/NSMenu.h>
#import <AppKit/NSMenuItem.h>
#import <AppKit/NSPanel.h>
#import <AppKit/NSView.h>
#import <AppKit/NSImage.h>
#import <AppKit/NSDraggingManager.h>
#import <AppKit/NSCursor.h>
#import <AppKit/NSTextView.h>
#import <AppKit/NSTrackingArea.h>
#import <AppKit/NSToolbar.h>
#import <AppKit/NSWindowAnimationContext.h>
#import <AppKit/NSToolTipWindow.h>
#import <AppKit/NSDisplay.h>
#import <AppKit/NSRaise.h>
#import <AppKit/NSControl.h>
#import <AppKit/NSOpenGLView.h>
#import <AppKit/NSDocument.h>
#import <AppKit/NSDockTile.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSColorSpace.h>
#import <AppKit/NSAttributedString.h>
#import <WindowServer/message.h>
#import <WindowServer/rpc.h>
#import "O2Context_builtin_FT.h"

/* WindowServer RPC entry point, provided by libWindowServer on ravynOS.
 * Declared here as CoreGraphics/CGDirectDisplay.m does, since rpc.h only
 * carries the RPC codes, not the transport function. */
kern_return_t _windowServerRPC(void *data, size_t len, void *replyBuf, int *replyLen);
void CGNativeBorderFrameWidthsForStyle(unsigned styleMask, CGFloat *top, CGFloat *left,
                                       CGFloat *bottom, CGFloat *right);

/* FreeBSD mmap hint flags the ravynOS sys/mman.h does not define. Both are
 * hints only, so 0 is the correct no-op value (see BSD/usr.bin/
 * build-ravynos-utils.sh, which defines them the same way). */
#ifndef MAP_NOCORE
#define MAP_NOCORE 0
#endif
#ifndef MAP_NOSYNC
#define MAP_NOSYNC 0
#endif

NSString * const NSWindowDidBecomeKeyNotification=@"NSWindowDidBecomeKeyNotification";
NSString * const NSWindowDidResignKeyNotification=@"NSWindowDidResignKeyNotification";
NSString * const NSWindowDidBecomeMainNotification=@"NSWindowDidBecomeMainNotification";
NSString * const NSWindowDidResignMainNotification=@"NSWindowDidResignMainNotification";
NSString * const NSWindowWillMiniaturizeNotification=@"NSWindowWillMiniaturizeNotification";
NSString * const NSWindowDidMiniaturizeNotification=@"NSWindowDidMiniaturizeNotification";
NSString * const NSWindowDidDeminiaturizeNotification=@"NSWindowDidDeminiaturizeNotification";
NSString * const NSWindowDidMoveNotification=@"NSWindowDidMoveNotification";
NSString * const NSWindowDidResizeNotification=@"NSWindowDidResizeNotification";
NSString * const NSWindowDidUpdateNotification=@"NSWindowDidUpdateNotification";
NSString * const NSWindowWillCloseNotification=@"NSWindowWillCloseNotification";
NSString * const NSWindowWillMoveNotification=@"NSWindowWillMoveNotification";
NSString * const NSWindowWillStartLiveResizeNotification=@"NSWindowWillStartLiveResizeNotification";
NSString * const NSWindowDidEndLiveResizeNotification=@"NSWindowDidEndLiveResizeNotification";

NSString * const NSWindowWillAnimateNotification=@"NSWindowWillAnimateNotification";
NSString * const NSWindowAnimatingNotification=@"NSWindowAnimatingNotification";
NSString * const NSWindowDidAnimateNotification=@"NSWindowDidAnimateNotification";

// All measurements in pixel. Keep in sync with WSWindowRecord!!
const float WSWindowTitleHeight = 32;
const float WSWindowEdgePad = 2;

@interface NSToolbar (NSToolbar_privateForWindow)
- (void)_setWindow:(NSWindow *)window;
- (NSView *)_view;
-(CGFloat)visibleHeight;
-(void)layoutFrameSizeWithWidth:(CGFloat)width;
@end

@interface NSDockTile (NSWindow_private)
- (id)initWithOwner:(id)owner;
@end

@interface NSWindow ()

- (NSRect) zoomedFrame;

@end

static const char _kNSWindowRepresentedURLKey = 0;
static const char _kNSWindowMovableKey = 0;
static const char _kNSWindowDockTileKey = 0;
static const char _kNSWindowPreventsTerminationKey = 0;
static const char _kNSWindowPreferredBackingLocationKey = 0;
static const char _kNSWindowAllowsConcurrentViewDrawingKey = 0;
static const char _kNSWindowCanBecomeVisibleWithoutLoginKey = 0;
static const char _kNSWindowColorSpaceKey = 0;
static const char _kNSWindowSharingTypeKey = 0;
static const char _kNSWindowBorderThicknessKey = 0;
static const char _kNSWindowAutorecalcBorderKey = 0;
static const char _kNSWindowIsFullScreenKey = 0;
static const char _kNSWindowPreFullScreenFrameKey = 0;
static const char _kNSWindowPreFullScreenStyleMaskKey = 0;

#ifndef NSFullScreenWindowMask
#define NSFullScreenWindowMask (1 << 14)
#endif

@interface NSApplication(private)
-(void)_setMainWindow:(NSWindow *)window;
-(void)_setKeyWindow:(NSWindow *)window;
@end

@interface _NSKeyViewPosition : NSObject {
    NSView *_view;
    NSRect  _rect;
}

+(NSArray *)sortedKeyViewPositionsWithView:(NSView *)view;

-initWithView:(NSView *)view;

-(NSView *)view;

-(NSComparisonResult)compareKeyViewPosition:(_NSKeyViewPosition *)other;

@end

@implementation _NSKeyViewPosition

+(void)addKeyViewPositionsWithView:(NSView *)view toArray:(NSMutableArray *)array {
    [array addObject:[[[_NSKeyViewPosition alloc] initWithView:view] autorelease]];
    
    for(NSView *child in [view subviews])
        [self addKeyViewPositionsWithView:child toArray:array];
}

+(NSArray *)sortedKeyViewPositionsWithView:(NSView *)view {
    NSMutableArray *result=[NSMutableArray array];
    
    [self addKeyViewPositionsWithView:view toArray:result];
    [result sortUsingSelector:@selector(compareKeyViewPosition:)];
    
    return result;
}

-initWithView:(NSView *)view {
    _view=view;
    _rect=[[_view superview] convertRect:[_view frame] toView:nil];
    return self;
}

-(NSView *)view {
    return _view;
}

-(NSComparisonResult)compareKeyViewPosition:(_NSKeyViewPosition *)other {

    // Sort by larger Y (cartesian coordinates)
    if(NSMaxY(_rect)<NSMaxY(other->_rect))
        return NSOrderedDescending;
    else {    
        // Then sort by smaller X
        if(NSMinX(_rect)<NSMinX(other->_rect))
            return NSOrderedAscending;
        else
            return NSOrderedDescending;
    }
}

@end

@implementation NSWindow

/* Titlebar appearance (10.10+).  The window server draws our titlebar, so
 * these are remembered for -titlebarAppearsTransparent/-titleVisibility
 * queries; there is no translucent titlebar rendering yet. */
-(BOOL)titlebarAppearsTransparent {
   return _titlebarAppearsTransparent;
}

-(void)setTitlebarAppearsTransparent:(BOOL)flag {
   _titlebarAppearsTransparent = flag ? YES : NO;
}

-(NSInteger)titleVisibility {
   return _titleVisibility;
}

-(void)setTitleVisibility:(NSInteger)visibility {
   _titleVisibility = visibility;
}

/* Titlebar accessory view controllers (10.10+).  The window server has no
 * titlebar layout for them yet; keep the list so Gecko's fullscreen
 * titlebar tracker can be added, queried and removed. */
-(void)addTitlebarAccessoryViewController:(id)controller {
   if (controller == nil) return;
   if (_titlebarAccessoryViewControllers == nil)
      _titlebarAccessoryViewControllers = [[NSMutableArray alloc] init];
   [_titlebarAccessoryViewControllers addObject:controller];
}

-(void)insertTitlebarAccessoryViewController:(id)controller atIndex:(NSInteger)index {
   if (controller == nil) return;
   if (_titlebarAccessoryViewControllers == nil)
      _titlebarAccessoryViewControllers = [[NSMutableArray alloc] init];
   if (index < 0 || index > (NSInteger)[_titlebarAccessoryViewControllers count])
      index = (NSInteger)[_titlebarAccessoryViewControllers count];
   [_titlebarAccessoryViewControllers insertObject:controller atIndex:(NSUInteger)index];
}

-(void)removeTitlebarAccessoryViewControllerAtIndex:(NSInteger)index {
   if (index < 0 || index >= (NSInteger)[_titlebarAccessoryViewControllers count])
      return;
   [_titlebarAccessoryViewControllers removeObjectAtIndex:(NSUInteger)index];
}

-(NSArray *)titlebarAccessoryViewControllers {
   return _titlebarAccessoryViewControllers != nil ? _titlebarAccessoryViewControllers : [NSArray array];
}

-(id)appearance {
   return _appearance;
}

-(void)setAppearance:(id)appearance {
   if (_appearance != appearance) {
      [_appearance release];
      _appearance = [appearance retain];
   }
}

-(id)effectiveAppearance {
   if (_appearance != nil)
      return _appearance;
   return [NSAppearance currentAppearance];
}

-(NSInteger)animationBehavior {
   return _animationBehavior;
}

-(void)setAnimationBehavior:(NSInteger)behavior {
   _animationBehavior = behavior;
}

/* Private NSWindow counterpart: is this window the one whose modal
 * session is running? */
-(BOOL)_isRunningModal {
   return ([NSApp modalWindow] == self) ? YES : NO;
}

-(BOOL)isRestorable {
   return _restorable;
}

-(void)setRestorable:(BOOL)restorable {
   _restorable = restorable ? YES : NO;
}

-(NSInteger)titlebarSeparatorStyle {
   return _titlebarSeparatorStyle;
}

-(void)setTitlebarSeparatorStyle:(NSInteger)style {
   _titlebarSeparatorStyle = style;
}

-(void)toggleFullScreen:(id)sender {
   NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
   BOOL isFullScreen = [objc_getAssociatedObject(self, &_kNSWindowIsFullScreenKey) boolValue];

   if(!isFullScreen) {
    NSRect preFrame = _frame;
    NSUInteger preStyle = _styleMask;
    NSScreen *screen = [self screen] ?: [NSScreen mainScreen];
    NSRect targetFrame = screen != nil ? [screen frame] : _frame;

    [nc postNotificationName:@"NSWindowWillEnterFullScreenNotification" object:self];
    if([_delegate respondsToSelector:@selector(windowWillEnterFullScreen:)])
     [_delegate performSelector:@selector(windowWillEnterFullScreen:)
                     withObject:[NSNotification notificationWithName:@"NSWindowWillEnterFullScreenNotification" object:self]];

    objc_setAssociatedObject(self, &_kNSWindowPreFullScreenFrameKey,
                             [NSValue valueWithRect:preFrame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &_kNSWindowPreFullScreenStyleMaskKey,
                             [NSNumber numberWithUnsignedInteger:preStyle], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &_kNSWindowIsFullScreenKey,
                             [NSNumber numberWithBool:YES], OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    [self setStyleMask:(preStyle | NSFullScreenWindowMask)];
    if(!NSIsEmptyRect(targetFrame))
     [self setFrame:targetFrame display:YES animate:NO];

    [nc postNotificationName:@"NSWindowDidEnterFullScreenNotification" object:self];
    if([_delegate respondsToSelector:@selector(windowDidEnterFullScreen:)])
     [_delegate performSelector:@selector(windowDidEnterFullScreen:)
                     withObject:[NSNotification notificationWithName:@"NSWindowDidEnterFullScreenNotification" object:self]];
   } else {
    NSValue *savedFrameVal = objc_getAssociatedObject(self, &_kNSWindowPreFullScreenFrameKey);
    NSNumber *savedStyleVal = objc_getAssociatedObject(self, &_kNSWindowPreFullScreenStyleMaskKey);
    NSRect restoreFrame = savedFrameVal != nil ? [savedFrameVal rectValue] : _savedFrame;
    NSUInteger restoreStyle = savedStyleVal != nil ? [savedStyleVal unsignedIntegerValue] : (_styleMask & ~NSFullScreenWindowMask);

    [nc postNotificationName:@"NSWindowWillExitFullScreenNotification" object:self];
    if([_delegate respondsToSelector:@selector(windowWillExitFullScreen:)])
     [_delegate performSelector:@selector(windowWillExitFullScreen:)
                     withObject:[NSNotification notificationWithName:@"NSWindowWillExitFullScreenNotification" object:self]];

    objc_setAssociatedObject(self, &_kNSWindowIsFullScreenKey,
                             [NSNumber numberWithBool:NO], OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    [self setStyleMask:restoreStyle];
    if(!NSIsEmptyRect(restoreFrame))
     [self setFrame:restoreFrame display:YES animate:NO];

    [nc postNotificationName:@"NSWindowDidExitFullScreenNotification" object:self];
    if([_delegate respondsToSelector:@selector(windowDidExitFullScreen:)])
     [_delegate performSelector:@selector(windowDidExitFullScreen:)
                     withObject:[NSNotification notificationWithName:@"NSWindowDidExitFullScreenNotification" object:self]];
   }
}

static BOOL _allowsAutomaticWindowTabbing = YES;

/* Automatic window tabbing (macOS 10.12).  There is no tabbing UI here
 * yet; the flag is remembered so applications that disable it for their
 * own windows see a consistent answer. */
+(BOOL)allowsAutomaticWindowTabbing {
   return _allowsAutomaticWindowTabbing;
}

+(void)setAllowsAutomaticWindowTabbing:(BOOL)allow {
   _allowsAutomaticWindowTabbing = allow ? YES : NO;
}

+(NSWindowDepth)defaultDepthLimit {
   return 0;
}

+(NSRect)frameRectForContentRect:(NSRect)contentRect styleMask:(unsigned)styleMask {
   return CGOutsetRectForNativeWindowBorder(contentRect,styleMask);
}

+(NSRect)contentRectForFrameRect:(NSRect)frameRect styleMask:(unsigned)styleMask {
   return CGInsetRectForNativeWindowBorder(frameRect,styleMask);
}

+(float)minFrameWidthWithTitle:(NSString *)title styleMask:(unsigned)styleMask {
   CGFloat top, left, bottom, right;
   CGFloat controlsWidth = 0.0;
   CGFloat titleWidth = 0.0;

   if((styleMask & NSTitledWindowMask) == 0)
    return 0.0f;

   CGNativeBorderFrameWidthsForStyle(styleMask, &top, &left, &bottom, &right);
   /* Mirror NSThemeFrame control geometry: 10px spacing + 14px diameter. */
   controlsWidth = 10.0;
   if(styleMask & NSClosableWindowMask)
    controlsWidth += 24.0;
   if(styleMask & NSMiniaturizableWindowMask)
    controlsWidth += 24.0;
   if(styleMask & NSResizableWindowMask)
    controlsWidth += 24.0;
   if(controlsWidth <= 10.0)
    controlsWidth += 24.0;
   controlsWidth += 12.0;

   if([title length] > 0) {
    NSFont *font = [NSFont boldSystemFontOfSize:13] ?: [NSFont systemFontOfSize:13];
    if(font != nil) {
     NSDictionary *attrs = [NSDictionary dictionaryWithObject:font forKey:NSFontAttributeName];
     titleWidth = [title sizeWithAttributes:attrs].width;
    }
   }

   return (float)ceil(left + right + controlsWidth + titleWidth + 12.0);
}

+(NSInteger)windowNumberAtPoint:(NSPoint)point belowWindowWithWindowNumber:(NSInteger)window {
   if(window == 0) {
    struct wsRPCDragHitTest args;
    struct wsRPCDragHitTest reply;
    int len = sizeof(reply);

    memset(&args, 0, sizeof(args));
    memset(&reply, 0, sizeof(reply));
    args.base.code = kWSDragHitTest;
    args.x = point.x;
    args.y = point.y;

    if(_windowServerRPC(&args, sizeof(args), &reply, &len) == KERN_SUCCESS && reply.found != 0)
     return (NSInteger)reply.windowID;
   }

   NSArray *windows = [NSApp orderedWindows];
   if([windows count] == 0)
    windows = [NSApp windows];

   BOOL pastTarget = (window == 0);
   for(NSWindow *win in windows) {
    NSInteger num = [win windowNumber];
    if(!pastTarget) {
     if(num == window)
      pastTarget = YES;
     continue;
    }
    if(num != 0 && [win isVisible] && ![win isMiniaturized] && NSPointInRect(point, [win frame]))
     return num;
   }

   return 0;
}

+(NSArray *)windowNumbersWithOptions:(NSWindowNumberListOptions)options {
   NSMutableArray *numbers = [NSMutableArray array];
   NSArray *windows = [NSApp windows];

   (void)options;
   for(NSWindow *win in windows) {
    NSInteger num = [win windowNumber];
    if(num != 0 && [win isVisible])
     [numbers addObject:[NSNumber numberWithInteger:num]];
   }

   return numbers;
}

+(void)removeFrameUsingName:(NSString *)name {
   if([name length] == 0)
    return;

   NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
   NSString *exactKey = [NSString stringWithFormat:@"NSWindow frame %@", name];
   NSString *prefixKey = [NSString stringWithFormat:@"NSWindow frame %@ ", name];
   NSArray *allKeys = [[defaults dictionaryRepresentation] allKeys];

   for(NSString *key in allKeys) {
    if([key isEqualToString:exactKey] || [key hasPrefix:prefixKey])
     [defaults removeObjectForKey:key];
   }
}

/* Class entry point: build a fresh control at the standard diameter for
 * the requested style mask. A borderless mask has no titlebar, so there
 * is nothing to place. */
+(NSButton *)standardWindowButton:(NSWindowButton)requested forStyleMask:(unsigned)styleMask {
   static const float controlDiameter = 14;
   NSButton *control;

   if (styleMask == NSBorderlessWindowMask)
      return nil;
   control = [[NSButton alloc] initWithFrame:
       NSMakeRect(0, 0, controlDiameter, controlDiameter)];
   return control;
}

+(void)menuChanged:(NSMenu *)menu {
   (void)menu;
}

-(void)encodeWithCoder:(NSCoder *)coder {
   if([coder allowsKeyedCoding]) {
    [coder encodeRect:_frame forKey:@"NSWindowRect"];
    [coder encodeInteger:(NSInteger)_styleMask forKey:@"NSWindowStyleMask"];
    [coder encodeInteger:(NSInteger)_backingType forKey:@"NSWindowBacking"];
    if(_title != nil)
     [coder encodeObject:_title forKey:@"NSWindowTitle"];
   }
}

// This is Apple private API
+(Class)frameViewClassForStyleMask:(unsigned int)styleMask {
   return [NSThemeFrame class];
}

-init {
    return [self initWithContentRect:NSMakeRect(100,100,100,100) styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
}

-initWithCoder:(NSCoder *)coder {
  [NSException raise:NSInvalidArgumentException format:@"-[%@ %s] is not implemented for coder %@",isa,sel_getName(_cmd),coder];
   return self;
}

-initWithContentRect:(NSRect)contentRect styleMask:(unsigned int)styleMask backing:(unsigned)backing defer:(BOOL)defer screen:(NSScreen *)screen {
    NSRect backgroundFrame;
    NSRect contentViewFrame;

    /* WindowServer routes drag events by matching windowID against every
     * app's windows with no pid namespace, so a number minted from the
     * object address collides across processes (no ASLR: two apps' first
     * window sits at the same address and drags went to the wrong app).
     * pid<<16 | per-process sequence is unique system-wide and opaque to
     * every consumer. */
    {
        static int seq = 0;
        _number = (int)(((getpid() & 0xffff) << 16) | (seq++ & 0xffff));
    }
    _styleMask=styleMask;
    _frame=[self frameRectForContentRect:contentRect];    _frame=[self constrainFrameRect: _frame toScreen: [NSScreen mainScreen]];    _level=NSNormalWindowLevel;
    /* A new NSWindow is not on screen until it is ordered in, so the server
     * record starts HIDDEN.  Creating it NORMAL put a full-screen, normal
     * level window in front of everything for as long as it took the client to
     * fix the level up (the Dock's desktop window is the extreme case: it
     * swallowed every click on the screen until its setLevel: arrived).  It
     * also made windows flash before the app had drawn them. */
    struct wsRPCWindow data = {
        { kWSWindowCreate, sizeof(struct wsRPCWindow) - sizeof(struct wsRPCBase) },
        _number, _frame.origin.x, _frame.origin.y,
        _frame.size.width, _frame.size.height, _styleMask, HIDDEN, {'\0'}, _level
    };
    struct wsRPCSimple reply = {0};
    int len = sizeof(reply);    kern_return_t ret = _windowServerRPC(&data, sizeof(data), &reply, &len);
    /* Bounded trace: a window that a client asks for and never gets is the
     * hardest kind of failure to see from outside -- there is no record at all
     * unless the server logs a CREATE, and a nil return here is silent. */
    fprintf(stderr, "[NSWIN] pid=%d style=0x%x asked=%dx%d rc=%d frame=%d,%d %dx%d\n",
            (int)getpid(), (unsigned)styleMask,
            (int)contentRect.size.width, (int)contentRect.size.height, (int)ret,
            (int)_frame.origin.x, (int)_frame.origin.y,
            (int)_frame.size.width, (int)_frame.size.height);
    /* The size an application asks for is its own business, but a *tiny* one is
     * worth seeing exactly: print the four doubles as the callee received them,
     * and who called.  A plausible fraction (3.0) means the caller computed it;
     * denormals or junk mean a getter above us handed back something it should
     * not have. */
    {
        uint64_t raw[4];
        memcpy(raw, &contentRect, sizeof(raw));
        fprintf(stderr, "[NSRAWC] pid=%d caller=%p rect=(%g,%g,%g,%g) bits=%llx,%llx,%llx,%llx\n",
                (int)getpid(), __builtin_return_address(0),
                contentRect.origin.x, contentRect.origin.y,
                contentRect.size.width, contentRect.size.height,
                (unsigned long long)raw[0], (unsigned long long)raw[1],
                (unsigned long long)raw[2], (unsigned long long)raw[3]);
    }
    if(ret != KERN_SUCCESS)
        return nil;

    _preferredScreen = screen;

   backgroundFrame.origin=NSMakePoint(0,0);
   backgroundFrame.size=_frame.size;
   contentViewFrame=[self contentRectForFrameRect:backgroundFrame];
   
   _savedFrame = _frame;
	
   _backingType=backing;
   _minSize=NSMakeSize(0,0);
	// "The default maximum size of a window is {FLT_MAX, FLT_MAX}"
   _maxSize=NSMakeSize(FLT_MAX,FLT_MAX);

   _title=@"";
   _miniwindowTitle=@"";

   _menu=nil;

   _backgroundView=[[[[self class] frameViewClassForStyleMask:styleMask] alloc] initWithFrame:backgroundFrame];
   [_backgroundView setAutoresizesSubviews:YES];
   [_backgroundView setAutoresizingMask:NSViewWidthSizable|NSViewHeightSizable];
   [_backgroundView _setWindow:self];
   [_backgroundView setNextResponder:self];

   _contentView=[[NSView alloc] initWithFrame:contentViewFrame];
   [_contentView setAutoresizesSubviews:YES];
   [_contentView setAutoresizingMask:NSViewWidthSizable|NSViewHeightSizable];

   _backgroundColor=[[NSColor windowBackgroundColor] copy];

   _delegate=nil;
   _firstResponder=self;
   _sharedFieldEditor=nil;
   _currentFieldEditor=nil;
   _draggedTypes=nil;

   _trackingAreas=nil;
   _allowsToolTipsWhenApplicationIsInactive=NO;

   _sheetContext=nil;

   _isVisible=NO;
   _isDocumentEdited=NO;

   _makeSureIsOnAScreen=YES;

   _acceptsMouseMovedEvents=NO;
   _excludedFromWindowsMenu=NO;
   _isDeferred=defer;
   _isOneShot=NO;
   _useOptimizedDrawing=NO;
   /* ARC callers (Dock, Filer, SystemUIServer) hold windows in strong refs.
    * -close does 'if(_releaseWhenClosed) [self autorelease]', which is the
    * classic MRR contract but releases a window ARC is still owning -- the
    * object is freed and the next access trips 'overreleased while already
    * deallocating'.  Default to NO; the few AppKit windows that really do
    * want close to be the release (combo/popup boxes, the splash) set it
    * explicitly. */
   _releaseWhenClosed=NO;
   _hidesOnDeactivate=NO;
   _viewsNeedDisplay=YES;
   _flushNeeded=YES;

   _isInLiveResize=NO;

   _resizeIncrements=NSMakeSize(1,1);
   _contentResizeIncrements=NSMakeSize(1,1);
   
   _autosaveFrameName=nil;

   _threadToContext=[[NSMutableDictionary alloc] init];
   
   [_backgroundView addSubview:_contentView];
   [_backgroundView setNeedsDisplay:YES];
	if (!(_styleMask & NSAppKitPrivateWindow)) {
		[[NSApplication sharedApplication] _addWindow:self];
	}

    _deviceDictionary = [NSMutableDictionary new];
    //_cglContext = NULL;
    //_caContext = NULL;
    _display = [NSDisplay currentDisplay];
    _isZoomed = NO;
    _isMiniaturized = NO;

    buffer = NULL;
    shmPath = [[NSString stringWithFormat:@"/win_%u_%u", getpid(), _number] retain];

    _context = [self cgContext];
    [[NSDraggingManager draggingManager] registerWindow:self dragTypes:nil];
    return self;
}

// FIX, relocate contentRect
-initWithContentRect:(NSRect)contentRect styleMask:(unsigned)styleMask backing:(unsigned)backing defer:(BOOL)defer {
   return [self initWithContentRect:contentRect styleMask:styleMask backing:backing defer:defer screen:nil];
}

-(NSWindow *)initWithWindowRef:(void *)carbonRef {
   NSUnimplementedMethod();
   return nil;
}

-(void)dealloc {
    [[NSDraggingManager draggingManager] unregisterWindow:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if(_context)
        [_context release];
    if(buffer && bufsize)
        munmap(buffer, bufsize);
    shm_unlink([shmPath UTF8String]);
    [shmPath release];
    //if(_cglContext)
    //    [_cglContext release];
    //if(_caContext)
    //    [_caContext release];
    [_deviceDictionary release];
    [_childWindows release];
    [_representedFilename release];
    [_title release];
    [_miniwindowTitle release];
    [_miniwindowImage release];
    [_backgroundView _setWindow:nil];
    [_backgroundView release];
    [_menu release];
    [_contentView release];
    [_backgroundColor release];
    [_sharedFieldEditor release];
    [_draggedTypes release];
    [_trackingAreas release];
    [_autosaveFrameName release];
    [_threadToContext release];
    [_undoManager release];
    [NSApp _removeWindow:self];

    [super dealloc];
}

-(O2Context *) createCGContextIfNeeded
{
    if(_context == nil) {
        /* A previously created context is still referenced by any
         * NSGraphicsContext that wrapped it (graphicsContextWithGraphicsPort:
         * retains the port) and by whatever grabbed the current context before
         * this window was ordered front.  Must release it and drop our mapping
         * of its bytes before allocating a new one, or those holders draw into
         * a surface we have already torn down.
         *
         * Dealloc order matters: -release can run -dealloc on the context,
         * which releases its O2Surface; O2Surface's dealloc only drops the
         * cached pixelBytes pointer for externally-supplied storage, it never
         * frees it, so unmapping after the release is safe. */
        NSValue *curKey = [NSValue valueWithPointer:[NSThread currentThread]];
        [_threadToContext removeObjectForKey:curKey];
        [_context release];
        _context = nil;

        if(buffer != NULL && bufsize > 0)
            munmap(buffer, bufsize);

        /* The WindowServer owns this segment: it created it with the
         * window's pixel geometry and reads the client's pixels out of it.
         * Unlinking it here destroyed the server's file and split the surface
         * in two -- the client drew into a segment the server never saw.
         * Size the mapping from the integer window geometry so it matches
         * the server's 4 bytes-per-pixel buffer exactly. */
        int w = (int)_frame.size.width;
        int h = (int)_frame.size.height;
        /* A window that is still 0x0 has no pixels; mmap(0) is EINVAL.
         * Give it a context once its first resize assigns a size. */
        if (w <= 0 || h <= 0) {
            buffer = NULL;
            bufsize = 0;
            _context = nil;
            return nil;
        }
        bufsize = (int)((size_t)4 * (size_t)w * (size_t)h);
        buffer = NULL;
        for(int retry = 0; (buffer == MAP_FAILED || buffer == NULL) && retry < 10; retry++) {
            int shmfd = shm_open([shmPath UTF8String], O_RDWR, 0666);
            if(shmfd >= 0) {
                struct stat st;
                if(fstat(shmfd, &st) == 0 && st.st_size >= bufsize) {
                    buffer = mmap(NULL, bufsize, PROT_WRITE|PROT_READ, MAP_SHARED|MAP_NOCORE, shmfd, 0);
                }
                close(shmfd);
            }
            if(buffer == MAP_FAILED || buffer == NULL)
                usleep(5000);
        }
        if(buffer == MAP_FAILED || buffer == NULL) {
            /* Falling back to creating the segment means the server has not
             * published its new one yet: the client would then draw into a
             * private segment and its pixels never reach the compositor. */
            fprintf(stderr, "[NSWIN] shm self-create pid=%d win=%d %dx%d need=%d\n",
                    (int)getpid(), (int)_number, w, h, (int)bufsize);
            int shmfd = shm_open([shmPath UTF8String], O_RDWR | O_CREAT, 0666);
            if(shmfd >= 0) {
                ftruncate(shmfd, bufsize);
                buffer = mmap(NULL, bufsize, PROT_WRITE|PROT_READ, MAP_SHARED|MAP_NOCORE, shmfd, 0);
                close(shmfd);
            }
        }
        if(buffer == MAP_FAILED || buffer == NULL) {
            /* Never build a surface over a failed mapping -- the first draw
             * would fault in the rasteriser.  Leaving the window without a
             * context is a stale frame, not a crash. */
            NSLog(@"NSWindow %s: shm mapping failed for %d bytes: %s",
                  [shmPath UTF8String], (int)bufsize, strerror(errno));
            buffer = NULL;
            _context = nil;
            return nil;
        }
        O2ColorSpaceRef colorSpace = O2ColorSpaceCreateDeviceRGB();
        O2Surface *surface = [[O2Surface alloc] initWithBytes:buffer
                width:w height:h
                bitsPerComponent:8 bytesPerRow:4*w colorSpace:colorSpace
                bitmapInfo:kO2BitmapByteOrderDefault|kCGImageAlphaPremultipliedFirst];
        _context = [[O2Context_builtin_FT alloc] initWithSurface:surface flipped:NO];
        [surface release];

        /* Install this window's context as the thread's current one.
         *
         * The code this replaces did:
         *     NSGraphicsContext *gc = [NSGraphicsContext currentContext];
         *     if(gc != nil) [gc release];
         *     gc = [NSGraphicsContext graphicsContextWithGraphicsPort:_context
         *                                                      flipped:NO];
         * The unconditional release drops the context that was already
         * current -- including any context a caller is still holding -- and
         * replaces it with a freshly made one that nobody else owns.  The
         * released object is then handed back to callers of -graphicsContext
         * through -_threadToContext, so any view that grabbed it before the
         * window was ordered front ends up drawing into a freed context and
         * its pixels never reach the shm surface.
         *
         * -setCurrentContext: owns the reference it is given; hand the new
         * context to it without touching the previous one. */
        NSGraphicsContext *gc = [NSGraphicsContext
            graphicsContextWithGraphicsPort:_context flipped:NO];
        [NSGraphicsContext setCurrentContext:gc];
        NSValue *key = [NSValue valueWithPointer:[NSThread currentThread]];
        [_threadToContext setObject:gc forKey:key];
    }
    return _context;
}

-(CGContextRef)cgContext {
    return [self createCGContextIfNeeded];
}

-(void)setStyleMask:(NSUInteger)mask {
    _styleMask=mask;
    [_backgroundView resizeSubviewsWithOldSize:[_backgroundView frame].size];
    [_backgroundView setNeedsDisplay:YES]; // FIXME: verify this is done
    // FIXME: do we need to tell WS about the new style?
}

-(void)postNotificationName:(NSString *)name {
   [[NSNotificationCenter defaultCenter] postNotificationName:name
     object:self];
}

/* FIXME: I have no idea why this is using a different store for the context
 * than is used in NSGraphicsContext.m. _threadToContext only seems to be 
 * used here. Leave it for now but also set the other one, because NSThemeFrame
 * and others use that.
 */
-(NSGraphicsContext *)graphicsContext {
   NSValue           *key=[NSValue valueWithPointer:[NSThread currentThread]];
   NSGraphicsContext *result=[_threadToContext objectForKey:key];
   
   if(result==nil){
    result=[NSGraphicsContext graphicsContextWithWindow:self];
    [_threadToContext setObject:result forKey:key];
    [NSGraphicsContext setCurrentContext:result];
   }
   
   return result;
} 

-(NSDictionary *)deviceDescription {
   NSValue *resolution=[NSValue valueWithSize:NSMakeSize(96.0,96.0)];
   NSValue *size=[NSValue valueWithSize:[self frame].size];
   
   return [NSDictionary dictionaryWithObjectsAndKeys:
    resolution,NSDeviceResolution,
    NSDeviceRGBColorSpace,NSDeviceColorSpaceName,
    [NSNumber numberWithInt:8],NSDeviceBitsPerSample,
    [NSNumber numberWithBool:YES],NSDeviceIsScreen,
    size,NSDeviceSize,
    nil];
}

-(void *)windowRef {
   return NULL;
}

-(BOOL)allowsConcurrentViewDrawing {
   NSNumber *val = objc_getAssociatedObject(self, &_kNSWindowAllowsConcurrentViewDrawingKey);
   return val != nil ? [val boolValue] : NO;
}

-(void)setAllowsConcurrentViewDrawing:(BOOL)allows {
   objc_setAssociatedObject(self, &_kNSWindowAllowsConcurrentViewDrawingKey,
                            [NSNumber numberWithBool:allows ? YES : NO],
                            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

-(NSView *)contentView {
   return _contentView;
}

-(id)delegate {
   return _delegate;
}

-(NSString *)title {
   return _title;
}

-(NSView *)titlebarContainerView {
   /* Gecko fullscreen-titlebar tracker: back the content view area. */
   return _contentView;
}

-(NSView *)titlebarView {
   return nil;
}

-(NSString *)representedFilename {
   return _representedFilename;
}

-(NSURL *)representedURL {
   NSURL *url = objc_getAssociatedObject(self, &_kNSWindowRepresentedURLKey);
   if(url != nil)
    return url;
   if([_representedFilename length] > 0)
    return [NSURL fileURLWithPath:_representedFilename];
   return nil;
}

-(NSInteger)level {
   return _level;
}
-(void)setLevel:(NSInteger)value {
    _level = value;
    BOOL ok = [self _updateWSState];
    /* Stamped so it can be lined up with the server's own records: the Dock's
     * windows must not sit at normal level, and on some boots the server has
     * been seen holding one at level 4 for the whole session. */
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    fprintf(stderr, "[NSLEVEL] t=%ld win=%u -> %ld visible=%d rc=%d\n",
            (long)ts.tv_sec * 1000L + ts.tv_nsec / 1000000L,
            (unsigned)(uintptr_t)self, (long)value, (int)_isVisible, (int)ok);
}

-(NSRect)frame {
   return _frame;
}

-(unsigned)styleMask {
   return _styleMask;
}

-(NSBackingStoreType)backingType {
   return _backingType;
}

-(NSWindowBackingLocation)preferredBackingLocation {
   NSNumber *val = objc_getAssociatedObject(self, &_kNSWindowPreferredBackingLocationKey);
   return val != nil ? (NSWindowBackingLocation)[val unsignedIntegerValue] : NSWindowBackingLocationDefault;
}

-(void)setPreferredBackingLocation:(NSWindowBackingLocation)location {
   objc_setAssociatedObject(self, &_kNSWindowPreferredBackingLocationKey,
                            [NSNumber numberWithUnsignedInteger:(NSUInteger)location],
                            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

-(NSWindowBackingLocation)backingLocation {
   return NSWindowBackingLocationMainMemory;
}

-(NSSize)minSize {
   return _minSize;
}

-(NSSize)maxSize {
   return _maxSize;
}

-(NSSize)contentMinSize {
   return _contentMinSize;
}

-(NSSize)contentMaxSize {
   return _contentMaxSize;
}

-(BOOL)isOneShot {
   return _isOneShot;
}

-(BOOL)isOpaque {
   return _isOpaque;
}

-(BOOL)hasDynamicDepthLimit {
   return _dynamicDepthLimit;
}

-(BOOL)isReleasedWhenClosed {
   return _releaseWhenClosed;
}

-(BOOL)preventsApplicationTerminationWhenModal {
   NSNumber *val = objc_getAssociatedObject(self, &_kNSWindowPreventsTerminationKey);
   return val != nil ? [val boolValue] : YES;
}

-(void)setPreventsApplicationTerminationWhenModal:(BOOL)prevents {
   objc_setAssociatedObject(self, &_kNSWindowPreventsTerminationKey,
                            [NSNumber numberWithBool:prevents ? YES : NO],
                            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

-(BOOL)hidesOnDeactivate {
   return _hidesOnDeactivate;
}

-(BOOL)worksWhenModal {
	// We do work when we're running a modal session
	return (_sheetContext && [_sheetContext modalSession] != nil);
}

-(BOOL)isSheet {
  return (_styleMask&NSDocModalWindowMask)?YES:NO;
}

-(BOOL)acceptsMouseMovedEvents {
   return _acceptsMouseMovedEvents;
}

-(BOOL)isExcludedFromWindowsMenu {
   return _excludedFromWindowsMenu;
}

-(BOOL)isAutodisplay {
   return _isAutodisplay;
}

-(BOOL)isFlushWindowDisabled {
   return _isFlushWindowDisabled;
}

-(NSString *)frameAutosaveName {
   return _autosaveFrameName;
}

-(BOOL)hasShadow {
   return _hasShadow;
}

-(BOOL)ignoresMouseEvents {
   return _ignoresMouseEvents;
}

-(NSSize)aspectRatio {
   return NSMakeSize(1.0,_resizeIncrements.height/_resizeIncrements.width);
}

-(NSSize)contentAspectRatio {
   return NSMakeSize(1.0,_contentResizeIncrements.height/_contentResizeIncrements.width);
}

-(BOOL)autorecalculatesKeyViewLoop {
    return _autorecalculatesKeyViewLoop;
}

-(BOOL)canHide {
   return _canHide;
}

-(BOOL)canStoreColor {
   return _canStoreColor;
}

-(BOOL)showsResizeIndicator {
   return _showsResizeIndicator;
}

-(BOOL)showsToolbarButton {
   return _showsToolbarButton;
}

-(BOOL)displaysWhenScreenProfileChanges {
   return _displaysWhenScreenProfileChanges;
}

-(BOOL)isMovableByWindowBackground {
   return _isMovableByWindowBackground;
}

-(BOOL)allowsToolTipsWhenApplicationIsInactive {
   return _allowsToolTipsWhenApplicationIsInactive;
}

-(NSImage *)miniwindowImage {
   return _miniwindowImage;
}

-(NSString *)miniwindowTitle {
   return _miniwindowTitle;
}

-(NSDockTile *)dockTile {
   NSDockTile *tile = objc_getAssociatedObject(self, &_kNSWindowDockTileKey);
   if(tile == nil) {
    tile = [[[NSDockTile alloc] initWithOwner:self] autorelease];
    objc_setAssociatedObject(self, &_kNSWindowDockTileKey, tile, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
   }
   return tile;
}

-(NSColor *)backgroundColor {
   return _backgroundColor;
}

-(CGFloat)alphaValue {
   return _alphaValue;
}

-(NSWindowDepth)depthLimit {
   return _depthLimit;
}

-(NSSize)resizeIncrements {
   return _resizeIncrements;
}

-(NSSize)contentResizeIncrements {
   return _contentResizeIncrements;
}

-(BOOL)preservesContentDuringLiveResize {
   return NO;
}

-(NSToolbar *)toolbar {
    return _toolbar;
}

-(NSView *)initialFirstResponder {
   return _initialFirstResponder;
}

-(void)removeObserver:(NSString *)name selector:(SEL)selector {
    if([_delegate respondsToSelector:selector]){
     [[NSNotificationCenter defaultCenter] removeObserver:_delegate
       name:name object:self];
    }
}

-(void)addObserver:(NSString *)name selector:(SEL)selector {
    if([_delegate respondsToSelector:selector]){
     [[NSNotificationCenter defaultCenter] addObserver:_delegate
       selector:selector name:name object:self];
    }
}

-(void)setDelegate:delegate {
   struct {
    NSString *name;
    SEL       selector;
   } notes[]={
    { NSWindowDidBecomeKeyNotification,@selector(windowDidBecomeKey:) },
    { NSWindowDidBecomeMainNotification,@selector(windowDidBecomeMain:) },
    { NSWindowDidDeminiaturizeNotification,@selector(windowDidDeminiaturize:) },
    { NSWindowDidMiniaturizeNotification,@selector(windowDidMiniaturize:) },
    { NSWindowDidMoveNotification,@selector(windowDidMove:) },
    { NSWindowDidResignKeyNotification,@selector(windowDidResignKey:) },
    { NSWindowDidResignMainNotification,@selector(windowDidResignMain:) },
    { NSWindowDidResizeNotification,@selector(windowDidResize:) },
    { NSWindowWillStartLiveResizeNotification,@selector(windowWillStartLiveResize:) },
    { NSWindowDidEndLiveResizeNotification,@selector(windowDidEndLiveResize:) },
    { NSWindowDidUpdateNotification,@selector(windowDidUpdate:) },
    { NSWindowWillCloseNotification,@selector(windowWillClose:) },
    { NSWindowWillMiniaturizeNotification,@selector(windowWillMiniaturize:) },
    { NSWindowWillMoveNotification,@selector(windowWillMove:) },
    { nil, NULL }
   };
   int i;

   if(_delegate!=nil)
    for(i=0;notes[i].name!=nil;i++)
     [self removeObserver:notes[i].name selector:notes[i].selector];

   _delegate=delegate;

   for(i=0;notes[i].name!=nil;i++)
    [self addObserver:notes[i].name selector:notes[i].selector];
}

-(void)_makeSureIsOnAScreen {
   if(_makeSureIsOnAScreen && [self isVisible] && ![self isMiniaturized]){
    NSRect   frame=_frame;
    NSArray *screens=[NSScreen screens];
    int      i,count=[screens count];
    BOOL     changed=NO;

    BOOL     tooFarLeft=YES,tooFarRight=YES,tooFarUp=YES,tooFarDown=YES;
    float    leastX=0,maxX=0,leastY=0,maxY=0;

    for(i=0;i<count;i++){
     NSRect check=[[screens objectAtIndex:i] frame];

     if(NSMaxX(frame)>check.origin.x+20)
      tooFarLeft=NO;
     if(frame.origin.x<NSMaxX(check)-20)
      tooFarRight=NO;
     if(frame.origin.y<NSMaxY(check)-20)
      tooFarUp=NO;
     if(NSMaxY(frame)>check.origin.y+20)
      tooFarDown=NO;

     if(check.origin.x<leastX)
      leastX=check.origin.x;
     if(check.origin.y<leastY)
      leastY=check.origin.y;
     if(NSMaxX(check)>maxX)
      maxX=NSMaxX(check);
     if(NSMaxY(check)>maxY)
      maxY=NSMaxY(check);
    }

    if(tooFarLeft){
     frame.origin.x=(leastX+20)-frame.size.width;
     changed=YES;
    }
    if(tooFarRight){
     frame.origin.x=maxX-20;
     changed=YES;
    }
    if(tooFarUp){
     frame.origin.y=(maxY-20)-frame.size.height;
     changed=YES;
    }
    if(tooFarDown){
     changed=YES;
     frame.origin.y=(leastY+20)-frame.size.height;
    }

       if(changed){
        [self setFrame:frame display:YES];
       }
       
    _makeSureIsOnAScreen=NO;
   }
}

-(void)setFrame:(NSRect)frame display:(BOOL)display {
   [self setFrame:frame display:display animate:NO];
}

- (void)_animateWithContext:(NSWindowAnimationContext *)context
{
    NSRect frame = [self frame];
    NSDictionary *userInfo = [NSDictionary dictionaryWithObjectsAndKeys:context, @"NSWindowAnimationContext", nil];
    
    if (_animationContext == nil)
        _animationContext = [context retain];
    
    if (_animationContext != context) 
        [NSException raise:NSInvalidArgumentException
                    format:@"-[%@ %@]: attempt to animate frame while animation still in progress",
            [self class], NSStringFromSelector(_cmd)];
    
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowWillAnimateNotification object:self userInfo:userInfo];
    
    [context decrement];
    
    if ([context stepCount] > 0) {
        frame.origin.x += [context stepRect].origin.x;
        frame.origin.y += [context stepRect].origin.y;
        frame.size.width += [context stepRect].size.width;
        frame.size.height += [context stepRect].size.height;
    }
    else
        frame = [context targetRect];
    
    [self setFrame:frame display:[context display]];
    
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowAnimatingNotification object:self userInfo:userInfo];
    
    if ([context stepCount] > 0) {
        [self performSelector:_cmd withObject:context afterDelay:[context stepInterval]];
    }
    else {
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidAnimateNotification object:self userInfo:userInfo];
        
        [_animationContext release];
        _animationContext = nil;
#if 0
        if ([_backgroundView cachesImageForAnimation])
            [_backgroundView invalidateCachedImage];
#endif
    }
}

- (NSWindowAnimationContext *)_animationContext
{
    return _animationContext;
}

-(void)invalidateContextsWithNewSize:(NSSize)size forceRebuild:(BOOL)forceRebuild {
#if 0
    O2Image *snapshot = nil;
    if(_context)
        snapshot = O2BitmapContextCreateImage(_context);
    NSSize oldSize = _frame.size;
#endif

    if(!NSEqualSizes(_frame.size,size) || forceRebuild) {
        _frame.size = size;

        /* No _updateWSState here: setFrame:... drives the WS sync itself
         * when tellWS:YES, and processStateUpdate: applies server geometry
         * with tellWS:NO.  An unconditional call here bounced a modify RPC
         * back to WindowServer in the middle of the client applying that
         * very state -- a full extra round trip per resize step. */

        /* Drop the context that spanned the old geometry.  Releasing it here
         * (rather than leaving it dangling for createCGContextIfNeeded to
         * replace) makes the old O2Surface die with it, so no view can keep
         * drawing into a surface the WindowServer has already re-mapped at a
         * different size.  The shm segment itself is unlinked only in -dealloc
         * so any late flusher still maps valid bytes. */
        NSValue *invKey = [NSValue valueWithPointer:[NSThread currentThread]];
        [_threadToContext removeObjectForKey:invKey];
        [_context release];
        _context = nil;
        [self createCGContextIfNeeded];
        //[_caContext release];
        //_caContext = NULL;
        //CGLReleaseContext(_cglContext);
        //_cglContext = NULL;
        //[self createCGLContextObjIfNeeded];
    }

    [self cgContext];

#if 0
    if(snapshot) {
        [_context drawImage:snapshot inRect:NSMakeRect(0,0,oldSize.width,oldSize.height)];
        [snapshot release];
    }
#endif

    //CGLSurfaceResize(_cglContext, size.width, size.height);
}

-(void)invalidateContextsWithNewSize:(NSSize)size {
    [self invalidateContextsWithNewSize:size forceRebuild:NO];
}

-(void)invalidate {
    [_threadToContext removeAllObjects];
}


-(void)setFrame:(NSRect)newFrame display:(BOOL)display animate:(BOOL)animate  {
    [self setFrame:newFrame display:display animate:animate tellWS:YES];
}

-(void)setFrame:(NSRect)newFrame display:(BOOL)display animate:(BOOL)animate tellWS:(BOOL)tellWS {
    if (NSEqualSizes([self minSize], NSMakeSize(0, 0)) == NO) {
       newFrame.size.width = MAX(NSWidth(newFrame), [self minSize].width);
       newFrame.size.height = MAX(NSHeight(newFrame), [self minSize].height);
    }

    if (NSEqualSizes([self maxSize], NSMakeSize(FLT_MAX, FLT_MAX)) == NO) {
       newFrame.size.width = MIN(NSWidth(newFrame), [self maxSize].width);
       newFrame.size.height = MIN(NSHeight(newFrame), [self maxSize].height);
    }

    BOOL didSize=NSEqualSizes(newFrame.size,_frame.size)?NO:YES;
    BOOL didMove=NSEqualPoints(newFrame.origin,_frame.origin)?NO:YES;
   
    if (([self styleMask] & NSTitledWindowMask) && _level == NSNormalWindowLevel && newFrame.size.width > 0 && newFrame.size.height > 0) {
        newFrame = [self constrainFrameRect:newFrame toScreen:[self screen] ? [self screen] : [NSScreen mainScreen]];
        didSize=NSEqualSizes(newFrame.size,_frame.size)?NO:YES;
        didMove=NSEqualPoints(newFrame.origin,_frame.origin)?NO:YES;
    }

    _frame=newFrame;
    _makeSureIsOnAScreen=YES;

    /* Tell WindowServer FIRST when the geometry changed: it owns the shm
     * surface, and because a POSIX shm object can only be ftruncated once,
     * a resize REPLACES the object.  The context rebuild below remaps by
     * name at the new size -- doing that before WS has replaced the object
     * maps the old, smaller object with the new, larger length, the mmap
     * fails, and the first draw crashes. */
    if(tellWS)
        [self _updateWSStateWithGeometry:YES];

    /* A 0x0 frame is an initialization placeholder, not a user-visible
     * resize; posting delegate notifications for it calls back into
     * clients that have not finished setting their window up. */
    BOOL meaningfulGeometry = (_frame.size.width > 0 && _frame.size.height > 0);

    if(didSize && meaningfulGeometry) {
        NSSize oldSize = [_backgroundView frame].size;
        [_backgroundView setFrameSize:_frame.size];
        [_backgroundView resizeSubviewsWithOldSize:oldSize];
        [self invalidateContextsWithNewSize:_frame.size forceRebuild:YES];
        [self resetCursorRects];
        [self saveFrameUsingName:_autosaveFrameName];
        [self postNotificationName:NSWindowDidResizeNotification];
    }

    if(didMove && meaningfulGeometry) {
        [self saveFrameUsingName:_autosaveFrameName];
        [self postNotificationName:NSWindowDidMoveNotification];
    }

    // If you setFrame:display:YES before rearranging views with only setFrame:
    // calls (which do not mark the view for display) Cocoa will properly
    // redisplay the views So, doing a hard display right here is not the right
    // thing to do, delay it 

    if(display)
        [_backgroundView setNeedsDisplay:YES];

    if(animate) {
        NSWindowAnimationContext *context;

        context = [NSWindowAnimationContext contextToTransformWindow:self startRect:[self frame] targetRect:newFrame resizeTime:    [self animationResizeTime:newFrame] display:display];

        [self _animateWithContext:context];
    }
   
    [self _setSheetOriginAndFront];
    [_childWindows makeObjectsPerformSelector:@selector(_parentWindowDidChangeFrame:) withObject:self];
    [_drawers makeObjectsPerformSelector:@selector(parentWindowDidChangeFrame:) withObject:self];
}

-(void)setContentSize:(NSSize)size {
   NSRect frame,content=[self contentRectForFrameRect:[self frame]];

   content.size=size;

   frame=[self frameRectForContentRect:content];

   [self setFrame:frame display:YES];
}

-(void)setFrameOrigin:(NSPoint)point {
   NSRect frame=[self frame];

   frame.origin=point;
   [self setFrame:frame display:NO];
}

-(void)setFrameTopLeftPoint:(NSPoint)point {
   NSRect frame=[self frame];

   frame.origin.x=point.x;
   frame.origin.y=point.y-frame.size.height;

   [self setFrame:frame display:NO];
}

-(void)setMinSize:(NSSize)size {
   _minSize=size;
}

-(void)setMaxSize:(NSSize)size {
   _maxSize=size;
}

-(void)setContentMinSize:(NSSize)value {
   _contentMinSize=value;
}

-(void)setContentMaxSize:(NSSize)value {
   _contentMaxSize=value;
}

-(void)setContentBorderThickness:(CGFloat)thickness forEdge:(NSRectEdge)edge {
   NSMutableDictionary *dict = objc_getAssociatedObject(self, &_kNSWindowBorderThicknessKey);
   if(dict == nil) {
    dict = [NSMutableDictionary dictionary];
    objc_setAssociatedObject(self, &_kNSWindowBorderThicknessKey, dict, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
   }
   [dict setObject:[NSNumber numberWithDouble:(double)thickness] forKey:[NSNumber numberWithInteger:(NSInteger)edge]];
}

-(void)setMovable:(BOOL)movable {
   objc_setAssociatedObject(self, &_kNSWindowMovableKey,
                            [NSNumber numberWithBool:movable ? YES : NO],
                            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

-(void)setBackingType:(NSBackingStoreType)value {
   _backingType=value;
}

-(void)setDynamicDepthLimit:(BOOL)value {
   _dynamicDepthLimit=value;
}

-(void)setOneShot:(BOOL)flag {
   _isOneShot=flag;
}

-(void)setReleasedWhenClosed:(BOOL)flag {
   _releaseWhenClosed=flag;
}

-(void)setHidesOnDeactivate:(BOOL)flag {
   _hidesOnDeactivate=flag;
}

-(void)setAcceptsMouseMovedEvents:(BOOL)flag {
   _acceptsMouseMovedEvents=flag;
}

-(void)setExcludedFromWindowsMenu:(BOOL)value {
   _excludedFromWindowsMenu=value;
}

-(void)setAutodisplay:(BOOL)value {
   _isAutodisplay=value;
}

-(void)setAutorecalculatesContentBorderThickness:(BOOL)automatic forEdge:(NSRectEdge)edge {
   NSMutableDictionary *dict = objc_getAssociatedObject(self, &_kNSWindowAutorecalcBorderKey);
   if(dict == nil) {
    dict = [NSMutableDictionary dictionary];
    objc_setAssociatedObject(self, &_kNSWindowAutorecalcBorderKey, dict, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
   }
   [dict setObject:[NSNumber numberWithBool:automatic ? YES : NO] forKey:[NSNumber numberWithInteger:(NSInteger)edge]];
}

-(BOOL)_isApplicationWindow {
   return (![self isKindOfClass:[NSPanel class]] && [self isVisible] && ![self isExcludedFromWindowsMenu])?YES:NO;
}

-(void)setTitle:(NSString *)title {
    title=[title copy];
    [_title release];
    _title=title;

    [_miniwindowTitle release];
    _miniwindowTitle=[title copy];

    NSString *winTitle;
    if(_isDocumentEdited)
        winTitle=[@"* " stringByAppendingString:_title];
    else
        winTitle = _title; 

    /* The titlebar is drawn by NSThemeFrame; without this the bar keeps the
     * previous title until some unrelated redraw happens to cover it. */
    [_backgroundView setNeedsDisplay:YES];

    [self _updateWSState];

    if ([self _isApplicationWindow])
        [NSApp changeWindowsItem:self title:title filename:NO];
}

-(void)setTitleWithRepresentedFilename:(NSString *)filename {
   [self setRepresentedFilename:filename];
   [self setTitle:[NSString stringWithFormat:@"%@  --  %@",
      [filename lastPathComponent],
      [filename stringByDeletingLastPathComponent]]];

   if ([self _isApplicationWindow])
        [NSApp changeWindowsItem:self title:filename filename:YES];
}

-(void)setContentView:(NSView *)view {
   view=[view retain];
   [view setFrame:[_contentView frame]];
   [view setAutoresizingMask:NSViewWidthSizable|NSViewHeightSizable];

   [_contentView removeFromSuperview];
   [_contentView release];
   
   _contentView=view;

   [_backgroundView addSubview:_contentView];
}

-(void)setInitialFirstResponder:(NSView *)view {
    _initialFirstResponder = view;
}

-(void)setMiniwindowImage:(NSImage *)image {
   image=[image retain];
   [_miniwindowImage release];
   _miniwindowImage=image;
}

-(void)setMiniwindowTitle:(NSString *)title {
   title=[title copy];
   [_miniwindowTitle release];
   _miniwindowTitle=title;

   [self _updatePlatformWindowTitle];
}

-(void)setBackgroundColor:(NSColor *)color {
   if (color==nil) color = [NSColor windowBackgroundColor];
   color=[color copy];
   [_backgroundColor release];
   _backgroundColor=color;
   [_backgroundView setNeedsDisplay:YES];
}

-(void)setAlphaValue:(CGFloat)value {
   _alphaValue=value;
}

-(void)_toolbarSizeDidChangeFromOldHeight:(CGFloat)oldHeight {
   CGFloat    newHeight,contentHeightDelta;
   NSView    *toolbarView=[_toolbar _view];
   NSUInteger mask=[[self contentView] autoresizingMask];
   NSRect     frame=[self frame];
   
   [_toolbar layoutFrameSizeWithWidth:NSWidth([[self _backgroundView] bounds])];
   newHeight=(_toolbar==nil)?0:[_toolbar visibleHeight];
   contentHeightDelta=newHeight-oldHeight;

   frame.size.height+=contentHeightDelta;
   frame.origin.y-=contentHeightDelta;
   
   NSPoint toolbarOrigin;
   NSRect backgroundBounds=[self _backgroundView].bounds;
   toolbarOrigin.x=backgroundBounds.origin.x;
   toolbarOrigin.y=NSMaxY([[self contentView] frame])-contentHeightDelta;
   [toolbarView setFrameOrigin:toolbarOrigin];

   [[self contentView] setAutoresizingMask:NSViewNotSizable];
   [self setFrame:frame display:NO animate:NO];
   
   [[self contentView] setAutoresizingMask:mask];
}

-(void)setToolbar:(NSToolbar *)toolbar {
   if(toolbar!=_toolbar){
    CGFloat oldHeight=0;
   
    toolbar=[toolbar retain];
   
    if(_toolbar!=nil){
     oldHeight=[_toolbar visibleHeight];
     [_toolbar _setWindow:nil];
     [[_toolbar _view] removeFromSuperview];
     [_toolbar release];
     [[self _backgroundView] setNeedsDisplay:YES];
    }
   
    _toolbar = toolbar;
   
    if(_toolbar!=nil){
     [_toolbar _setWindow:self];
     [[self _backgroundView] addSubview:[_toolbar _view]];
     [[self _backgroundView] setNeedsDisplay:YES];
    }
    [self _toolbarSizeDidChangeFromOldHeight:oldHeight];
   }
}

- (void)setDefaultButtonCell:(NSButtonCell *)buttonCell {
    [_defaultButtonCell autorelease];
    _defaultButtonCell = [buttonCell retain];
    [_defaultButtonCell setKeyEquivalent:@"\r"];
    [[_defaultButtonCell controlView] setNeedsDisplay:YES];
}

-(void)setWindowController:(NSWindowController *)value {
   _windowController=value;
/*
   Cocoa does not setReleasedWhenClosed:NO when setWindowController: is called.
   The NSWindowController class does setReleasedWhenClosed:NO in conjunction with setWindowController:
   
   However, there is one application (AC), which calls setWindowController: standalone and does
   _something else_ which also does setReleasedWhenClosed:NO. Perhaps some byproduct of NSDOcument, NSWindowController or NSWindow.
   THis hasn't been figured out yet. So, in the meantime we do setReleasedWhenClosed:NO since all cases which do call setWindowCOntroller: also
   want setReleasedWhenClosed:NO.
 */
   [self setReleasedWhenClosed:NO];
}

-(void)setDocumentEdited:(BOOL)flag {
   _isDocumentEdited=flag;
   [self _updatePlatformWindowTitle];
}

-(void)setContentAspectRatio:(NSSize)value {
   _resizeIncrements.width=1.0;
   _resizeIncrements.height=value.height/value.width;
}

-(void)setHasShadow:(BOOL)value {
   _hasShadow=value;
}

-(void)setIgnoresMouseEvents:(BOOL)value {
   _ignoresMouseEvents=value;
}

-(void)setAspectRatio:(NSSize)value {
   _resizeIncrements.width=1.0;
   _resizeIncrements.height=value.height/value.width;
}

-(void)setAutorecalculatesKeyViewLoop:(BOOL)value {
    _autorecalculatesKeyViewLoop=value;
}

-(void)setCanHide:(BOOL)value {
   _canHide=value;
}

-(void)setCanBecomeVisibleWithoutLogin:(BOOL)flag {
   objc_setAssociatedObject(self, &_kNSWindowCanBecomeVisibleWithoutLoginKey,
                            [NSNumber numberWithBool:flag ? YES : NO],
                            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

-(void)setCollectionBehavior:(NSWindowCollectionBehavior)behavior {
   _collectionBehavior=behavior;
}

-(void)setOpaque:(BOOL)value {
   _isOpaque=value;
}

-(void)setParentWindow:(NSWindow *)value {
   _parentWindow=value;
}

-(void)setPreservesContentDuringLiveResize:(BOOL)value {
  // _preservesContentDuringLiveResize=value;
}

-(void)setRepresentedFilename:(NSString *)value {
   value=[value copy];
   [_representedFilename release];
   _representedFilename=value;

   NSURL *url = ([_representedFilename length] > 0) ? [NSURL fileURLWithPath:_representedFilename] : nil;
   objc_setAssociatedObject(self, &_kNSWindowRepresentedURLKey, url, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

-(void)setRepresentedURL:(NSURL *)newURL {
   objc_setAssociatedObject(self, &_kNSWindowRepresentedURLKey, newURL, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
   [_representedFilename release];
   if(newURL != nil && [newURL isFileURL])
    _representedFilename = [[newURL path] copy];
   else
    _representedFilename = nil;
}

-(void)setResizeIncrements:(NSSize)value {
   _resizeIncrements=value;
}

-(void)setShowsResizeIndicator:(BOOL)value {
   _showsResizeIndicator=value;
   [_backgroundView setNeedsDisplay:YES];
}

-(void)setShowsToolbarButton:(BOOL)value {
   _showsToolbarButton=value;
}

-(void)setContentResizeIncrements:(NSSize)value {
   _contentResizeIncrements=value;
}

-(void)setDepthLimit:(NSWindowDepth)value {
   /* This window server presents every window it is handed, so there is no
    * depth at which windows stop appearing; the request is remembered so a
    * client that reads back -depthLimit sees the value it asked for. */
   _depthLimit=value;
}

-(void)setDisplaysWhenScreenProfileChanges:(BOOL)value {
   _displaysWhenScreenProfileChanges=value;
}

-(void)setMovableByWindowBackground:(BOOL)value {
   _isMovableByWindowBackground=value;
}

-(void)setAllowsToolTipsWhenApplicationIsInactive:(BOOL)value {
   _allowsToolTipsWhenApplicationIsInactive=value;
}

-(BOOL)autorecalculatesContentBorderThicknessForEdge:(NSRectEdge)edge {
   NSDictionary *dict = objc_getAssociatedObject(self, &_kNSWindowAutorecalcBorderKey);
   NSNumber *val = [dict objectForKey:[NSNumber numberWithInteger:(NSInteger)edge]];
   return val != nil ? [val boolValue] : YES;
}

-(CGFloat)contentBorderThicknessForEdge:(NSRectEdge)edge {
   NSDictionary *dict = objc_getAssociatedObject(self, &_kNSWindowBorderThicknessKey);
   NSNumber *val = [dict objectForKey:[NSNumber numberWithInteger:(NSInteger)edge]];
   return val != nil ? (CGFloat)[val doubleValue] : 0.0;
}

-(NSString *)_autosaveFrameKeyWithName:(NSString *)name {
   return [NSString stringWithFormat:@"NSWindow frame %@ %@",name, NSStringFromRect([[self screen] frame])];
}

-(BOOL)setFrameUsingName:(NSString *)name {
   return [self setFrameUsingName:name force:NO];
}

-(BOOL)setFrameUsingName:(NSString *)name force:(BOOL)force {
   NSString *key=[self _autosaveFrameKeyWithName:name];
   NSString *value=[[NSUserDefaults standardUserDefaults] objectForKey:key];
   
   if([value length]==0)
    return NO;
    
   [self setFrameFromString:value];

   return YES;
}

-(void)_setFrameAutosaveNameNoIO:(NSString *)name {
   name=[name copy];
   [_autosaveFrameName release];
   _autosaveFrameName=name;
}

-(BOOL)setFrameAutosaveName:(NSString *)name {
   [self _setFrameAutosaveNameNoIO:name];

   [self setFrameUsingName:_autosaveFrameName];
   [self saveFrameUsingName:_autosaveFrameName];
   return YES;
}

-(void)postAwakeFromNib {
/*
  We  do this after awakeFromNib because a saved frame is also post awakeFromNib. If awakeFromNib modifies
  the windows adornments we need to wait until here to actually set it.
 */
   if([_autosaveFrameName length]>0){
    [self setFrameUsingName:_autosaveFrameName];
    [self saveFrameUsingName:_autosaveFrameName];
   }
}

-(void)saveFrameUsingName:(NSString *)name {
   if([name length]>0){
    NSString *key=[self _autosaveFrameKeyWithName:name];
    NSString *value=[self stringWithSavedFrame];
    
    [[NSUserDefaults standardUserDefaults] setObject:value forKey:key];
   }
}

-(void)setFrameFromString:(NSString *)value {
   NSRect rect=NSRectFromString(value);

   if(!NSIsEmptyRect(rect)){   
    [self setFrame:rect display:YES];
   }
}

-(NSString *)stringWithSavedFrame {
   return NSStringFromRect([self frame]);
}

-(int)resizeFlags {
   return 0;
}

-(float)userSpaceScaleFactor {
   return 1.0;
}

-(NSResponder *)firstResponder {
   if ([_firstResponder isKindOfClass:[NSDrawer class]])
    return [_firstResponder nextResponder];
   else
    return _firstResponder;
}

/* The three titlebar controls.  NSThemeFrame lays out and hit-tests the
 * same rects in its -_updateControlRects and -mouseDown:, so these objects
 * describe the layout that is actually drawn: a client that asks the window
 * for its controls (Gecko's chrome asks four dozen times a launch) gets the
 * real button back, and the button's press/state machine is shared rather
 * than rebuilt per ask. The values mirror NSThemeFrame.m's file-local
 * NSWindowTitleHeight/NSWindowControlDiameter/NSWindowControlSpacing. */
-(NSButton *)standardWindowButton:(NSWindowButton)value {
   static const float titleHeight = 32;
   static const float controlDiameter = 14;
   static const float controlSpacing = 10;
   NSRect rect;

   if (_styleMask == NSBorderlessWindowMask)
      return nil;		/* a borderless window has no titlebar to hold them */

   switch (value) {
   case NSWindowCloseButton:
      if (_standardCloseButton == nil) {
         rect = NSMakeRect(controlSpacing,
             _frame.size.height - titleHeight / 2 - controlDiameter / 2,
             controlDiameter, controlDiameter);
         _standardCloseButton = [[NSButton alloc] initWithFrame:rect];
      }
      return _standardCloseButton;

   case NSWindowMiniaturizeButton:
      if (_standardMiniaturizeButton == nil) {
         rect = NSMakeRect(controlSpacing + controlSpacing + controlDiameter,
             _frame.size.height - titleHeight / 2 - controlDiameter / 2,
             controlDiameter, controlDiameter);
         _standardMiniaturizeButton = [[NSButton alloc] initWithFrame:rect];
      }
      return _standardMiniaturizeButton;

   case NSWindowZoomButton:
      if (_standardZoomButton == nil) {
         rect = NSMakeRect(controlSpacing + 2 * (controlSpacing + controlDiameter),
             _frame.size.height - titleHeight / 2 - controlDiameter / 2,
             controlDiameter, controlDiameter);
         _standardZoomButton = [[NSButton alloc] initWithFrame:rect];
      }
      return _standardZoomButton;

   default:
      /* The toolbar and document-icon controls belong to window chrome this
       * window server does not draw, so there is no button to report. */
      return nil;
   }
}

-(NSButtonCell *)defaultButtonCell {
    return _defaultButtonCell;
}

-(NSWindow *)attachedSheet {
   return [_sheetContext sheet];
}

-(id)windowController {
   return _windowController;
}

-(NSArray *)drawers {
    return _drawers;
}

-(int)windowNumber {
    return _number;
}

-(NSInteger)gState {
   return 0;
}

-(NSScreen *)screen {
   NSArray  *screens=[NSScreen screens];
   int       i,count=[screens count];
   NSRect    mostRect=NSZeroRect;
   NSScreen *mostScreen=nil;

   for(i=0;i<count;i++){
    NSScreen *check=[screens objectAtIndex:i];
    NSRect    intersect=NSIntersectionRect([check frame],_frame);

    if(intersect.size.width*intersect.size.height>mostRect.size.width*mostRect.size.height){
     mostRect=intersect;
     mostScreen=check;
    }
   }

   return mostScreen;
}

-(NSScreen *)deepestScreen {
   return [NSScreen deepestScreen] ?: [self screen];
}

-(CGFloat)backingScaleFactor {
   NSScreen *s = [self screen];
   return s ? [s backingScaleFactor] : 1.0;
}

-(NSColorSpace *)colorSpace {
   NSColorSpace *cs = objc_getAssociatedObject(self, &_kNSWindowColorSpaceKey);
   return cs != nil ? cs : [NSColorSpace sRGBColorSpace];
}

-(void)setColorSpace:(NSColorSpace *)newColorSpace {
   objc_setAssociatedObject(self, &_kNSWindowColorSpaceKey, newColorSpace, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

-(BOOL)isOnActiveSpace {
   return [self isVisible];
}

-(NSWindowSharingType)sharingType {
   NSNumber *val = objc_getAssociatedObject(self, &_kNSWindowSharingTypeKey);
   return val != nil ? (NSWindowSharingType)[val unsignedIntegerValue] : NSWindowSharingReadOnly;
}

-(void)setSharingType:(NSWindowSharingType)type {
   objc_setAssociatedObject(self, &_kNSWindowSharingTypeKey,
                            [NSNumber numberWithUnsignedInteger:(NSUInteger)type],
                            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

-(BOOL)isDocumentEdited {
   return _isDocumentEdited;
}

-(BOOL)isZoomed {
	NSRect zoomedFrame = [self zoomedFrame];
	return NSEqualRects( _frame, zoomedFrame );
}

-(BOOL)isVisible {
   return _isVisible;
}

-(BOOL)isKeyWindow {
   return ([NSApp keyWindow]==self)?YES:NO;
}

-(BOOL)isMainWindow {
   return ([NSApp mainWindow]==self)?YES:NO;
}

-(BOOL)isMiniaturized {
    return _isMiniaturized;
}

-(BOOL)isMovable {
   NSNumber *val = objc_getAssociatedObject(self, &_kNSWindowMovableKey);
   return val != nil ? [val boolValue] : YES;
}

-(BOOL)inLiveResize {
   return _isInLiveResize;
}

-(BOOL)canBecomeKeyWindow {
	// The NSWindow implementation returns YES if the window has a title bar or a resize bar, or NO otherwise
    return (_styleMask & (NSTitledWindowMask|NSResizableWindowMask)) != 0;
}

-(BOOL)canBecomeMainWindow {
	// The NSWindow implementation returns YES if the window is visible and has a title bar or a resize mechanism. Otherwise it returns NO
    return [self isVisible] && (_styleMask & (NSTitledWindowMask|NSResizableWindowMask));
}

-(BOOL)canBecomeVisibleWithoutLogin {
   NSNumber *val = objc_getAssociatedObject(self, &_kNSWindowCanBecomeVisibleWithoutLoginKey);
   return val != nil ? [val boolValue] : NO;
}

-(NSWindowCollectionBehavior)collectionBehavior {
   return _collectionBehavior;
}

-(NSPoint)convertBaseToScreen:(NSPoint)point {
   NSRect frame=[self frame];

   point.x+=frame.origin.x;
   point.y+=frame.origin.y;

   return point;
}

-(NSPoint)convertScreenToBase:(NSPoint)point {
   NSRect frame=[self frame];

   point.x-=frame.origin.x;
   point.y-=frame.origin.y;

   return point;
}

-(NSPoint)convertPointToScreen:(NSPoint)point {
   return [self convertBaseToScreen:point];
}

-(NSPoint)convertPointFromScreen:(NSPoint)point {
   return [self convertScreenToBase:point];
}

-(NSRect)convertRectToScreen:(NSRect)rect {
   NSPoint origin=[self convertBaseToScreen:rect.origin];

   return NSMakeRect(origin.x, origin.y, rect.size.width, rect.size.height);
}

-(NSRect)convertRectFromScreen:(NSRect)rect {
   NSPoint origin=[self convertScreenToBase:rect.origin];

   return NSMakeRect(origin.x, origin.y, rect.size.width, rect.size.height);
}

-(NSRect)frameRectForContentRect:(NSRect)contentRect {
   NSRect result=CGOutsetRectForNativeWindowBorder(contentRect,[self styleMask]);
    
   if([_toolbar _view]!=nil && ![[_toolbar _view] isHidden])
    result.size.height+=[[_toolbar _view] frame].size.height;

    return result;
}

-(NSInteger)windowTitlebarLayoutDirection {
   /* The titlebar has no RTL variant here; report the system default. */
   return 0; /* NSUserInterfaceLayoutDirectionLeftToRight */
}

-(NSRect)contentLayoutRect {
   NSRect result = [self contentRectForFrameRect:[self frame]];

   result.origin = NSZeroPoint;
   return result;
}

-(NSRect)contentRectForFrameRect:(NSRect)frameRect {
   NSRect result=CGInsetRectForNativeWindowBorder(frameRect,[self styleMask]);
       
   if([_toolbar _view]!=nil && ![[_toolbar _view] isHidden])
    result.size.height-=[[_toolbar _view] frame].size.height;
   
   return result;
}

-(NSRect)constrainFrameRect:(NSRect)rect toScreen:(NSScreen *)screen {
   if (!screen) return rect;

   /* Only titled windows have a titlebar to keep on screen; borderless
    * and fullscreen windows set their own frames. */
   if (([self styleMask] & NSTitledWindowMask) == 0 ||
       ([self styleMask] & NSFullScreenWindowMask) != 0)
    return rect;

   NSRect visRect = [screen visibleFrame];

   /* No minimum size of our own.  This used to force any resizable titled
    * window at normal level up to 1100x700, which is not what macOS does and
    * cannot be right: an application that asks for a 400x300 window gets a
    * frame its content was never laid out for, and can never shrink one
    * either.  A zero request is the caller saying "no size"; anything else is
    * the caller's decision, constrained only to stay on the screen below. */

   /* Keep the titlebar reachable: never above the menu bar, never below visible area. */
   if (NSMaxY(rect) > NSMaxY(visRect))
    rect.origin.y = NSMaxY(visRect) - rect.size.height;
   if (rect.origin.y < NSMinY(visRect))
    rect.origin.y = NSMinY(visRect);

   /* Keep window horizontally on screen. */
   if (rect.origin.x < NSMinX(visRect))
    rect.origin.x = NSMinX(visRect);
   if (NSMaxX(rect) > NSMaxX(visRect) && rect.size.width <= visRect.size.width)
    rect.origin.x = NSMaxX(visRect) - rect.size.width;

   return rect;
}

-(NSWindow *)parentWindow {
   return _parentWindow;
}

-(NSArray *)childWindows {
   return _childWindows;
}

-(void)addChildWindow:(NSWindow *)child ordered:(NSWindowOrderingMode)ordered {
   if(_childWindows==nil)
    _childWindows=[NSMutableArray new];
    
   [_childWindows addObject:child];
   [child setParentWindow:self];
   [child makeKeyAndOrderFront:nil];
}

-(void)removeChildWindow:(NSWindow *)child {
   [child orderOut:nil];
   [child setParentWindow:nil];
   [_childWindows removeObjectIdenticalTo:child];
}

-(void)_parentWindowDidClose:(NSWindow *)parent {
   [self orderOut:nil];
}

-(void)_parentWindowDidActivate:(NSWindow *)parent {
   [self orderWindow:NSWindowAbove relativeTo:[_parentWindow windowNumber]];
}

-(void)_parentWindowDidDeactivate:(NSWindow *)parent {
   [self orderWindow:NSWindowAbove relativeTo:[_parentWindow windowNumber]];
}

-(void)_parentWindowDidMiniaturize:(NSWindow *)parent {
   [self orderOut:nil];
}

-(void)_parentWindowDidChangeFrame:(NSWindow *)parent {
}

-(void)_parentWindowDidExitMove:(NSWindow *)parent {
   [self orderWindow:NSWindowAbove relativeTo:[_parentWindow windowNumber]];
}

-(BOOL)acceptsFirstResponder {
   return YES;
}

-(BOOL)makeFirstResponder:(NSResponder *)responder {

   if(_firstResponder==responder || 
      ([responder isKindOfClass:[NSControl class]] && _firstResponder==[(NSControl *)responder currentEditor]))
    return YES;

   if(_firstResponder != nil && ![_firstResponder resignFirstResponder])
    return NO;

   _firstResponder=responder;

   if([_firstResponder becomeFirstResponder])
    return YES;

   _firstResponder=self;
   
   return NO;
}

/* The first view in the tree that will accept key focus.  macOS leaves a
 * window's first responder as the window itself until something claims it,
 * and its key view loop normally supplies the content view; a custom view
 * with no loop (Gecko's widget view, for one) never gets focus that way, so
 * keyDown lands on the window and is lost. */
static NSView *ravynDeepestAcceptingView(NSView *view) {
   if (view == nil)
      return nil;
   NSView *best = [view acceptsFirstResponder] ? view : nil;
   NSArray *subviews = [view subviews];
   NSUInteger i, count = [subviews count];
   for (i = 0; i < count; i++) {
      NSView *found = ravynDeepestAcceptingView([subviews objectAtIndex:i]);
      if (found != nil)
         best = found;
   }
   return best;
}

/* A responder that only inherits -keyDown: from NSResponder swallows the
 * event: NSResponder's default interprets it into insertText:/doCommandBy-
 * Selector: and this AppKit neither bubbles the event up the responder chain
 * nor implements those, so the keystroke disappears.  A view that overrides
 * -keyDown: (Gecko's content view, a text view) is the one that wants it. */
static IMP ravynPlainKeyDownIMP(void) {
   static IMP plain = NULL;
   if (plain == NULL)
      plain = class_getMethodImplementation([NSResponder class], @selector(keyDown:));
   return plain;
}

-(void)makeKeyWindow {
    if(!_hasBeenOnScreen){
        _hasBeenOnScreen=YES;
        
        // Ref. http://www.cocoadev.com/index.pl?KeyViewLoopGuidelines
        
        // If there is an initial first responder there is a manual key view loop and we don't calculate one
        if([self initialFirstResponder]!=nil)
            [self makeFirstResponder:[self initialFirstResponder]];
        else {
            // otherwise calculate one and set the first responder
            if ([self autorecalculatesKeyViewLoop]) {
                [self recalculateKeyViewLoop];
            }
            if([self firstResponder]==self) {
                NSView *firstResponder = [_contentView nextValidKeyView];
                if(firstResponder==nil || [firstResponder methodForSelector:@selector(keyDown:)] == ravynPlainKeyDownIMP())
                    firstResponder = ravynDeepestAcceptingView(_contentView);
                if(firstResponder!=nil)
                    [self makeFirstResponder:firstResponder];
            }
        }
    }
}

-(void)makeMainWindow {
   [self becomeMainWindow];
}

-(void)becomeKeyWindow {
	
	// The platform should always be told to become key when we want to 
	// become key
	[self makeKeyWindow];
	
   if([self isKeyWindow]) // if we don't return early we may resign ourself
    return;

// Become key window before the previous key window resigns so that the new key window is valid
// before NSWindowDidResignKeyNotification is sent.
   NSWindow *keyWindow=[NSApp keyWindow];
   
   [NSApp _setKeyWindow:self];
      
   [keyWindow resignKeyWindow];

   if(_firstResponder!=self && [_firstResponder respondsToSelector:_cmd])
    [_firstResponder performSelector:_cmd];
 
   [self postNotificationName:NSWindowDidBecomeKeyNotification];
}

-(void)resignKeyWindow {
   if(_firstResponder!=self && [_firstResponder respondsToSelector:_cmd])
    [_firstResponder performSelector:_cmd];

   [self postNotificationName:NSWindowDidResignKeyNotification];
}

-(void)becomeMainWindow {
    if([self isMainWindow])
        return;

    NSWindow *mainWindow=[NSApp mainWindow];
    [NSApp _setMainWindow:self];
    [mainWindow resignMainWindow];
   
    [self postNotificationName:NSWindowDidBecomeMainNotification];
}

-(void)resignMainWindow {
    [self postNotificationName:NSWindowDidResignMainNotification];
}

- (NSTimeInterval)animationResizeTime:(NSRect)frame {
    return 0.20;
}

-(void)selectNextKeyView:sender {
   if([_firstResponder isKindOfClass:[NSView class]]){
    NSView *view=(NSView *)_firstResponder;

    [self selectKeyViewFollowingView:view];
   }
}

-(void)selectPreviousKeyView:sender {
   if([_firstResponder isKindOfClass:[NSView class]]){
    NSView *view=(NSView *)_firstResponder;

    [self selectKeyViewPrecedingView:view];
   }
}

-(void)selectKeyViewFollowingView:(NSView *)view {
   NSView *next=[view nextValidKeyView];
      
   [self makeFirstResponder:next];
}

-(void)selectKeyViewPrecedingView:(NSView *)view {
   NSView *next=[view previousValidKeyView];

   [self makeFirstResponder:next];
}

-(void)recalculateKeyViewLoopIfNeeded {
    if(YES){
      //  _needsKeyViewLoop=NO;
        
        NSArray *sorted=[_NSKeyViewPosition sortedKeyViewPositionsWithView:_contentView];
        NSUInteger i,count=[sorted count];
        
        for(i=0;i<count;i++){
            _NSKeyViewPosition *position=[sorted objectAtIndex:i];
            
            if(i+1<count){
                [[position view] setNextKeyView:[[sorted objectAtIndex:i+1] view]];
            }
            else {
                [[position view] setNextKeyView:[[sorted objectAtIndex:0] view]];
            }
        }
    }
}

-(void)recalculateKeyViewLoop {
    //_needsKeyViewLoop=YES;
    // This should be deferred
    [self recalculateKeyViewLoopIfNeeded];
}

-(NSSelectionDirection)keyViewSelectionDirection {
   return (NSSelectionDirection)0;
}

- (void)disableKeyEquivalentForDefaultButtonCell {
    _defaultButtonCellKeyEquivalentDisabled = YES;
}

- (void)enableKeyEquivalentForDefaultButtonCell {
    _defaultButtonCellKeyEquivalentDisabled = NO;
}

-(NSText *)fieldEditor:(BOOL)create forObject:object {
   NSTextView *newFieldEditor = nil;
   if([_delegate respondsToSelector:@selector(windowWillReturnFieldEditor:toObject:)])
      newFieldEditor = [_delegate windowWillReturnFieldEditor:self toObject:object];
   
   if(create && newFieldEditor == nil && _sharedFieldEditor == nil)
      newFieldEditor = _sharedFieldEditor = [[NSTextView alloc] init];
   
   if (newFieldEditor)
      _currentFieldEditor = newFieldEditor;   
   else
      _currentFieldEditor = _sharedFieldEditor;
   
   if (_currentFieldEditor) {
      [_currentFieldEditor setHorizontallyResizable:NO];
      [_currentFieldEditor setVerticallyResizable:NO];
      [_currentFieldEditor setFieldEditor:YES];
      [_currentFieldEditor setAutoresizingMask:NSViewWidthSizable|NSViewHeightSizable];
   }
   
   return _currentFieldEditor;
}

-(void)endEditingFor:object {
   if (_currentFieldEditor) {
      if ((NSResponder *)_currentFieldEditor == _firstResponder) {
         _firstResponder = object;
         [_currentFieldEditor resignFirstResponder];
      }
      [_currentFieldEditor setDelegate:nil];
      [_currentFieldEditor removeFromSuperview];
      [_currentFieldEditor setString:@""];
      _currentFieldEditor = nil;
   }
}

-(void)disableScreenUpdatesUntilFlush {
}

-(void)useOptimizedDrawing:(BOOL)flag {
   // do nothing
}

-(BOOL)viewsNeedDisplay {
   return _viewsNeedDisplay;
}

-(void)setViewsNeedDisplay:(BOOL)flag {
   if(flag && !_viewsNeedDisplay){
    // The run-loop performSelector here re-enters limitDateForMode: from inside a
    // scheduled block, which can starve event polling when redraws keep marking
    // views dirty. NSApplication already calls _displayAllWindowsIfNeeded at the
    // end of every poll, so just flag here and let the next iteration repaint.
   }
	_viewsNeedDisplay=flag;
}

-(void)setNeedsDisplay:(BOOL)flag {
   [self setViewsNeedDisplay:flag];
}

-(void)disableFlushWindow {
   _flushDisabled++;
}

-(void)enableFlushWindow {
   _flushDisabled--;
}

-(void)flushWindow {    if(_flushDisabled > 0)
        _flushNeeded=YES;
    else {
        _flushNeeded=NO;
        O2ContextFlush(_context);
        /* Dirty-rect compositing: WindowServer only recomposites windows it
         * believes changed, and there is no content RPC, so tell it the
         * window's surface was just updated. */
        if(_isVisible)
            [self _updateWSState];
    }
}

-(void)flushWindowIfNeeded {
   if(_flushNeeded)
    [self flushWindow];
}

-(void)displayIfNeeded {
   if(![self isVisible] || [self isMiniaturized]) {
       _viewsNeedDisplay = NO;
       return;
   }
   if([self viewsNeedDisplay]){
    NSAutoreleasePool *pool=[NSAutoreleasePool new];
	if ([NSGraphicsContext quartzDebuggingIsEnabled] == YES) {

		// Show all the views getting redrawn
	   [NSGraphicsContext setQuartzDebugMode: YES];
	   [self disableFlushWindow];
	   [_backgroundView displayIfNeeded];
	   [self enableFlushWindow];
	   [self flushWindowIfNeeded];
	}

	[NSGraphicsContext setQuartzDebugMode: NO];

    [self disableFlushWindow];
    [_backgroundView displayIfNeeded];
    [self enableFlushWindow];
    [self flushWindowIfNeeded];
    [self setViewsNeedDisplay:NO];
    [pool release];
   }
}

-(void)display {
/* FIXME: See Issue #405, display when the window is not visible causes layout problems (maybe the underlying Win32 window doesnt exist and we're not getting resize feedback messages?), so there is a problem. The fix is to not display when we aren't visible, displayIfNeeded does this already so it makes sense. The underlying problem should be fixed too though.
 */
   if([self isVisible]){
    NSAutoreleasePool *pool=[NSAutoreleasePool new];

	if ([NSGraphicsContext quartzDebuggingIsEnabled] == YES) {

		// Show all the views getting redrawn
	   [NSGraphicsContext setQuartzDebugMode: YES];
	   [self disableFlushWindow];
	   [_backgroundView display];
	   [self enableFlushWindow];
	   [self flushWindowIfNeeded];
	}

	[NSGraphicsContext setQuartzDebugMode: NO];

	[self disableFlushWindow];
    struct timeval t0, t1;
    gettimeofday(&t0, NULL);
    [_backgroundView display];
    gettimeofday(&t1, NULL);
    long elapsed_ms = (t1.tv_sec - t0.tv_sec) * 1000L
                    + (t1.tv_usec - t0.tv_usec) / 1000L;

    if(elapsed_ms > 500)   /* only the pathological frames */
        fprintf(stderr, "[NSDRAWT] pid=%d win=%d %dx%d %ld ms\n",
                (int)getpid(), (int)_number,
                (int)_frame.size.width, (int)_frame.size.height, elapsed_ms);
    [self enableFlushWindow];
    [self flushWindowIfNeeded];
    [pool release];
   }
   else {
    // If we were asked to display and weren't visible, mark it for display
    [_backgroundView setNeedsDisplay:YES];
}
}

-(void)invalidateShadow {
   // Do nothing
}

-(void)cacheImageInRect:(NSRect)rect {
   (void)rect;
}

-(void)restoreCachedImage {
}

-(void)discardCachedImage {
}

-(BOOL)areCursorRectsEnabled {
   return (_cursorRectsDisabled<=0)?YES:NO;
}

-(void)disableCursorRects {
   _cursorRectsDisabled++;
   if(_cursorRectsDisabled==1)
    [self _invalidateTrackingAreas];
}

-(void)enableCursorRects {
   _cursorRectsDisabled--;
   if(_cursorRectsDisabled==0)
    [self _invalidateTrackingAreas];
}

-(void)discardCursorRects {
   [[self _backgroundView] discardCursorRects];
   [self _invalidateTrackingAreas];
}

// Apple docs say: "sends -resetCursorRects to every NSView object in the [...] hierarchy",
// and it means that. No [[self _backgroundView] resetCursorRects] and trusting in
// recursion through the view hierarchy.
-(void)_resetCursorRectsInView:(NSView *)view {
   NSArray *subviews=[view subviews];
   int      i,count=[subviews count];

   for(i=0;i<count;i++)
    [self _resetCursorRectsInView:[subviews objectAtIndex:i]];

   [view resetCursorRects];
}

-(void)resetCursorRects {
   [self discardCursorRects];
   [self _resetCursorRectsInView:_backgroundView];
   [self _invalidateTrackingAreas];
}

-(void)invalidateCursorRectsForView:(NSView *)view {
   [view discardCursorRects];
   [self _resetCursorRectsInView:view];
   [self _invalidateTrackingAreas];
}

// This shall be received in case of
// - -[NSWindows areCursorRectsEnabled] changes
// - -[NSApplication isActive] changes
// - the number or TrackingAreas has changed
// - a property of one of the TrackingAreas has changed
// - a frame of this window or one the relevant views has changed.
-(void)_invalidateTrackingAreas {
   // Rebuild it on demand.
   [_trackingAreas release];
   _trackingAreas=nil;
}

// Never send this directly, except you actually need _trackingAreas.
-(void)_resetTrackingAreas {
   if(_trackingAreas==nil){
    NSInteger count;
    BOOL toolTipsAllowed=[[NSApplication sharedApplication] isActive] ||
                         [self allowsToolTipsWhenApplicationIsInactive];

    NSMutableArray *collectedAreas=[[NSMutableArray alloc] init];
    [[self _backgroundView] _collectTrackingAreasForWindowInto:collectedAreas];
    _trackingAreas=collectedAreas;
    
    count=[_trackingAreas count];
    while(--count>=0){
     NSTrackingArea *area=[_trackingAreas objectAtIndex:count];

     if((_cursorRectsDisabled>0 && [area options]&NSTrackingCursorUpdate) ||
        ([area _isToolTip] && !toolTipsAllowed))
      [_trackingAreas removeObjectAtIndex:count];
    }

    if(!toolTipsAllowed){
     // We have to do this here as Area handling won't even recignize ToolTips now.
     NSToolTipWindow *toolTipWindow=[NSToolTipWindow sharedToolTipWindow];

     [NSObject cancelPreviousPerformRequestsWithTarget:toolTipWindow selector:@selector(orderFront:) object:nil];
     [toolTipWindow orderOut:nil];
    }
   }
}

-(void)close {
    { static int n = 0;
      if(n < 20) { ++n;
        fprintf(stderr, "[NSCLOSE] close entered win=%u visible=%d\n",
                (unsigned)_number, (int)_isVisible); } }
    /* Destroy the server-side window first.  It used to come last, after
     * -orderOut:, the child-window fan-out and NSWindowWillCloseNotification,
     * and on a measured close click the notification fan-out never returned:
     * the window went HIDDEN, no destroy ever reached the server, and the
     * next state flush re-shown it as NORMAL.  A close has to be atomic from
     * the server's point of view -- once the request is out, nothing that a
     * delegate does afterwards can leave a live orphan window behind. */
    unsigned number = _number;
    struct wsRPCWindow data;
    memset(&data, 0, sizeof(data));
    data.base.code = kWSWindowDestroy;
    data.base.len = sizeof(struct wsRPCWindow) - sizeof(struct wsRPCBase);
    data.windowID = number;
    data.x = _frame.origin.x;
    data.y = _frame.origin.y;
    data.w = _frame.size.width;
    data.h = _frame.size.height;
    data.style = _styleMask;
    data.level = _level;
    kern_return_t rc = _windowServerRPC(&data, sizeof(data), NULL, NULL);
    { static int n = 0;
      if(n < 20) { ++n;
        fprintf(stderr, "[NSCLOSE] close win=%u sent destroy rc=%d\n",
                number, (int)rc); } }

    /* The window no longer exists on the server; every later state flush has
     * to be a no-op rather than a resurrection. */
    _number = 0;
    _isVisible = NO;

    [self orderOut:nil];

    [_childWindows makeObjectsPerformSelector:@selector(_parentWindowDidClose:) withObject:self];
        [_drawers makeObjectsPerformSelector:@selector(parentWindowDidClose:) withObject:self];

    [self postNotificationName:NSWindowWillCloseNotification];

    [NSApp _removeWindow:self];
    if(_releaseWhenClosed)
        [self autorelease];
}

-(void)center {
   NSRect    frame=[self frame];
   NSScreen *screen=[self screen];
   NSRect    screenFrame;

   if(screen==nil)
    screen=[[NSScreen screens] objectAtIndex:0];

   screenFrame=[screen frame];

   frame.origin.x=floor(screenFrame.origin.x+screenFrame.size.width/2-frame.size.width/2);
   frame.origin.y=floor(screenFrame.origin.y+screenFrame.size.height/2-frame.size.height/2);

   [self setFrame:frame display:YES];
}

-(void)orderWindow:(NSWindowOrderingMode)place relativeTo:(int)relativeTo {
// The move notifications are sent under unknown conditions around orderFront: in the Apple AppKit, we do them all the time here until it's figured out. I suspect it is a side effect of off-screen windows being at off-screen coordinates (as opposed to just being hidden)
   [self postNotificationName:NSWindowWillMoveNotification];
   switch(place){
    case NSWindowAbove:
     [self update];
     _isVisible=YES;
     [_backgroundView setNeedsDisplay:YES];
     [self setViewsNeedDisplay:YES];
     [self display];
     [self _updateWSState];
     if(![self isKindOfClass:[NSPanel class]] && ![self isExcludedFromWindowsMenu]) {
         [NSApp changeWindowsItem:self title:_title filename:NO];
     }
     break;

    case NSWindowBelow:
     [self update];

     _isVisible=YES;
     [_backgroundView setNeedsDisplay:YES];
     [self setViewsNeedDisplay:YES];
     [self display];
     [self _updateWSState];
     if(![self isKindOfClass:[NSPanel class]] && ![self isExcludedFromWindowsMenu]) {
       [NSApp changeWindowsItem:self title:_title filename:NO];
     }
     break;
    case NSWindowOut:   
     _isVisible=NO;
     if([self isKeyWindow]){
      [NSApp _setKeyWindow:nil];
      [self resignKeyWindow];
     }
     if([self isMainWindow]){
      [NSApp _setMainWindow:nil];
      [self resignMainWindow];
     }
     [self _updateWSState];
     if (![self isKindOfClass:[NSPanel class]]) {
       [NSApp removeWindowsItem:self];
     }
     break;
   }

   [self postNotificationName:NSWindowDidMoveNotification];
}

-(void)orderFrontRegardless {
   [self orderWindow:NSWindowAbove relativeTo:0];
}

-(NSPoint)mouseLocationOutsideOfEventStream {
    struct wsRPCSimple data = { {kCGGetLastMouseDelta, 0}, 0, 0, 0, 0};
    int len = sizeof(data);
    kern_return_t ret = _windowServerRPC(&data, sizeof(data), &data, &len);

    if(ret == KERN_SUCCESS)
        return [self convertScreenToBase:NSMakePoint(data.val1, data.val2)];

   return NSZeroPoint;
}

-(NSEvent *)currentEvent {
    return [NSApp currentEvent];
}

-(NSEvent *)nextEventMatchingMask:(unsigned int)mask {
   return [self nextEventMatchingMask:mask untilDate:[NSDate distantFuture]
      inMode:NSEventTrackingRunLoopMode dequeue:YES];
}

-(void) captureEvents {
}

-(NSEvent *)nextEventMatchingMask:(unsigned int)mask untilDate:(NSDate *)untilDate inMode:(NSString *)mode dequeue:(BOOL)dequeue {
   NSEvent *event;

// this should get migrated down into event queue

   [self captureEvents]; // what does this do?

   do {
    event=[NSApp nextEventMatchingMask:mask untilDate:untilDate inMode:mode dequeue:dequeue];

   }while(!(mask&NSEventMaskFromType([event type])));

   return event;
}

-(void)discardEventsMatchingMask:(unsigned)mask beforeEvent:(NSEvent *)event {
   [NSApp discardEventsMatchingMask:mask beforeEvent:event];
}

-(void)sendEvent:(NSEvent *)event {
    
    // Some events can cause our window to be destroyed
    // So make sure self lives at least through this current run loop...
    [[self retain] autorelease];

    if (_sheetContext != nil) {
        NSView *view = [_backgroundView hitTest:[event locationInWindow]];

        // Pretend that the event goes to the toolbar's view, no matter where it really is.
        // Could cause problems if custom views wanted to do something while the palette is running;
        // however they shouldn't be doing that!
        if ([[self toolbar] customizationPaletteIsRunning] &&
            (view == [[self toolbar] _view] || [[[[self toolbar] _view] subviews] containsObject:view])) {
            switch ([event type]) {
                case NSLeftMouseDown:
                    [[[self toolbar] _view] mouseDown:event];
                    break;
                    
                case NSLeftMouseUp:
                    [[[self toolbar] _view] mouseUp:event];
                    break;

                case NSLeftMouseDragged:
                    [[[self toolbar] _view] mouseDragged:event];
                    break;
                                        
                default:
                    break;
            }
			return;
        }
        else if ([event type] == NSPlatformSpecific){
            //[self _setSheetOriginAndFront];
            return;
        }
    }

    BOOL shouldValidateToolbarItems = YES;
	// OK let's see if anyone else wants it
   switch([event type]){

    case NSLeftMouseDown:{
        /* Loc/bounds at dispatch: after a zoom, clicks aimed at the
         * titlebar controls stopped reaching NSThemeFrame.mouseDown (no
         * [THEME] hit-controls) while the same click on the unzoomed window
         * worked -- this line is the coordinate evidence for why. */
        static int nDown = 0;
        if(nDown < 40) {
            nDown++;
            fprintf(stderr, "[NSWIN] mouseDown loc=%.0f,%.0f frame=%.0f,%.0f %.0fx%.0f "
                "bg=%dx%d content=%.0f,%.0f %.0fx%.0f\n",
                [event locationInWindow].x, [event locationInWindow].y,
                _frame.origin.x, _frame.origin.y, _frame.size.width, _frame.size.height,
                (int)[_backgroundView bounds].size.width,
                (int)[_backgroundView bounds].size.height,
                _contentView.frame.origin.x, _contentView.frame.origin.y,
                _contentView.frame.size.width, _contentView.frame.size.height);
        }
        NSView *view=[_backgroundView hitTest:[event locationInWindow]];

        if([view acceptsFirstResponder]){
            [self makeFirstResponder:view];
        }

        // Event goes to view, not first responder
        [view mouseDown:event];
        _mouseDownLocationInWindow=[event locationInWindow];
     }
     break;

    case NSLeftMouseUp:
     [[_backgroundView hitTest:_mouseDownLocationInWindow] mouseUp:event];
     _mouseDownLocationInWindow=NSMakePoint(NAN,NAN);
     break;

    case NSRightMouseDown:
      _mouseDownLocationInWindow=[event locationInWindow];
     [[_backgroundView hitTest:[event locationInWindow]] rightMouseDown:event];
     break;

    case NSRightMouseUp:
     [[_backgroundView hitTest:_mouseDownLocationInWindow] rightMouseUp:event];
     _mouseDownLocationInWindow=NSMakePoint(NAN,NAN);
     break;

    case NSMouseMoved:{
      NSView *hit=[_backgroundView hitTest:[event locationInWindow]];

      if(hit==nil)
       [self mouseMoved:event];
      else
       [hit mouseMoved:event];
     }
     break;

    case NSLeftMouseDragged:    
     [[_backgroundView hitTest:_mouseDownLocationInWindow] mouseDragged:event];
     break;

    case NSRightMouseDragged:
     [[_backgroundView hitTest:_mouseDownLocationInWindow] rightMouseDragged:event];
     break;

    case NSOtherMouseDown:
      _mouseDownLocationInWindow=[event locationInWindow];
     [[_backgroundView hitTest:[event locationInWindow]] otherMouseDown:event];
     break;

    case NSOtherMouseUp:
     [[_backgroundView hitTest:_mouseDownLocationInWindow] otherMouseUp:event];
     _mouseDownLocationInWindow=NSMakePoint(NAN,NAN);
     break;

    case NSOtherMouseDragged:
     [[_backgroundView hitTest:_mouseDownLocationInWindow] otherMouseDragged:event];
     break;

    case NSMouseEntered:
     [[_backgroundView hitTest:[event locationInWindow]] mouseEntered:event];
     break;

    case NSMouseExited:
     [[_backgroundView hitTest:[event locationInWindow]] mouseExited:event];
     break;

    case NSKeyDown: {
     NSResponder *target = _firstResponder;
     /* Redirect to a view that actually implements -keyDown: when focus
      * landed on a plain view (one that only has NSResponder's default).
      * Gecko attaches its content view after the window becomes key and only
      * re-claims focus on a click, so without this every keystroke is lost
      * until the user clicks the page. */
     if(target != nil && [target methodForSelector:@selector(keyDown:)] == ravynPlainKeyDownIMP()) {
      NSView *better = ravynDeepestAcceptingView(_contentView);
      if(better != nil && [better methodForSelector:@selector(keyDown:)] != ravynPlainKeyDownIMP())
       target = better;
     }
     [target keyDown:event];
     break;
    }

    case NSKeyUp:
     [_firstResponder keyUp:event];
     break;

    case NSFlagsChanged:
     [_firstResponder flagsChanged:event];
     break;

    case NSPlatformSpecific:
     break;

    case NSScrollWheel:
     [[_backgroundView hitTest:[event locationInWindow]] scrollWheel:event];
     break;

    case NSAppKitDefined:
     // Nothing special to do
     break;
           
    default:
     shouldValidateToolbarItems = NO;
     break;
   }
    if (shouldValidateToolbarItems && [self toolbar]) {
        [NSObject cancelPreviousPerformRequestsWithTarget:[self toolbar] selector:@selector(validateVisibleItems) object:nil];
        [[self toolbar] performSelector:@selector(validateVisibleItems) withObject:nil afterDelay:.5];

    }
}

-(void)postEvent:(NSEvent *)event atStart:(BOOL)atStart {
   [NSApp postEvent:event atStart:atStart];
}

-(BOOL)tryToPerform:(SEL)selector with:object {   
   if([super tryToPerform:selector with:object])
    return YES;
   
   if([_delegate respondsToSelector:selector]){
    [_delegate performSelector:selector withObject:object];
    return YES;
   }
   
   return NO;
}

-(NSPoint)cascadeTopLeftFromPoint:(NSPoint)topLeftPoint {
   BOOL    reposition = NO;
   NSSize  screenSize = [[self screen] frame].size;
   NSRect  frame = [self frame];
   
   if (frame.origin.x < 0.0 || screenSize.width  <= frame.origin.x + frame.size.width)
   {
      frame.origin.x = 2.0;
      reposition = YES;
   }
   
   if (frame.origin.y < 0.0 || screenSize.height <= frame.origin.y + frame.size.height)
   {
      frame.origin.y = 2.0;
      reposition = YES;
   }
   
   if (topLeftPoint.x != 0.0 && topLeftPoint.x + frame.size.width + 20.0 < screenSize.width)
   {
      topLeftPoint.x += 18.0;
      frame.origin.x = topLeftPoint.x;
      reposition = YES;
   }
   else
      topLeftPoint.x = frame.origin.x;
   
   if (topLeftPoint.y != 0.0 && topLeftPoint.y - frame.size.height - 23.0 >= 0.0)
   {
      topLeftPoint.y -= 21.0;
      frame.origin.y = topLeftPoint.y - frame.size.height;
      reposition = YES;
   }
   else
      topLeftPoint.y = frame.origin.y + frame.size.height;
   
   if (reposition)
      [self setFrame:frame display:YES];

   return topLeftPoint;
}

-(NSData *)dataWithEPSInsideRect:(NSRect)rect {
   return [_backgroundView dataWithEPSInsideRect:rect];
}

-(NSData *)dataWithPDFInsideRect:(NSRect)rect {
   return [_backgroundView dataWithPDFInsideRect:rect];
}

-(void)registerForDraggedTypes:(NSArray *)types {
   _draggedTypes=[types copy];
}

-(void)unregisterDraggedTypes {
   [_draggedTypes release];
   _draggedTypes=nil;
}

-(void)dragImage:(NSImage *)image at:(NSPoint)location offset:(NSSize)offset event:(NSEvent *)event pasteboard:(NSPasteboard *)pasteboard source:source slideBack:(BOOL)slideBack {
   [[NSDraggingManager draggingManager] dragImage:image at:location offset:offset event:event pasteboard:pasteboard source:source slideBack:slideBack];
}

-validRequestorForSendType:(NSString *)sendType returnType:(NSString *)returnType {
   (void)sendType;
   (void)returnType;
   return nil;
}

-(void)update {
    [[self toolbar] validateVisibleItems];
   [[NSNotificationCenter defaultCenter]
       postNotificationName:NSWindowDidUpdateNotification
                     object:self];
}

-(void)makeKeyAndOrderFront:sender {
    if ([self isMiniaturized]) {
        [self deminiaturize:self];
    }

// Order window before making it key, per doc.s and behavior

   [self orderWindow:NSWindowAbove relativeTo:0];

	if([self canBecomeKeyWindow])
		[self makeKeyWindow];

   if([self canBecomeMainWindow])
    [self makeMainWindow];
}

-(void)orderFront:sender {
   [self orderWindow:NSWindowAbove relativeTo:0];
}

-(void)orderBack:sender {
   [self orderWindow:NSWindowBelow relativeTo:0];
}

-(void)orderOut:sender {
   [self orderWindow:NSWindowOut relativeTo:0];
}

-(void)performClose:sender 
{
  /* Bounded trace: a close click that reaches -mouseDown: on the right
   * control rect still has three silent early returns below, and each one
   * looks identical from the outside ("nothing happened"). */
  { static int n = 0;
    if(n < 20) { ++n;
      fprintf(stderr, "[NSCLOSE] performClose win=%u delegate=%s controller=%p\n",
              (unsigned)_number,
              _delegate ? class_getName([_delegate class]) : "(nil)",
              (void *)_windowController); } }

  if([_delegate respondsToSelector:@selector(windowShouldClose:)])
    {
      BOOL should = [_delegate windowShouldClose:self];
      { static int n = 0;
        if(n < 20) { ++n;
          fprintf(stderr, "[NSCLOSE] delegate windowShouldClose=%d\n", (int)should); } }
      if(!should)
        return;
    }
  else if ([self respondsToSelector:@selector(windowShouldClose:)])
    {
      if (![self windowShouldClose:self])
        return;
    }
  
  NSDocument * document = _windowController ? [_windowController document] : nil;
  { static int n = 0;
    if(n < 20) { ++n;
      fprintf(stderr, "[NSCLOSE] document=%p modal=%d\n",
              (void *)document, (int)([NSApp modalWindow] == self)); } }
  if (document)
    {
      [document shouldCloseWindowController:_windowController 
                                   delegate:self 
                        shouldCloseSelector:@selector(_document:shouldClose:contextInfo:)
                                contextInfo:NULL];
    }
  else
    {
	// Clicking the close button on a Window generates a performClose:, in a non-modal case we just close the window. If the window is a modal window, we abort the session, but do not close the window. So far it looks like we should not close the window too.

        if([NSApp modalWindow]==self)
            [NSApp abortModal];
        else
           [self close];
    }
}

-(void)_document:(NSDocument *)document shouldClose:(BOOL)shouldClose contextInfo:(void *)context
{
  // Callback used by performClose:
  if (shouldClose)
    {
      [self close];
    }
}

-(void)performMiniaturize:sender {
   [self miniaturize:sender];
}

-(void)performZoom:sender {
	[self zoom: sender];
}

- (NSRect) zoomedFrame; 
{
	NSScreen *screen = [self screen];
	NSRect zoomedFrame = [screen visibleFrame];
	
	if (_delegate && [_delegate respondsToSelector: @selector(windowWillUseStandardFrame:defaultFrame:)]) {
		zoomedFrame = [_delegate windowWillUseStandardFrame: self defaultFrame: zoomedFrame];
	} else if ([self respondsToSelector: @selector( windowWillUseStandardFrame:defaultFrame: )]) {
		zoomedFrame = [self windowWillUseStandardFrame: self defaultFrame: zoomedFrame];
	}
	//	zoomedFrame = [self constrainFrameRect: zoomedFrame toScreen: screen];

	return zoomedFrame;
}

-(void)zoom:sender {
	NSRect zoomedFrame = [self zoomedFrame];
	{ static int n = 0;
	  if(n < 12) { ++n;
	    NSScreen *sc = [self screen];
	    NSRect vis = sc ? [sc visibleFrame] : NSZeroRect;
	    NSRect sfr = sc ? [sc frame] : NSZeroRect;
	    fprintf(stderr, "[ZOOM] win=%d zoomed=%d saved=%d,%d %dx%d "
	            "zoomtarget=%d,%d %dx%d screen=%dx%d vis=%d,%d %dx%d\n",
	            (int)_number, (int)_isZoomed,
	            (int)_savedFrame.origin.x, (int)_savedFrame.origin.y,
	            (int)_savedFrame.size.width, (int)_savedFrame.size.height,
	            (int)zoomedFrame.origin.x, (int)zoomedFrame.origin.y,
	            (int)zoomedFrame.size.width, (int)zoomedFrame.size.height,
	            (int)sfr.size.width, (int)sfr.size.height,
	            (int)vis.origin.x, (int)vis.origin.y,
	            (int)vis.size.width, (int)vis.size.height); } }
	if (_isZoomed || NSEqualRects(_frame, zoomedFrame)) {
		if (!NSEqualRects(_savedFrame, NSZeroRect) && !NSEqualRects(_savedFrame, zoomedFrame))
			zoomedFrame = _savedFrame;
	} else {
		_savedFrame = [self frame];
	}
	
	// Make sure we obey our minimums
	NSSize minSize = [self minSize];
	if (NSWidth(zoomedFrame) < minSize.width) {
		zoomedFrame.size.width = minSize.width;
	}
	if (NSHeight(zoomedFrame) < minSize.height) {
		zoomedFrame.size.height = minSize.height;
	}
	
	BOOL shouldZoom = YES;
	if (_delegate && [_delegate respondsToSelector: @selector( windowShouldZoom:toFrame: )]) {
		shouldZoom = [_delegate windowShouldZoom: self toFrame: zoomedFrame];
	} else if ([self respondsToSelector: @selector( windowShouldZoom:toFrame: )]) {
		shouldZoom = [self windowShouldZoom: self toFrame: zoomedFrame];
	}
	
	if (shouldZoom) {
		_isZoomed = !_isZoomed;
		[self setFrame: zoomedFrame display: YES];
	}
}

-(void)miniaturize:sender {
    _isMiniaturized = YES;
    _isZoomed = NO;
    [self _updateWSState];
}

-(void)deminiaturize:sender {
    _isMiniaturized = NO;
    [self _updateWSState];
}

-(void)print:sender {
   [_backgroundView print:sender];
}

-(void)toggleToolbarShown:sender {    
    [_toolbar setVisible:![_toolbar isVisible]];
    [sender setTitle:[NSString stringWithFormat:@"%@ Toolbar", [_toolbar isVisible] ? @"Hide" : @"Show"]];
}

-(void)runToolbarCustomizationPalette:sender {
    [_toolbar runCustomizationPalette:sender];
}

- (void)keyDown:(NSEvent *)event {
    if ([self performKeyEquivalent:event] == NO)
        [self interpretKeyEvents:[NSArray arrayWithObject:event]];
}

- (void)doCommandBySelector:(SEL)selector {
    if ([_delegate respondsToSelector:selector])
        [_delegate performSelector:selector withObject:nil];
    else
        [super doCommandBySelector:selector];
}

- (void)insertTab:sender {
    [self selectNextKeyView:nil];
}

- (void)insertBacktab:sender {
    [self selectPreviousKeyView:nil];
}

- (void)insertNewline:sender {
    if (_defaultButtonCell != nil)
        [(NSControl *)[_defaultButtonCell controlView] performClick:nil];
}

-(void)_showForActivation {
   if(_hiddenForDeactivate){
    _hiddenForDeactivate=NO;
   }
}


-(void)showWindowWithoutActivation {
    _isVisible = YES;
    [self _updateWSState];
}

-(void)hideWindow {
    _isVisible = NO;
    [self _updateWSState];
}
 
-(void)_hideForDeactivation {
   if([self hidesOnDeactivate] && [self isVisible] && ![self isMiniaturized]){
    _hiddenForDeactivate=YES;
   }
}

-(void)_forcedHideForDeactivation {
	if([self isVisible]){
		_hiddenForDeactivate=YES;
		//_hiddenKeyWindow=[self isKeyWindow];
	}
}

-(BOOL)performKeyEquivalent:(NSEvent *)event {
   return [_backgroundView performKeyEquivalent:event];
}

-(void)setMenu:(NSMenu *)menu {
    [menu retain];
    [_menu release];
    _menu = menu;
}

-(NSMenu *)menu {
   return _menu;
}

-(BOOL)_isActive {
   return _isActive;
}

-(void)_setVisible:(BOOL)visible;
{
    _isVisible = visible;
    if(visible) {
        [self showWindowWithoutActivation];
    } else {
        [self hideWindow];
    }
}

// default NSDraggingDestination
-(NSDragOperation)draggingEntered:(id <NSDraggingInfo>)sender {
   return NSDragOperationNone;
}

-(NSDragOperation)draggingUpdated:(id <NSDraggingInfo>)sender {
   return [sender draggingSourceOperationMask];
}

-(void)draggingExited:(id <NSDraggingInfo>)sender {
   // do nothing
}

-(BOOL)prepareForDragOperation:(id <NSDraggingInfo>)sender {
   return YES;
}

-(BOOL)performDragOperation:(id <NSDraggingInfo>)sender {
   return NO;
}

-(void)concludeDragOperation:(id <NSDraggingInfo>)sender {
   // do nothing
}


-(NSArray *)_draggedTypes {
   return _draggedTypes;
}

-(void)_setSheetOrigin {
   NSWindow *sheet=[_sheetContext sheet];
   NSRect    sheetFrame=[sheet frame];
   NSRect    frame=[self frame];
   NSPoint   origin;

   origin.y=frame.origin.y+(frame.size.height-sheetFrame.size.height);
   origin.x=frame.origin.x+floor((frame.size.width-sheetFrame.size.width)/2);

   
   if ([self toolbar] != nil) {
       origin.y -= [[[self toolbar] _view] frame].size.height;
       
       // Depending on the final border types used on the toolbar and the sheets, the sheet placement
       // sometimes looks better with a little "adjustment"....
       origin.y++;
   }

   [sheet setFrameOrigin:origin];
}

-(void)_setSheetOriginAndFront {
   if(_sheetContext!=nil){
    [self _setSheetOrigin];

    [[_sheetContext sheet] orderFront:nil];
   }
}

-(void)_attachSheetContextOrderFrontAndAnimate:(NSSheetContext *)sheetContext {
   NSWindow *sheet = [sheetContext sheet];
   NSRect    sheetFrame;

   if ([sheet styleMask] != NSDocModalWindowMask)
    [sheet setStyleMask:NSDocModalWindowMask];

   [_sheetContext autorelease];
   _sheetContext=[sheetContext retain];

   [(NSThemeFrame *)[sheet _backgroundView] setWindowBorderType:NSWindowSheetBorderType];
   
   [self _setSheetOrigin];
   sheetFrame = [sheet frame];   
   
   sheet->_isVisible=YES;
   [sheet display];
   [[sheet platformWindow] sheetOrderFrontFromFrame:NSMakeRect(sheetFrame.origin.x,NSMaxY(sheetFrame),sheetFrame.size.width,0) aboveWindow:[self platformWindow]];
   [self makeKeyWindow];
}

- (void)_setSheetContext:(NSSheetContext *)sheetContext
{
	[sheetContext retain];
	[_sheetContext release];
	_sheetContext = sheetContext;
}

-(NSSheetContext *)_sheetContext {
   return _sheetContext;
}

-(void)_detachSheetContextAnimateAndOrderOut {
    NSWindow *sheet = [_sheetContext sheet];
    NSRect sheetFrame = [sheet frame];

    sheet->_isVisible=NO;
    [[sheet platformWindow] sheetOrderOutToFrame:NSMakeRect(sheetFrame.origin.x,NSMaxY(sheetFrame),sheetFrame.size.width,0)];
    
    [_sheetContext release];
    _sheetContext=nil;
}

-(void)_flashWindow {
   if([self isVisible])
    [_backgroundView setNeedsDisplay:YES];
}

#if 0 // This seems all backwards for WindowServer
-(void)platformWindowActivated:(CGWindow *)window displayIfNeeded:(BOOL)displayIfNeeded {
   [NSApp _windowWillBecomeActive:self];
   
   [self _setSheetOriginAndFront];
   [_childWindows makeObjectsPerformSelector:@selector(_parentWindowDidActivate:) withObject:self];
   [_drawers makeObjectsPerformSelector:@selector(parentWindowDidActivate:) withObject:self];

   _isActive=YES;
   if([self canBecomeKeyWindow])
    [self becomeKeyWindow];
   if([self canBecomeMainWindow] && ![self isMainWindow])
    [self becomeMainWindow];

   [_menuView setNeedsDisplay:YES];
   if(displayIfNeeded)
    [self displayIfNeeded];

   [NSApp _windowDidBecomeActive:self];
   
   [NSApp updateWindows];
}

-(void)platformWindowDeactivated:(CGWindow *)window checkForAppDeactivation:(BOOL)checkForAppDeactivation {
   [NSApp _windowWillBecomeDeactive:self];
   
   [_childWindows makeObjectsPerformSelector:@selector(_parentWindowDidDeactivate:) withObject:self];
   [_drawers makeObjectsPerformSelector:@selector(parentWindowDidDeactivate:) withObject:self];

   _isActive=NO;

   [_menuView setNeedsDisplay:YES];
   [self displayIfNeeded];

   if(checkForAppDeactivation)
    [NSApp performSelector:@selector(_checkForAppActivation)];

   [NSApp _windowDidBecomeDeactive:self];
   
   [NSApp updateWindows];
}

-(void)platformWindowDeminiaturized:(CGWindow *)window {
   [self _updatePlatformWindowTitle];
   if(_sheetContext!=nil){
    [[_sheetContext sheet] orderWindow:NSWindowAbove relativeTo:[self windowNumber]];
   }
   [self postNotificationName:NSWindowDidDeminiaturizeNotification];
   [NSApp updateWindows];
}

-(void)platformWindowMiniaturized:(CGWindow *)window {
    _isActive=NO;
    
   [self _updatePlatformWindowTitle];
   if(_sheetContext!=nil){
    [[_sheetContext sheet] orderWindow:NSWindowOut relativeTo:0];
   }
   
   [self postNotificationName:NSWindowDidMiniaturizeNotification];

   if([self isKeyWindow])
    [self resignKeyWindow];

   if([self isMainWindow])
    [self resignMainWindow];

   [_childWindows makeObjectsPerformSelector:@selector(_parentWindowDidMiniaturize:) withObject:self];
   [_drawers makeObjectsPerformSelector:@selector(parentWindowDidMiniaturize:) withObject:self];

   [NSApp updateWindows];
}

-(void)platformWindowExitMove:(CGWindow *)window {
   [self _setSheetOriginAndFront];
   [_childWindows makeObjectsPerformSelector:@selector(_parentWindowDidExitMove:) withObject:self];
   [_drawers makeObjectsPerformSelector:@selector(parentWindowDidExitMove:) withObject:self];
}

-(NSSize)platformWindow:(CGWindow *)window frameSizeWillChange:(NSSize)size {
   if(_resizeIncrements.width!=1 || _resizeIncrements.height!=1){
    NSSize vertical=size;
    NSSize horizontal=size;
    
    vertical.width=vertical.height*(_resizeIncrements.width/_resizeIncrements.height);
    horizontal.height=horizontal.width*(_resizeIncrements.height/_resizeIncrements.width);
    if(vertical.width*vertical.height>horizontal.width*horizontal.height)
     size=vertical;
    else
     size=horizontal;
   }
   

   if([_delegate respondsToSelector:@selector(windowWillResize:toSize:)])
    size=[_delegate windowWillResize:self toSize:size];

   return size;
}

-(void)platformWindowWillBeginSizing:(CGWindow *)window {
   [self postNotificationName:NSWindowWillStartLiveResizeNotification];
    _isInLiveResize=YES;
   [_backgroundView viewWillStartLiveResize];
}

-(void)platformWindowDidEndSizing:(CGWindow *)window {
   _isInLiveResize=NO;
   [_backgroundView viewDidEndLiveResize];
   [self postNotificationName:NSWindowDidEndLiveResizeNotification];
}

-(void)platformWindow:(CGWindow *)window needsDisplayInRect:(NSRect)rect {
    [self display];
}

-(void)platformWindowStyleChanged:(CGWindow *)window {
    [self display];
}

-(void)platformWindowWillClose:(CGWindow *)window {
   [self performClose:nil];
}

-(BOOL)platformWindowIgnoreModalMessages:(CGWindow *)window {
   if([NSApp modalWindow]==nil)
    return NO;

   if([self worksWhenModal])
    return NO;

   return ([NSApp modalWindow]==self)?NO:YES;
}

-(BOOL)platformWindowSetCursorEvent:(CGWindow *)window {
   NSMutableArray *exited=[NSMutableArray array];
   NSMutableArray *entered=[NSMutableArray array];
   NSMutableArray *moved=[NSMutableArray array];
   NSMutableArray *update=[NSMutableArray array];
   
   BOOL        cursorIsSet=NO;
   BOOL        raiseToolTipWindow=NO;
   NSUInteger  i,count;
   NSPoint     mousePoint=[self mouseLocationOutsideOfEventStream];


   // This collects only the active ones.
   [self _resetTrackingAreas];

   count=[_trackingAreas count];
   for(i=0;i<count;i++){
    NSTrackingArea *area=[_trackingAreas objectAtIndex:i];
    BOOL mouseWasInside=[area _mouseInside];
    BOOL mouseIsInside=NSPointInRect(mousePoint,[area _rectInWindow]);
    id owner=[area owner];

	   if([area _isToolTip]==YES){
		   NSToolTipWindow *toolTipWindow=[NSToolTipWindow sharedToolTipWindow];
		   
		   if([self isKeyWindow]==NO || [self _sheetContext]!=nil)
			   mouseIsInside=NO;
		   
		   if(mouseWasInside==YES && mouseIsInside==NO && [toolTipWindow _trackingArea]==area){
			   [NSObject cancelPreviousPerformRequestsWithTarget:toolTipWindow selector:@selector(orderFront:) object:nil];
			   [toolTipWindow orderOut:nil];
		   }
		   if(mouseWasInside==NO && mouseIsInside==YES){ // AllowsToolTipsWhenApplicationIsInactive
			   // is handled when rebuilding areas.
			   [NSObject cancelPreviousPerformRequestsWithTarget:toolTipWindow selector:@selector(orderFront:) object:nil];
			   [toolTipWindow orderOut:nil];
			   NSString *tooltip = nil;
			   
			   if([owner respondsToSelector:@selector(view:stringForToolTip:point:userData:)]==YES) {
				   NSPoint pt =[[area _view] convertPoint:mousePoint fromView:nil];
				   tooltip = [owner view:[area _view] stringForToolTip:area point:pt userData:[area userInfo]];
			   } else {
				   tooltip = [owner description];
			   }
               
               if (tooltip) {
                   [toolTipWindow setToolTip:tooltip];
                   
                   // This gives us some protection when ToolTip areas overlap:
                   [toolTipWindow _setTrackingArea:area];
                   
                   raiseToolTipWindow=YES;
               }
		   }
	   }
	   else{ // not ToolTip
     NSTrackingAreaOptions options=[area options];

     // Options by view activation.
     if(options&NSTrackingActiveAlways){
     }
     else if(options&NSTrackingActiveInActiveApp && [NSApp isActive]==NO){
      mouseIsInside=NO;
     }
     else if(options&NSTrackingActiveInKeyWindow && ([self isKeyWindow]==NO || [self _sheetContext]!=nil)){
      mouseIsInside=NO;
     }
     else if(options&NSTrackingActiveWhenFirstResponder && [area _view]!=[self firstResponder]){
      mouseIsInside=NO;
     }
     if(options&NSTrackingInVisibleRect){
      // This does not do hit testing, it just checks if it's inside the visible rect,
      // child views will cause the test to fail if they aren't tracking anything
      NSPoint check=[[area _view] convertPoint:mousePoint fromView:nil];
      
      if(!NSMouseInRect(check,[[area _view] visibleRect],[[area _view] isFlipped]))
       mouseIsInside=NO;
     }
     
//FIXME:
     if(options&NSTrackingEnabledDuringMouseDrag){
      // NSLog(@"NSTrackingEnabledDuringMouseDrag handling unimplemented.");
     }

     // Send appropriate events.
     if(options&NSTrackingMouseEnteredAndExited && mouseWasInside==NO && mouseIsInside==YES){
      [entered addObject:area];
     }
     if(options&(NSTrackingMouseEnteredAndExited|NSTrackingCursorUpdate) && mouseWasInside==YES && mouseIsInside==NO){
      [exited addObject:area];
     }
     if(options&NSTrackingMouseMoved && [self acceptsMouseMovedEvents]==YES){
      [moved addObject:area];
     }
     if(options&NSTrackingCursorUpdate && mouseWasInside==NO && mouseIsInside==YES && !(options&NSTrackingActiveAlways)){
      cursorIsSet=YES;
      [update addObject:area];
     }
#if 0
     if(options&NSTrackingCursorUpdate && mouseIsInside==YES)
      cursorIsSet=YES;
#endif
    } // (not) ToolTip

    [area _setMouseInside:mouseIsInside];
   }

// Exited events need to be sent before entered events
// The order of the other two is not specific at this time
   
   for(NSTrackingArea *check in exited){
    id owner=[check owner];
    
       if([check options]&NSTrackingCursorUpdate){
           [[NSCursor arrowCursor] set];
       }
       
    if([owner respondsToSelector:@selector(mouseExited:)]){
      NSEvent *event=[NSEvent enterExitEventWithType:NSMouseExited
                                            location:mousePoint
                                       modifierFlags:[NSEvent modifierFlags]
                                           timestamp:[NSDate timeIntervalSinceReferenceDate]
                                        windowNumber:[self windowNumber]
                                             context:[self graphicsContext]
                                         eventNumber:0 // NSEvent currently ignores this.
                                      trackingNumber:(NSInteger)check
                                            userData:[check userInfo]];
      [owner mouseExited:event];
     }
   }
   
   for(NSTrackingArea *check in entered){
    id owner=[check owner];
    
    if([owner respondsToSelector:@selector(mouseEntered:)]){
      NSEvent *event=[NSEvent enterExitEventWithType:NSMouseEntered
                                            location:mousePoint
                                       modifierFlags:[NSEvent modifierFlags]
                                           timestamp:[NSDate timeIntervalSinceReferenceDate]
                                        windowNumber:[self windowNumber]
                                             context:[self graphicsContext]
                                         eventNumber:0 // NSEvent currently ignores this.
                                      trackingNumber:(NSInteger)check
                                            userData:[check userInfo]];
      [owner mouseEntered:event];
     }
   }
   
   for(NSTrackingArea *check in moved){
    id owner=[check owner];
    
    if([owner respondsToSelector:@selector(mouseMoved:)]){
      NSEvent *event=[NSEvent mouseEventWithType:NSMouseMoved
                                        location:mousePoint
                                   modifierFlags:[NSEvent modifierFlags]
                                       timestamp:[NSDate timeIntervalSinceReferenceDate]
                                    windowNumber:[self windowNumber]
                                         context:[self graphicsContext]
                                     eventNumber:0 // NSEvent currently ignores this.
                                      clickCount:0
                                        pressure:0.];
      [owner mouseMoved:event];
     }
   }
   
   for(NSTrackingArea *check in update){
    id owner=[check owner];
    
    if([owner respondsToSelector:@selector(cursorUpdate:)]){
      NSEvent *event=[NSEvent enterExitEventWithType:NSCursorUpdate
                                            location:mousePoint
                                       modifierFlags:[NSEvent modifierFlags]
                                           timestamp:[NSDate timeIntervalSinceReferenceDate]
                                        windowNumber:[self windowNumber]
                                             context:[self graphicsContext]
                                         eventNumber:0 // NSEvent currently ignores this.
                                      trackingNumber:(NSInteger)check
                                            userData:[check userInfo]];
      [owner cursorUpdate:event];
     }
   }
   
   if(raiseToolTipWindow==YES){
    NSTimeInterval delay=((NSTimeInterval)[[NSUserDefaults standardUserDefaults] integerForKey:@"NSInitialToolTipDelay"])/1000.;

    if(delay<=0.)
     delay=2.;
    [[NSToolTipWindow sharedToolTipWindow] performSelector:@selector(orderFront:) withObject:nil afterDelay:delay];
   }
   
   if(!cursorIsSet){
    NSPoint check=[_contentView convertPoint:mousePoint fromView:nil];
    
    // we set the cursor to the current cursor if it is inside the content area, this will need to be changed
    // if we're drawing out own window frame 
    if(NSMouseInRect(check,[_contentView bounds],[_contentView isFlipped])){
     if([NSCursor currentCursor]==nil)
         [[NSCursor arrowCursor] set];
    else
        [[NSCursor currentCursor] set];
     cursorIsSet=YES;
    }
   }
   
   return cursorIsSet;
}
#endif // 0

-(NSUndoManager *)undoManager {    
    if ([_delegate respondsToSelector:@selector(windowWillReturnUndoManager:)])
        return [_delegate windowWillReturnUndoManager:self];
    
    // If this window is associated with a document, return the document's undo manager.
    // Apple's documentation says this is the delegate's responsibility, but that's not how it works in real life.
    if (_undoManager == nil) {
        _undoManager = [[[[self windowController] document] undoManager] retain];
    }

    //  If the delegate does not implement this method, the NSWindow creates an NSUndoManager for the window and all its views. -- seems like some duplication vs. NSDocument, but oh well..
    if (_undoManager == nil){
        _undoManager = [[NSUndoManager alloc] init];
        [_undoManager setRunLoopModes:[NSArray arrayWithObjects:NSDefaultRunLoopMode, NSModalPanelRunLoopMode, NSEventTrackingRunLoopMode,nil]];
    }

    return _undoManager;
}

-(void)undo:sender {
    [[self undoManager] undo];
}

-(void)redo:sender {
    [[self undoManager] redo];
}

-(BOOL)validateMenuItem:(NSMenuItem *)item {
    if ([item action] == @selector(undo:))
        return [[self undoManager] canUndo];
    if ([item action] == @selector(redo:))
        return [[self undoManager] canRedo];
    
    return YES;
}

-(void)_attachDrawer:(NSDrawer *)drawer {
    if (_drawers == nil)
        _drawers = [[NSMutableArray alloc] init];
    
    [_drawers addObject:drawer];
}

-(void)_detachDrawer:(NSDrawer *)drawer {
    [_drawers removeObject:drawer];
}

-(NSView *)_backgroundView {
    return _backgroundView;
}

-(void)dirtyRect:(NSRect)rect
{
}

-(void)requestMove:(NSEvent *)event {
    if(![self isMovable])
        return;
    [self postNotificationName:NSWindowWillMoveNotification];
}

-(void)requestResize:(NSEvent *)event {
}

// WindowServer wants us to do something...
-(void)processStateUpdate:(struct wsRPCWindow *)data {
    switch(data->state) {
        case NORMAL:
            if(!_isVisible)
                [self _setVisible:YES];
            if([self isMiniaturized])
                [self deminiaturize:self];
            if([self isZoomed])
                [self zoom:self];
            break;
        case MAXIMIZED:
            if(![self isZoomed])
                [self zoom:self];
            break;
        case MINIMIZED:
            if(![self isMiniaturized])
                [self miniaturize:self];
            break;
        case HIDDEN:
            if(_isVisible)
                [self _setVisible:NO];
            break;
        case CLOSED:
            [self performClose:self];
            return;
    }

    NSRect geom = NSMakeRect(data->x, data->y, data->w, data->h);

    if(_styleMask != data->style)
        [self setStyleMask:data->style];
    if(geom.size.width > 0 && geom.size.height > 0) {
        if(![self isMovable] && !NSEqualPoints(geom.origin, _frame.origin)) {
            geom.origin = _frame.origin;
            [self _updateWSStateWithGeometry:YES];
        }
        BOOL didSize = !NSEqualSizes(geom.size, _frame.size);
        if(!NSEqualPoints(geom.origin, _frame.origin) || didSize) {
            /* A pure move changes no window contents: skip the full-window
             * redisplay so dragging stays fluid. */
            [self setFrame:geom display:didSize animate:NO tellWS:NO];
            if(didSize)
                [self display];
        }
    }
}

-(void)addEntriesToDeviceDictionary:(NSDictionary *)entries {
    [_deviceDictionary addEntriesFromDictionary:entries];
}

-(BOOL)setProperty:(NSString *)property toValue:(NSString *)value {
    // FIXME: implement
    return YES;
}


-(NSPoint)transformPoint:(NSPoint)pos {
    return pos;
}

-(NSRect)transformFrame:(NSRect)frame {
    return frame;
}


/* The geometry a client sends with a state-only update is a snapshot of
 * _frame, which lags behind a WindowServer-initiated move or resize until the
 * queued processStateUpdate: runs.  Sending it would move the window back to
 * where it was before the user dragged it, so a state-only update sends a
 * zero-sized frame and the server treats that as "geometry unchanged". */
-(BOOL)_updateWSStateWithGeometry:(BOOL)withGeometry {
    /* A window that has been destroyed has no server-side record to talk to;
     * sending updates for it used to log "No matching app for
     * rpcWindowModifyState" and, worse, re-show a window that -close had
     * just removed. */
    if(_number == 0)
        return NO;
    struct wsRPCWindow data = {
        { kWSWindowModifyState, sizeof(struct wsRPCWindow) - sizeof(struct wsRPCBase) },
        _number, 0, 0, 0, 0, _styleMask, 0, {'\0'}, _level
    };
    if(withGeometry) {
        data.x = _frame.origin.x;
        data.y = _frame.origin.y;
        data.w = _frame.size.width;
        data.h = _frame.size.height;
    }
    if(_title) {
        const char *ts = [_title UTF8String];
        if(ts)
            strncpy(data.title, ts, sizeof(data.title) - 1);
    }
    if(_isMiniaturized == YES)
        data.state = MINIMIZED;
    else if(_isZoomed == YES)
        data.state = MAXIMIZED;
    else if(_isVisible == NO)
        data.state = HIDDEN;
    int len = sizeof(data);
    return _windowServerRPC(&data, len, &data, &len) == KERN_SUCCESS;
}

-(BOOL)_updateWSState {
    return [self _updateWSStateWithGeometry:NO];
}

@end

void CGNativeBorderFrameWidthsForStyle(unsigned styleMask,CGFloat *top,CGFloat *left,
                                       CGFloat *bottom,CGFloat *right);

CGRect CGInsetRectForNativeWindowBorder(CGRect frame,unsigned styleMask) {
    CGFloat top, left, bottom, right;
    CGNativeBorderFrameWidthsForStyle(styleMask, &top, &left, &bottom, &right);
    /* Both sides of each axis: the old form subtracted only right/top after
     * shifting by left/bottom, so the content rect kept (left+bottom) px of
     * window area that belongs to the border -- measured after zoom, where
     * the content view claimed 3 px of the titlebar band and the traffic
     * lights stopped hit-testing ([THEME] mouseDown never fired). */
    frame.origin.x += left;
    frame.origin.y += bottom;
    frame.size.width -= (left + right);
    frame.size.height -= (top + bottom);
    return frame;
}

CGRect CGOutsetRectForNativeWindowBorder(CGRect frame,unsigned styleMask) {
    CGFloat top, left, bottom, right;
    CGNativeBorderFrameWidthsForStyle(styleMask, &top, &left, &bottom, &right);
    frame.origin.x -= left;
    frame.origin.y -= bottom;
    frame.size.width += (left + right);
    frame.size.height += (top + bottom);
    return frame;
}

void CGNativeBorderFrameWidthsForStyle(unsigned styleMask,CGFloat *top,CGFloat *left,
                                       CGFloat *bottom,CGFloat *right)
{
    /* 0x8000 is NSFullSizeContentViewWindowMask on macOS: the content view
     * covers the titlebar band, so there is no 32px titlebar inset. */
    if(styleMask & 0x8000) {
        *top=0;
        *left=2;
        *bottom=3;
        *right=2;
        return;
    }
    switch(styleMask & 0x0FFF) {
        case NSBorderlessWindowMask:
            *top=0;
            *left=0;
            *bottom=0;
            *right=0;
            break;
        // FIXME: tool window style?
        default:
            *top=32;
            *left=2;
            *bottom=3;
            *right=2;
    }
}

