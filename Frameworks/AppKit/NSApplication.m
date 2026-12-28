/* Copyright (c) 2006-2007 Christopher J. W. Lloyd
 * Copyright (C) 2022-2024 Zoe Knox

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */

#import <Foundation/NSSocket_bsd.h>
#include <string.h>   /* strnlen, used by the document-path parser */
#import <Foundation/NSSelectInputSource.h>
#import <AppKit/NSApplication.h>
#import <AppKit/NSWindow-Private.h>
#import <AppKit/NSPanel.h>
#import <AppKit/NSMenu.h>
#import <AppKit/NSMenuItem.h>
#import <AppKit/NSEvent.h>
#import <AppKit/NSModalSessionX.h>
#import <AppKit/NSNibLoading.h>
#import <AppKit/NSScreen.h>
#import <AppKit/NSColorPanel.h>
#import <AppKit/NSDisplay.h>
#import <AppKit/NSPageLayout.h>
#import <AppKit/NSDocumentController.h>
#import <AppKit/NSImage.h>
#import <AppKit/NSImageView.h>
#import <AppKit/NSSheetContext.h>
#import <AppKit/NSSystemInfoPanel.h>
#import <AppKit/NSAlert.h>
#import <AppKit/NSWorkspace.h>
#import <AppKit/NSDockTile.h>
#import <CoreGraphics/CGWindow.h>
#import <CoreGraphics/CGEvent.h>
#import <AppKit/NSRaise.h>
#import <AppKit/NSSpellChecker.h>
#import <AppKit/NSStatusItem.h>
#import <objc/message.h>
#import <pthread.h>

#include <sys/types.h>
#include <sys/un.h>
#include <mach-o/dyld.h>
#include <sys/socket.h>
#include <stdlib.h>
#include <unistd.h>
#include <stdio.h>
#include <objc/runtime.h>
#include <fcntl.h>
/* bootstrap.h in SDK is an empty stub; declare what we need */
#include <mach/mach.h>
extern mach_port_t bootstrap_port;
extern void bootstrap_init(void);
extern kern_return_t bootstrap_look_up(mach_port_t bp, const char *service_name, mach_port_t *sp);

#import <WindowServer/message.h>
#import <WindowServer/rpc.h>

NSString * const NSModalPanelRunLoopMode=@"NSModalPanelRunLoopMode";
NSString * const NSEventTrackingRunLoopMode=@"NSEventTrackingRunLoopMode";

NSString * const NSApplicationWillFinishLaunchingNotification=@"NSApplicationWillFinishLaunchingNotification";
NSString * const NSApplicationPreferencesChangedNotification=@"NSApplicationPreferencesChangedNotification";
NSString * const NSApplicationDidFinishLaunchingNotification=@"NSApplicationDidFinishLaunchingNotification";

NSString * const NSApplicationWillBecomeActiveNotification=@"NSApplicationWillBecomeActiveNotification";
NSString * const NSApplicationDidBecomeActiveNotification=@"NSApplicationDidBecomeActiveNotification";
NSString * const NSApplicationWillResignActiveNotification=@"NSApplicationWillResignActiveNotification";
NSString * const NSApplicationDidResignActiveNotification=@"NSApplicationDidResignActiveNotification";

NSString * const NSApplicationWillUpdateNotification=@"NSApplicationWillUpdateNotification";
NSString * const NSApplicationDidUpdateNotification=@"NSApplicationDidUpdateNotification";

NSString * const NSApplicationWillHideNotification=@"NSApplicationWillHideNotification";
NSString * const NSApplicationDidHideNotification=@"NSApplicationDidHideNotification";
NSString * const NSApplicationWillUnhideNotification=@"NSApplicationWillUnhideNotification";
NSString * const NSApplicationDidUnhideNotification=@"NSApplicationDidUnhideNotification";

NSString * const NSApplicationWillTerminateNotification=@"NSApplicationWillTerminateNotification";

NSString * const NSApplicationDidChangeScreenParametersNotification=@"NSApplicationDidChangeScreenParametersNotification";

@interface NSDocumentController(forward) 
-(void)_updateRecentDocumentsMenu; 
@end 

@interface NSMenu(private)
-(NSMenu *)_menuWithName:(NSString *)name;
@end

@interface NSDockTile(private)
-initWithOwner:owner;
@end

@interface NSApplication(private)
-(NSData *)_menuArchiveForTransmission:(NSMenu *)menuCopy ceiling:(NSUInteger)ceiling;
-(void)_menuDropSubmenuAt:(int)index inMenu:(NSMenu *)menuCopy;
-(void)_menuEnumerateAndChange:(NSMenu *)menu;
@end

@implementation NSApplication

-(NSInteger)userInterfaceLayoutDirection {
   return 0; /* NSUserInterfaceLayoutDirectionLeftToRight */
}

-(void)setUserInterfaceLayoutDirection:(NSInteger)direction {
   (void)direction;
}

id NSApp=nil;
/* ravynOS: unconditional trace for GUI bring-up debugging. */

+(NSApplication *)sharedApplication {

   if(NSApp==nil){
      [[self alloc] init]; // NSApp must be nil inside init
   }

   return NSApp;
}

static const void *kPreventWindowOrderingKey = &kPreventWindowOrderingKey;
static const void *kContextHelpModeKey = &kContextHelpModeKey;
static const void *kLastOpenOrPrintReplyKey = &kLastOpenOrPrintReplyKey;

+(void)detachDrawingThread:(SEL)selector toTarget:target withObject:object {
   [NSThread detachNewThreadSelector:selector toTarget:target withObject:object];
}

-(void)_showSplashImage {
   NSImage *image=[NSImage imageNamed:@"splash"];

   if(image!=nil){
    NSSize    imageSize=[image size];
    NSWindow *splash=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,imageSize.width,imageSize.height) styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:NO];
    [splash setLevel:NSFloatingWindowLevel];
    
    NSImageView *view=[[NSImageView alloc] initWithFrame:NSMakeRect(0,0,imageSize.width,imageSize.height)];
    
    [view setImage:image];
    [splash setContentView:view];
    [view release];
    [splash setReleasedWhenClosed:YES];
    [splash center];
    [splash orderFront:nil];
    [splash display];
   }
}

-(void)_closeSplashImage {
   int i;
   
   for(i=0;i<[_windows count];i++){
    NSWindow *check=[_windows objectAtIndex:i];
    NSView   *contentView=[check contentView];
    
    if([contentView isKindOfClass:[NSImageView class]])
     if([[[(NSImageView *)contentView image] name] isEqual:@"splash"]){
      [check close];
      return;
     }
   }
}

static NSMenuItem *itemWithTag(NSMenu *root, int tag) {
    NSArray *items = [root itemArray];
    NSMenuItem *item = nil;
    for(int i = 0; i < [items count]; ++i) {
        item = [items objectAtIndex:i];
        if([item tag] == tag)
            return item;
        if([item hasSubmenu]) {
            item = itemWithTag([item submenu], tag);
            if(item)
                return item;
        }
    }
    return nil;
}

/* -- WindowServer state, performed on the main thread --------------------
 * machServiceLoop: runs on a background thread; posting Dock notifications
 * or mutating window state from there raced the main thread's drawing. */
-(void)_postWindowStateEvent:(NSDictionary *)md {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"WSWindowDidChangeState" object:nil userInfo:md];
}

-(void)_handleWindowStateUpdate:(NSData *)blob {
    if([blob length] != sizeof(struct wsRPCWindow))
        return;
    struct wsRPCWindow data;
    memcpy(&data, [blob bytes], sizeof(data));
    NSWindow *window = [self windowWithWindowNumber:data.windowID];
    if(window == nil) {
        NSLog(@"WINDOW_STATE: ID %u, not found in window list!", data.windowID);
        return;
    }
    [window processStateUpdate:&data];
}
-(void)_handleMenuForApp:(NSDictionary *)md {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"NSMenuDidUpdate" object:nil
        userInfo:md];
}

-(void)_handleAppExited:(NSDictionary *)md {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"NSApplicationDidQuit" object:nil
        userInfo:md];
}

-(void)_handleAppLaunched:(NSDictionary *)md {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"NSApplicationDidLaunch" object:nil
        userInfo:md];
}

-(void)_handleItemClicked:(NSNumber *)tagNum {
    int itemID = [tagNum intValue];
    NSMenuItem *item = itemWithTag(_mainMenu, itemID);
    if(item != nil)
        [self sendAction:[item action] to:[item target] from:item];
    else
        NSLog(@"Error: cannot find menu item with tag %d!", itemID);
}

-(void)_handleActivationState:(NSDictionary *)dict {
    int active = [[dict objectForKey:@"Active"] intValue];
    int windowID = [[dict objectForKey:@"WindowID"] intValue];
    NSString *bundleID = [dict objectForKey:@"BundleID"];
    NSNumber *pidNum = [dict objectForKey:@"PID"];
    { FILE *af = fopen("/dev/console", "w");
      if (af) { fprintf(af, "[APPACT] pid=%d active=%d winID=%d isActive=%d keyWin=%p nwins=%u\n",
            (int)getpid(), active, windowID, (int)_isActive, (void *)[self keyWindow],
            (unsigned)[_windows count]);
        fclose(af); } }

    if(active == 1 && windowID != 0) {
        NSWindow *win = [self windowWithWindowNumber:windowID];
        if(win) {
            [win _showForActivation];
            /* Being told the app is active must also register the window as
             * the key window.  Cocoa clients such as Gecko ignore keyboard
             * events while -isKeyWindow returns NO, and only -becomeKeyWindow
             * records that state; -makeKeyWindow alone just sets up the first
             * responder and leaves NSApp.keyWindow nil. */
            if([win canBecomeKeyWindow])
                [win becomeKeyWindow];
            if([win canBecomeMainWindow] && ![win isMainWindow])
                [win becomeMainWindow];
        }
    }
    if(active && !_isActive)
        [[NSNotificationCenter defaultCenter]
            postNotificationName:NSApplicationWillBecomeActiveNotification
                          object:self];
    else if(!active && _isActive)
        [[NSNotificationCenter defaultCenter]
            postNotificationName:NSApplicationWillResignActiveNotification
                          object:self];
    _isActive = active;
    [self _checkForAppActivation];

    if([[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.ravynos.SystemUIServer"]) {
        NSMutableDictionary *md = [NSMutableDictionary new];
        [md setObject:pidNum forKey:@"ProcessID"];
        [md setObject:bundleID forKey:@"BundleID"];

        [[NSNotificationCenter defaultCenter]
            postNotificationName: (_isActive ? NSApplicationDidBecomeActiveNotification
                                             : NSApplicationDidResignActiveNotification)
                          object:nil
                        userInfo:md];
    } else {
        [[NSNotificationCenter defaultCenter]
            postNotificationName: (_isActive ? NSApplicationDidBecomeActiveNotification
                                             : NSApplicationDidResignActiveNotification)
                          object:self];
    }
}


/* The system preferences changed: post the notification the Dock, the menu
 * bar and the open windows listen for. */
-(void)_preferencesChanged:(id)ignored {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:NSApplicationPreferencesChangedNotification
                      object:self];

    /* Repaint every window: titlebar chrome (Light/Dark) is drawn by
     * NSThemeFrame from the preference file, and nothing else marks those
     * regions dirty when only a preference changed. */
    unsigned i, count = [_windows count];

    for(i = 0; i < count; i++) {
        NSWindow *window = [_windows objectAtIndex:i];

        [window setViewsNeedDisplay:YES];
        [[window contentView] setNeedsDisplay:YES];
        [window displayIfNeeded];
    }
}

/* Open a list of file paths.  The delegate gets first refusal (that is the
 * macOS contract); otherwise the shared document controller opens them. */
-(void)_openFiles:(NSArray *)paths {
    [self _openFiles:paths useDelegate:YES];
}

-(void)_handleDragEvent:(NSData *)blob {
    id manager = [[NSDisplay currentDisplay] draggingManager];

    if(blob == nil || [blob length] < sizeof(struct mach_drag_event))
        return;
    if([manager respondsToSelector:@selector(handleRemoteDragEvent:)])
        [manager handleRemoteDragEvent:(const struct mach_drag_event *)[blob bytes]];
}

-(void)_openFiles:(NSArray *)paths useDelegate:(BOOL)useDelegate {
    unsigned i;

    for(i = 0; i < [paths count]; i++) {
        NSString *path = [paths objectAtIndex:i];

        if(useDelegate) {
            if([_delegate respondsToSelector:@selector(application:openFile:)]) {
                if([_delegate application:self openFile:path])
                    continue;
            }
            if([_delegate respondsToSelector:@selector(application:openFiles:)]) {
                [_delegate application:self openFiles:paths];
                return;
            }
        }
        [[NSDocumentController sharedDocumentController]
            openDocumentWithContentsOfURL:[NSURL fileURLWithPath:path]
                                  display:YES
                                    error:NULL];
    }
}

-(void)machServiceLoop:(id)object {
    //NSLog(@"starting mach service loop");
    NSTimeInterval lastClickTime = 0;
    NSTimeInterval lastRightClickTime = 0;
    unsigned clickCount = 0;
    unsigned rightClickCount = 0;
    struct timespec ts;

    while(1) {
        ReceiveMessage msg = {0};
        mach_msg_return_t result = mach_msg((mach_msg_header_t *)&msg, MACH_RCV_MSG, 0, sizeof(msg),
            _wsReplyPort, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
        if(result != MACH_MSG_SUCCESS)
            NSLog(@"mach_msg receive error 0x%x", result);
        else {
            { static int rn = 0;
              if (rn < 120) { rn++;
                FILE *rf = fopen("/dev/console", "w");
                if (rf) { fprintf(rf, "[APPRCV] id=%u code=%u len=%u\n",
                      (unsigned)msg.header.msgh_id, (unsigned)msg.code,
                      (unsigned)msg.len); fclose(rf); } } }
            switch(msg.header.msgh_id) {
                case MSG_ID_INLINE:
                    switch(msg.code) {
                        case CODE_WINDOW_STATE: {
                            if(msg.len != sizeof(struct wsRPCWindow)) {
                                NSLog(@"Incorrect data size in window state change: %d vs %d",
                                        msg.len, sizeof(struct wsRPCWindow));
                                break;
                            }
                            struct wsRPCWindow *data = (struct wsRPCWindow *)msg.data;
                            int _id = data->windowID;

                            /* This loop runs on a background thread, but
                             * everything below mutates AppKit UI (Dock item
                             * lists, window frames, drawing contexts), so it
                             * must run on the main thread.  Copy the payload
                             * first: msg is reused by the next receive. */

                            if([bundleID isEqualToString:@"com.ravynos.Dock"]) {
                                NSMutableDictionary *md = [NSMutableDictionary new];
                                [md setObject:[NSNumber numberWithInt:msg.pid] forKey:@"ProcessID"];
                                [md setObject:[NSString stringWithCString:msg.bundleID] forKey:@"BundleID"];
                                [md setObject:[NSNumber numberWithInt:_id] forKey:@"WindowID"];
                                [md setObject:[NSNumber numberWithInt:data->state] forKey:@"State"];

                                /* retained by the main-thread queue until run */
                                [self performSelectorOnMainThread:@selector(_postWindowStateEvent:)
                                       withObject:md waitUntilDone:NO];
                                [md release];

                                // We're done here if this message wasn't about Dock.
                                if(strcmp(msg.bundleID, "com.ravynos.Dock"))
                                    break;
                            }

                            NSData *blob = [[NSData alloc] initWithBytes:msg.data
                                                length:sizeof(struct wsRPCWindow)];
                            [self performSelectorOnMainThread:@selector(_handleWindowStateUpdate:)
                                   withObject:blob waitUntilDone:NO];
                            [blob release];
                            break;
                        }
                        case CODE_PREFS_CHANGED: {
                            /* The System Settings app changed a preference:
                             * tell the app so it can reload it. */
                            [self performSelectorOnMainThread:@selector(_preferencesChanged:)
                                   withObject:nil waitUntilDone:NO];
                            break;
                        }
                        case CODE_DRAG_EVENT: {
                            /* Another app is dragging over one of our windows.
                             * Hand the payload to the dragging manager on the
                             * main thread, where the view hierarchy lives. */
                            NSData *blob = [[NSData alloc] initWithBytes:msg.data
                                                length:sizeof(struct mach_drag_event)];
                            [self performSelectorOnMainThread:@selector(_handleDragEvent:)
                                   withObject:blob waitUntilDone:NO];
                            [blob release];
                            break;
                        }
                        case CODE_OPEN_DOCUMENTS: {
                            /* The WindowServer routed documents to this app.
                             * The payload is a NUL separated list of paths. */
                            NSMutableArray *paths = [NSMutableArray array];
                            unsigned off = 0;

                            /* The payload is UTF-8, so advance in bytes: -length
                             * counts characters and would desynchronise off. */
                            while(off < msg.len && msg.data[off] != 0) {
                                const char *s = (const char *)&msg.data[off];
                                size_t l = strnlen(s, (size_t)msg.len - off);
                                if(l == (size_t)msg.len - off)
                                    break;             /* no NUL inside the buffer */
                                NSString *path = [NSString stringWithUTF8String:s];
                                if(path == nil)
                                    break;
                                [paths addObject:path];
                                off += (unsigned)(l + 1);
                            }
                            if([paths count] > 0)
                                [self performSelectorOnMainThread:@selector(_openFiles:)
                                       withObject:paths waitUntilDone:NO];
                            break;
                        }
                        // and all of these should really use Quartz Event Services
                        case CODE_INPUT_EVENT: {
                            struct mach_event me;
                            if(msg.len != sizeof(me)) {
                                NSLog(@"Incorrect data size in input event: %d vs %d", msg.len, sizeof(me));
                                break;
                            }
                            memcpy(&me, msg.data, msg.len);
                            /* The kernel-side keyboard path only fills chars[0..1];
                             * the trailing bytes (and the word before x) arrive as
                             * garbage, so terminate both strings before they are
                             * handed to initWithUTF8String:. */
                            me.chars[7] = '\0';
                            me.charsIg[7] = '\0';
                            NSWindow *window = (me.windowID == 0)
                                ? [self mainWindow]
                                : [self windowWithWindowNumber:me.windowID];
                            /* The WindowServer addresses windows by the number
                             * the app minted, but a key event is aimed at the
                             * focused window regardless: falling back to the
                             * key window keeps input alive when a window (a
                             * private or replaced one) is not in the registry,
                             * instead of turning the event into a no-op. */
                            if(window == nil && (me.code == NSKeyDown || me.code == NSKeyUp)) {
                                window = [self keyWindow];
                                if(window == nil)
                                    window = [self mainWindow];
                            }
                            /* WindowServer pointer coordinates are already bottom-up
                             * Cocoa screen coordinates; subtract window frame origin
                             * to convert to window-local bottom-up coordinates. */
                            me.x -= [window frame].origin.x;
                            me.y -= [window frame].origin.y;
                            [_display setCurrentModifierFlags:me.mods];
                            switch(me.code) {
                                case NSKeyUp:
                                case NSKeyDown:
                                case NSFlagsChanged: {
                                    NSEvent *e = [NSEvent keyEventWithType:me.code
                                                  location:NSMakePoint(me.x, me.y)
                                             modifierFlags:me.mods
                                                    window:window
                                                characters:[[NSString alloc] initWithUTF8String:me.chars]
                               charactersIgnoringModifiers:[[NSString alloc] initWithUTF8String:me.charsIg]
                                                 isARepeat:me.repeat
                                                   keyCode:me.keycode];
                                    [_display postEvent:e atStart:NO];
                                    break;
                                }
                                case NSMouseMoved:
                                case NSMouseEntered:
                                case NSMouseExited: {
                                    NSEvent *e = [NSEvent mouseEventWithType:me.code
                                                        location:NSMakePoint(me.x, me.y)
                                               modifierFlags:me.mods
                                                      window:window
                                                      clickCount:0
                                                      deltaX:me.dx
                                                      deltaY:me.dy];
                                    [_display postEvent:e atStart:NO];
                                    break;
                                }
                                case NSScrollWheel: {
                                    /* me.scroll already carries the natural
                                     * scrolling preference: WSInput applies it
                                     * where the wheel notch is decoded. */
                                    NSEvent *e = [NSEvent mouseEventWithType:NSScrollWheel
                                                    location:NSMakePoint(me.x, me.y)
                                               modifierFlags:me.mods
                                                      window:window
                                                      deltaY:me.scroll];
                                    [_display postEvent:e atStart:NO];
                                    break;
                                }
                                case NSLeftMouseDown: {
                                    { static int np = 0;
                                      if(np < 40) { ++np;
                                        fprintf(stderr, "[APPPOST] pid=%d display=%p down win=%d loc=%d,%d\n",
                                                (int)getpid(), (void *)_display,
                                                (int)me.windowID, (int)me.x, (int)me.y); } }
                                    clock_gettime(CLOCK_MONOTONIC, &ts);
                                    NSTimeInterval now = ts.tv_sec + ts.tv_nsec/1000000000.0;
                                    if((now - lastClickTime) > [_display doubleClickInterval])
                                        clickCount = 1;
                                    else
                                        clickCount++;
                                    lastClickTime = now;

                                    NSEvent *e = [NSEvent mouseEventWithType:NSLeftMouseDown
                                                    location:NSMakePoint(me.x, me.y)
                                               modifierFlags:me.mods
                                                      window:window
                                                  clickCount:clickCount
                                                      deltaX:me.dx
                                                      deltaY:me.dy];
                                    [_display postEvent:e atStart:NO];
                                    break;
                                }
                                case NSLeftMouseUp: {
                                    NSEvent *e = [NSEvent mouseEventWithType:NSLeftMouseUp
                                                    location:NSMakePoint(me.x, me.y)
                                               modifierFlags:me.mods
                                                      window:window
                                                  clickCount:clickCount
                                                      deltaX:me.dx
                                                      deltaY:me.dy];
                                    [_display postEvent:e atStart:NO];
                                    break;
                                }
                                case NSLeftMouseDragged: {
                                    NSEvent *e = [NSEvent mouseEventWithType:me.code
                                                    location:NSMakePoint(me.x, me.y)
                                               modifierFlags:me.mods
                                                      window:window
                                                  clickCount:0
                                                      deltaX:me.dx
                                                      deltaY:me.dy];
                                    [_display postEvent:e atStart:NO];
                                    break;
                                }
                                case NSRightMouseDown: {
                                    clock_gettime(CLOCK_MONOTONIC, &ts);
                                    NSTimeInterval now = ts.tv_sec + ts.tv_nsec/1000000000.0;
                                    if((now - lastRightClickTime) > [_display doubleClickInterval])
                                        rightClickCount = 1;
                                    else
                                        rightClickCount++;
                                    lastRightClickTime = now;

                                    NSEvent *e = [NSEvent mouseEventWithType:NSRightMouseDown
                                                    location:NSMakePoint(me.x, me.y)
                                               modifierFlags:me.mods
                                                      window:window
                                                  clickCount:rightClickCount
                                                      deltaX:me.dx
                                                      deltaY:me.dy];
                                    [_display postEvent:e atStart:NO];
                                    break;
                                }
                                case NSRightMouseUp: {
                                    NSEvent *e = [NSEvent mouseEventWithType:NSRightMouseUp
                                                    location:NSMakePoint(me.x, me.y)
                                               modifierFlags:me.mods
                                                      window:window
                                                  clickCount:rightClickCount
                                                      deltaX:me.dx
                                                      deltaY:me.dy];
                                    [_display postEvent:e atStart:NO];
                                    break;
                                }
                                case NSRightMouseDragged:
                                case NSOtherMouseDragged: {
                                    NSEvent *e = [NSEvent mouseEventWithType:me.code
                                                    location:NSMakePoint(me.x, me.y)
                                               modifierFlags:me.mods
                                                      window:window
                                                  clickCount:0
                                                      deltaX:me.dx
                                                      deltaY:me.dy];
                                    [_display postEvent:e atStart:NO];
                                    break;
                                }
                                case NSOtherMouseDown:
                                case NSOtherMouseUp: {
                                    NSEvent *e = [NSEvent mouseEventWithType:me.code
                                                    location:NSMakePoint(me.x, me.y)
                                               modifierFlags:me.mods
                                                      window:window
                                                  clickCount:1
                                                      deltaX:me.dx
                                                      deltaY:me.dy];
                                    [_display postEvent:e atStart:NO];
                                    break;
                                }
                                default:
                                    NSLog(@"Unhandled input event type %d", me.code);
                                    break;
                            }
                            break;
                        }
                        case CODE_STATUS_ITEM_ADDED:
                        {
			    uint32_t handle;
			    if(msg.len != sizeof(handle)) {
				NSLog(@"weirdness detected! expected size %d, got %d", sizeof(handle), msg.len);
				break;
			    }
			    memcpy(&handle, msg.data, sizeof(handle));
			    NSLog(@"ZMK DEBUG: status item added with handle %u", handle);
			    break;
			}
                        case CODE_MENU_FOR_APP:
                        {
                            if([bundleID isEqualToString:@"com.ravynos.SystemUIServer"]) {
                                NSMutableData *data = [NSMutableData new];
                                [data appendBytes:msg.data length:msg.len];

                                NSObject *o = nil;
                                @try {
                                    o = [NSKeyedUnarchiver unarchiveObjectWithData:data];
                                }
                                @catch(NSException *localException) {
                                    NSLog(@"%@",localException);
                                }

                                if(o == nil || [o isKindOfClass:[NSDictionary class]] == NO) {
                                    NSLog(@"menuForApp: not a dictionary");
                                    break;
                                }
                                if([(NSDictionary *)o objectForKey:@"MainMenu"] == nil) {
                                    NSLog(@"menuForApp: missing MainMenu key");
                                    break;
                                }
                                if(![[(NSDictionary *)o objectForKey:@"MainMenu"] isKindOfClass:[NSMenu class]]) {
                                    NSLog(@"menuForApp: invalid menu class");
                                    break;
                                }

                                NSMutableDictionary *md = [NSMutableDictionary new];
                                [md setDictionary:(NSDictionary *)o];
                                [md setObject:[NSNumber numberWithInt:msg.pid] forKey:@"ProcessID"];
                                [md setObject:[NSString stringWithCString:msg.bundleID] forKey:@"BundleID"];

                                [self performSelectorOnMainThread:@selector(_handleMenuForApp:)
                                                       withObject:md
                                                    waitUntilDone:NO];
                                [o release];
                            }
                            break;
                        }
                        case CODE_APP_EXITED:
                        {
                            if([bundleID isEqualToString:@"com.ravynos.SystemUIServer"] ||
                               [bundleID isEqualToString:@"com.ravynos.Dock"]) {
                                NSMutableDictionary *md = [NSMutableDictionary new];
                                [md setObject:[NSNumber numberWithInt:msg.pid] forKey:@"ProcessID"];
                                [md setObject:[NSString stringWithCString:msg.bundleID] forKey:@"BundleID"];
                                [md setObject:[NSString stringWithCString:msg.data] forKey:@"Path"];

                                [self performSelectorOnMainThread:@selector(_handleAppExited:)
                                                       withObject:md
                                                    waitUntilDone:NO];
                            }
                            break;
                        }
                        case CODE_APP_LAUNCHED:
                        {
                            if([bundleID isEqualToString:@"com.ravynos.Dock"]) {
                                NSMutableDictionary *md = [NSMutableDictionary new];
                                [md setObject:[NSNumber numberWithInt:msg.pid] forKey:@"ProcessID"];
                                [md setObject:[NSString stringWithCString:msg.bundleID] forKey:@"BundleID"];
                                [md setObject:[NSString stringWithCString:msg.data] forKey:@"Path"];

                                [self performSelectorOnMainThread:@selector(_handleAppLaunched:)
                                                       withObject:md
                                                    waitUntilDone:NO];
                            }
                            break;
                        }
                        case CODE_ITEM_CLICKED:
                        {
                            int itemID;
                            if(msg.len != sizeof(itemID)) {
                                NSLog(@"weirdness detected! expected size %d, got %d", sizeof(itemID), msg.len);
                                break;
                            }
                            memcpy(&itemID, msg.data, sizeof(itemID));
                            [self performSelectorOnMainThread:@selector(_handleItemClicked:)
                                                   withObject:[NSNumber numberWithInt:itemID]
                                                waitUntilDone:NO];
                            break;
                        }
                        case CODE_ACTIVATION_STATE:
                        {
                            struct mach_activation_data data;
                            if(msg.len != sizeof(data)) {
                                NSLog(@"weirdness detected! expected size %d, got %d", sizeof(data), msg.len);
                                break;
                            }
                            memcpy(&data, msg.data, sizeof(data));
                            NSDictionary *info = [NSDictionary dictionaryWithObjectsAndKeys:
                                [NSNumber numberWithInt:data.active], @"Active",
                                [NSNumber numberWithInt:data.windowID], @"WindowID",
                                [NSNumber numberWithInt:msg.pid], @"PID",
                                [NSString stringWithCString:msg.bundleID], @"BundleID",
                                nil];
                            [self performSelectorOnMainThread:@selector(_handleActivationState:)
                                                   withObject:info
                                                waitUntilDone:NO];
                            break;
                        }
                        case CODE_APP_HIDE:
                        {
                            [self performSelectorOnMainThread:@selector(hide:)
                                                   withObject:nil
                                                waitUntilDone:NO];
                            break;
                        }
                        default:
                            NSLog(@"Unknown message code %u from WS", msg.code);

                    }
                    break;
            }
            // we received _something_ so wake the main event loop in case we posted
            if([self _wakeUp] < 0)
                NSLog(@"Error waking runloop - write: %s", strerror(errno));
        }
    }
}

-(int)_drainPipe {
    char junk[64];
    int total = 0;
    ssize_t n;
    while((n = read(_machEventPipe[0], junk, sizeof(junk))) > 0)
        total += (int)n;
    return total;
}

-(int)_wakeUp {
    return(write(_machEventPipe[1], "\n", 2));
}

/* Read end of the mach event pipe: the display waits on this directly, since
 * the NSRunLoop pipe wake-up is unreliable on ravynOS. */
-(int)machEventPipeReadFd {
    return _machEventPipe[0];
}

-init {
    if(NSApp)
        NSAssert(!NSApp, @"NSApplication is a singleton");
    NSApp=[self retain];

    if(pipe(_machEventPipe) != 0) {
        NSLog(@"pipe: %s", strerror(errno));
        exit(-1);
    }
    fcntl(_machEventPipe[0], F_SETFL, O_NONBLOCK);
    fcntl(_machEventPipe[1], F_SETFL, O_NONBLOCK);
    _inputSource = [[NSSelectInputSource socketInputSourceWithSocket:
            [[NSSocket_bsd socketWithDescriptor:_machEventPipe[0]] retain]] retain];
    [_inputSource setSelectEventMask:NSSelectReadEvent];

    //[NSRunLoop mainRunLoop];
    [NSRunLoop currentRunLoop];

    /* ravynOS: create the display singleton before starting the service
     * thread.  NSDisplay/NSThreadSharedInstance take the process-wide thread
     * registry lock; doing this while the new machServiceLoop thread is also
     * in Foundation's thread setup deadlocked Terminal's launch (measured:
     * a newly forked app stopped after "RL-done" and never reached its
     * bundle-ID trace). */
   _display=[[NSDisplay currentDisplay] retain];

   _windows=[[NSMutableArray new] retain];
   _mainMenu=nil;

    // Create a port with send/receive rights that communicates with WindowServer
    mach_port_t task = mach_task_self();
    if(mach_port_allocate(task, MACH_PORT_RIGHT_RECEIVE, &_wsReplyPort) != KERN_SUCCESS ||
        mach_port_insert_right(task, _wsReplyPort, _wsReplyPort, MACH_MSG_TYPE_MAKE_SEND) != KERN_SUCCESS) {
        NSLog(@"Failed to allocate mach_port _wsReplyPort");
        exit(1);
    }
    [NSThread detachNewThreadSelector:@selector(machServiceLoop:) toTarget:self withObject:nil];

   _wsSvcPort = MACH_PORT_NULL;

   /* ravynOS: derive the bundle ID from the executable path (avoids
    * [NSBundle mainBundle], which stalls under TCG).  WindowServer,
    * the Dock and the menu bar all key on this ID, so a hardcoded list
    * of four apps made every other app register as "unix.<pid>". */
   { char exePath[512];
     uint32_t exeBufSize = sizeof(exePath);
     NSString *exeName = nil;
     if(_NSGetExecutablePath(exePath, &exeBufSize) == 0) {
         const char *slash = strrchr(exePath, '/');
         exeName = [NSString stringWithUTF8String:slash ? slash+1 : exePath];

         /* Walk up to the enclosing .app and read its Info.plist. */
         {
             NSString *path = [NSString stringWithUTF8String:exePath];
             NSString *component = path;
             int depth;

             for(depth = 0; depth < 6 && component != nil; depth++) {
                 if([[component pathExtension] isEqualToString:@"app"]) {
                     NSBundle *bundle = [NSBundle bundleWithPath:component];
                     NSString *identifier = [bundle objectForInfoDictionaryKey:@"CFBundleIdentifier"];

                     if(identifier != nil && [identifier length] > 0)
                         bundleID = identifier;
                     break;
                 }
                 component = [component stringByDeletingLastPathComponent];
                 if([component isEqualToString:@"/"] || [component length] == 0)
                     break;
             }
         }
     }
     if(bundleID == nil || [bundleID length] == 0) {
         if([exeName isEqualToString:@"Filer"])
             bundleID = @"com.ravynos.Filer";
         else if([exeName isEqualToString:@"Dock"])
             bundleID = @"com.ravynos.Dock";
         else if([exeName isEqualToString:@"SystemUIServer"])
             bundleID = @"com.ravynos.SystemUIServer";
         else if([exeName isEqualToString:@"Terminal"])
             bundleID = @"com.ravynos.Terminal";
         else
             bundleID = [NSString stringWithFormat:@"unix.%u", getpid()];
     }
     char btrace[160];
     int bn = snprintf(btrace, sizeof(btrace), "[AppKit] exe=%s bundleID=%s\n",
         exeName ? [exeName UTF8String] : "(nil)",
         bundleID ? [bundleID UTF8String] : "(nil)");
     if (bn > 0) write(2, btrace, bn);
   }
   if(!([bundleID isEqualToString:@"com.ravynos.WindowServer"])) {
        /* Every GUI app must resolve the launchd bootstrap port before it can
         * look up the WindowServer service.  The shell apps do that in main()
         * with bootstrap_init(); a freshly launched bundle (System Preferences,
         * Install ravynOS) does not, and then bootstrap_port is 0 and every
         * bootstrap_look_up fails with 0x10000003 -- the app connects to
         * nothing and no window of it ever appears.  Do it here instead so any
         * app works without per-app boilerplate. */
        if(bootstrap_port == MACH_PORT_NULL)
            bootstrap_init();
        kern_return_t bpkr = bootstrap_look_up(bootstrap_port, WINDOWSERVER_SVC_NAME, &_wsSvcPort);
        if(bpkr != KERN_SUCCESS) {
            char ebuf[160];
            int en = snprintf(ebuf, sizeof(ebuf), "[AppKit] Failed to locate WindowServer service: bp=%u kr=0x%x\n",
                (unsigned)bootstrap_port, (unsigned)bpkr);
            if (en > 0) write(2, ebuf, (size_t)en);
            return nil;
        }
        write(2, "[AppKit] WindowServer service located\n", 38);

        // register this app with WindowServer so we get events
        PortMessage msg = {0};
        msg.header.msgh_remote_port = _wsSvcPort;
        msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, MACH_MSGH_BITS_COMPLEX);
        msg.header.msgh_id = MSG_ID_PORT;
        msg.header.msgh_size = sizeof(msg);
        msg.msgh_descriptor_count = 1;
        msg.descriptor.type = MACH_MSG_PORT_DESCRIPTOR;
        msg.descriptor.name = _wsReplyPort;
        msg.descriptor.disposition = MACH_MSG_TYPE_MAKE_SEND;
        msg.pid = getpid();
        strncpy(msg.bundleID, [bundleID cString], sizeof(msg.bundleID));

        int ret = 0;
        if((ret = mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT, sizeof(msg), 0, MACH_PORT_NULL,
            2000 /* ms timeout */, MACH_PORT_NULL)) != MACH_MSG_SUCCESS) {
            char errbuf[64];
            int n = snprintf(errbuf, sizeof(errbuf), "[AppKit] Failed to register with WS: 0x%x\n", ret);
            write(2, errbuf, n);
        } else {
            write(2, "[AppKit] registered with WS OK\n", 32);
        }
   }

   _dockTile=[[NSDockTile alloc] initWithOwner:self];
   _modalStack=[NSMutableArray new];
    
   _lock=NSZoneMalloc(NULL,sizeof(pthread_mutex_t));

   pthread_mutex_init(_lock,NULL);
   
   // We can't display the splash until WindowServer gives us a real display to use. This will
   // come as a mach msg processed by the service loop. Keep polling display until it is ready
   // FIXME: need a timeout here?
    write(2, "[AppKit] checking if display isReady\n", 38);
    int wait_loops = 0;
    while([_display isReady] == NO) {
        usleep(10000);
        wait_loops++;
        if(wait_loops == 100) {
            write(2, "[AppKit] still waiting for display (1s)...\n", 43);
            wait_loops = 0;
        }
    }
    write(2, "[AppKit] display isReady OK!\n", 29);
    /* ravynOS: skip _showSplashImage on TCG -- avoids scanning registered image
     * rep classes and searching bundle resources for non-existent splash. */
    // [self _showSplashImage];
   
   return NSApp;
}

-(NSSelectInputSource *)inputSource {
    return _inputSource;
}

// private internal method (also used by Dock)
-(mach_port_t)_wsServicePort {
    return _wsSvcPort;
}

-(void)dealloc {
    mach_port_deallocate(mach_task_self(),_wsReplyPort);
    [super dealloc];
}

-(NSGraphicsContext *)context {
   NSGraphicsContext *ctx = [NSGraphicsContext currentContext];
   if(ctx != nil)
      return ctx;
   return [_keyWindow graphicsContext];
}

-delegate {
   return _delegate;
}

-(NSArray *)windows {
   return _windows;
}

-(NSWindow *)windowWithWindowNumber:(NSInteger)number {
   int i,count=[_windows count];
   
   for(i=0;i<count;i++){
    NSWindow *check=[_windows objectAtIndex:i];

    if((uint32_t)[check windowNumber]==(uint32_t)number)
     return check;
   }
   
   return nil;
}

-(NSMenu *)mainMenu {
   return _mainMenu;
}

-(NSMenu *)menu {
  return [self mainMenu];
}

-(NSMenu *)windowsMenu {
   if(_windowsMenu==nil) {
    _windowsMenu=[[NSApp mainMenu] _menuWithName:@"_NSWindowsMenu"];
    if (_windowsMenu && ![[[_windowsMenu itemArray] lastObject] isSeparatorItem])
     [_windowsMenu addItem:[NSMenuItem separatorItem]];
   }

   return _windowsMenu;
}

-(NSWindow *)mainWindow {
   return _mainWindow;
}

-(void)_setMainWindow:(NSWindow *)window {
   _mainWindow=window;
}

-(NSWindow *)keyWindow {
   return _keyWindow;
}

-(void)_setKeyWindow:(NSWindow *)window {
   _keyWindow=window;
}

-(NSImage *)applicationIconImage {
   return _applicationIconImage;
}

-(BOOL)isActiveExcludingWindow:(NSWindow *)exclude {
   int count=[_windows count];

   while(--count>=0){
    NSWindow *check=[_windows objectAtIndex:count];

    if(check==exclude)
     continue;
     
    if([check _isActive])
     return YES;
   }

   return _isActive;
}

-(BOOL)isActive {
   return [self isActiveExcludingWindow:nil];
}

-(BOOL)isHidden {
	return _isHidden;
}

static BOOL sFullKeyboardAccessEnabled = NO;

-(BOOL)isFullKeyboardAccessEnabled {
   return sFullKeyboardAccessEnabled;
}

-(void)setFullKeyboardAccessEnabled:(BOOL)flag {
   sFullKeyboardAccessEnabled = flag;
}

-(BOOL)isRunning {
   return _isRunning;
}

-(NSWindow *)makeWindowsPerform:(SEL)selector inOrder:(BOOL)inOrder {
   if(selector == NULL)
      return nil;

   NSArray *windows = inOrder ? [self orderedWindows] : [NSArray arrayWithArray:_windows];
   for(NSWindow *window in windows) {
      if([window respondsToSelector:selector]) {
         NSMethodSignature *sig = [window methodSignatureForSelector:selector];
         if(sig != nil && [sig numberOfArguments] == 2) {
            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
            [inv setTarget:window];
            [inv setSelector:selector];
            [inv invoke];
            if([sig methodReturnLength] == sizeof(id)) {
               id retVal = nil;
               [inv getReturnValue:&retVal];
               if(retVal != nil)
                  return window;
            } else if([sig methodReturnLength] > 0) {
               unsigned long long retVal = 0;
               [inv getReturnValue:&retVal];
               if(retVal != 0)
                  return window;
            }
         }
      }
   }
   return nil;
}

-(void)miniaturizeAll:sender {
   int count=[_windows count];
   
   while(--count>=0)
    [[_windows objectAtIndex:count] miniaturize:sender];
}

-(NSArray *)orderedDocuments {
   NSMutableArray *result=[NSMutableArray array];
   NSArray        *orderedWindows=[self orderedWindows];
   
   for(NSWindow *checkWindow in orderedWindows){
    NSDocument *checkDocument=[[checkWindow windowController] document];
    
    if(checkDocument!=nil)
     [result addObject:checkDocument];
   }
   
   return result;
}

-(NSArray *)orderedWindows {
  extern NSArray *CGSOrderedWindowNumbers();
  
  NSMutableArray *result=[NSMutableArray array];
  NSArray *numbers=CGSOrderedWindowNumbers();
  
  for(NSNumber *number in numbers){
   NSWindow *window=[self windowWithWindowNumber:[number integerValue]];
   
   if(window!=nil && ![window isKindOfClass:[NSPanel class]])
    [result addObject:window];
  }
  
  return result;
}

NSArray *CGSOrderedWindowNumbers() {
  NSArray *windows=[NSApp windows];
  NSMutableArray *result=[NSMutableArray array];
  for(NSWindow *window in windows)
   [result addObject:[NSNumber numberWithInt:[window windowNumber]]];
  return result;
}

-(void)preventWindowOrdering {
   objc_setAssociatedObject(self, kPreventWindowOrderingKey, [NSNumber numberWithBool:YES], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

-(void)unregisterDelegate {
    if([_delegate respondsToSelector:@selector(applicationWillFinishLaunching:)]){
        [[NSNotificationCenter defaultCenter] removeObserver:_delegate
                                                     name:NSApplicationWillFinishLaunchingNotification object:self];
    }
    if([_delegate respondsToSelector:@selector(applicationDidFinishLaunching:)]){
        [[NSNotificationCenter defaultCenter] removeObserver:_delegate
                                                     name:NSApplicationDidFinishLaunchingNotification object:self];
    }
    if([_delegate respondsToSelector:@selector(applicationDidBecomeActive:)]){
        [[NSNotificationCenter defaultCenter] removeObserver:_delegate
                                                     name: NSApplicationDidBecomeActiveNotification object:self];
    }
    if([_delegate respondsToSelector:@selector(applicationWillTerminate:)]){
        [[NSNotificationCenter defaultCenter] removeObserver:_delegate
                                                     name: NSApplicationWillTerminateNotification object:self];
    }
}

-(void)registerDelegate {
    if([_delegate respondsToSelector:@selector(applicationWillFinishLaunching:)]){
     [[NSNotificationCenter defaultCenter] addObserver:_delegate
       selector:@selector(applicationWillFinishLaunching:)
        name:NSApplicationWillFinishLaunchingNotification object:self];
    }
    if([_delegate respondsToSelector:@selector(applicationDidFinishLaunching:)]){
     [[NSNotificationCenter defaultCenter] addObserver:_delegate
       selector:@selector(applicationDidFinishLaunching:)
        name:NSApplicationDidFinishLaunchingNotification object:self];
    }
    if([_delegate respondsToSelector:@selector(applicationDidBecomeActive:)]){
     [[NSNotificationCenter defaultCenter] addObserver:_delegate
       selector:@selector(applicationDidBecomeActive:)
        name: NSApplicationDidBecomeActiveNotification object:self];
    }
   if([_delegate respondsToSelector:@selector(applicationWillTerminate:)]){
      [[NSNotificationCenter defaultCenter] addObserver:_delegate
                                               selector:@selector(applicationWillTerminate:)
                                                   name: NSApplicationWillTerminateNotification object:self];
   }
   
}

-(void)setDelegate:delegate {
    if (delegate != _delegate) {
        [self unregisterDelegate];
        _delegate=delegate;
        [self registerDelegate];
    }
}

static int _tagAllMenus(NSMenu *menu, int tag) {
    NSArray *items = [menu itemArray];
    for(int i = 0; i < [items count]; ++i) {
        NSMenuItem *item = [items objectAtIndex:i];
        [item setTag:tag++];
        if([item hasSubmenu])
            tag = _tagAllMenus([item submenu], tag);
    }

    return tag;
}

-(void)setMainMenu:(NSMenu *)menu {
   int i,count=[_windows count];

   [_mainMenu autorelease];
   _mainMenu=[menu retain];

   /* Ensure we have an application menu.  The test is structural: on macOS
    * the app menu is simply the first item of the main menu, and Cocoa apps
    * (Firefox, Terminal) build it themselves with their own internal name.
    * Looking only for the name "NSAppleMenu" prepended a second app-named
    * menu to those apps, so the menu bar showed the app name twice. */
   NSMenuItem *firstMenu = ([_mainMenu numberOfItems] > 0) ? [_mainMenu itemAtIndex:0] : nil;
   if([_mainMenu _menuWithName:@"NSAppleMenu"] == nil &&
      (firstMenu == nil || [firstMenu submenu] == nil)) {
     NSString *appName = [[NSProcessInfo processInfo] processName];
     NSMenuItem *appleMenuItem = [[NSMenuItem new] retain];
     [appleMenuItem setTitle:appName];
     NSMenu *appleMenu = [[[NSMenu alloc] initApplicationMenu:appName] retain];
     [appleMenuItem setSubmenu:appleMenu];
     [_mainMenu insertItem:appleMenuItem atIndex:0];
   }

   for(i=0;i<count;i++){
    NSWindow *window=[_windows objectAtIndex:i];

    if(![window isKindOfClass:[NSPanel class]])
     [window setMenu:_mainMenu];
   }

    [self sendMenusToWindowServer];
}

/* Make a copy of the menus with nil delegates and targets before
 * sending the menu tree to WindowServer. Otherwise it may reject
 * the menus because of unknown classes.
 * This function is recursive.
 */

-(void)_menuEnumerateAndChange:(NSMenu *)menu {
    NSArray *items = [menu itemArray];
    [menu setDelegate:nil];
    for(int i = 0; i < [items count]; ++i) {
        NSMenuItem *item = [[items objectAtIndex:i] copy];
        [item setTarget:nil];
        /* SystemUIServer only renders menu titles and key equivalents in the
         * menu bar. Stripping item images keeps the archived menu under the
         * 128 KiB inline Mach message limit (Firefox's third menu update had
         * TIFF-encoded icons that overflowed 131072 bytes and truncated the
         * XML plist mid-document). */
        [item setImage:nil];
        [menu removeItemAtIndex:i];
        [menu insertItem:item atIndex:i];
        [item release];
        if([item hasSubmenu])
            [self _menuEnumerateAndChange:[item submenu]];
    }
}

/* The archived menu must fit the inline Mach message payload.  Stripping
 * images and delegates in _menuEnumerateAndChange covers the common case,
 * but a deep menu tree -- Firefox's menulist carries dozens of submenus
 * whose own items still carry their TIFF icons -- has overflowed 131072
 * bytes before: the old code clamped with MIN() and WindowServer received
 * a plist truncated mid-document, which SystemUIServer then rejected with
 * an NSParseError.  Never transmit a partial buffer: archive, measure,
 * and if over the ceiling drop whole top-level submenus (the heaviest
 * first) until it fits; if even the bare titles do not fit, send nothing.
 * The caller's Message instance provides the ceiling via sizeof(msg.data)
 * so the helper never depends on the struct layout being default-
 * constructible. */
-(NSData *)_menuArchiveForTransmission:(NSMenu *)menuCopy ceiling:(NSUInteger)ceiling {
    NSDictionary *dict = [NSDictionary
        dictionaryWithObjects:@[menuCopy]
        forKeys:@[@"MainMenu"]];
    NSData *d = [NSKeyedArchiver archivedDataWithRootObject:dict];
    if([d length] > ceiling) {
        return nil;
    }
    return d;
}

static BOOL _menuDropDeepestNestedSubmenu(NSMenu *menu, int depth) {
    NSArray *items = [menu itemArray];
    for(int i = 0; i < (int)[items count]; i++) {
        NSMenuItem *item = [items objectAtIndex:i];
        if([item hasSubmenu]) {
            if(depth >= 1) {
                [item setSubmenu:nil];
                return YES;
            }
            if(_menuDropDeepestNestedSubmenu([item submenu], depth + 1))
                return YES;
        }
    }
    return NO;
}

-(void)_menuDropSubmenuAt:(int)index inMenu:(NSMenu *)menuCopy {
    NSMenuItem *item = [menuCopy itemAtIndex:index];
    if(item == nil)
        return;
    /* Prune the branch: drop its submenu, then re-apply the strip pass so
     * this item's own image and the items of every remaining submenu lose
     * their delegates/targets again. */
    [item setSubmenu:nil];
    [self _menuEnumerateAndChange:menuCopy];
}

-(void)sendMenusToWindowServer {
    if(_mainMenu == nil)
        return;

    _tagAllMenus(_mainMenu, 1);
    NSMenu *menuCopy = [_mainMenu copy];
    [self _menuEnumerateAndChange:menuCopy];

    /* Shrink loop: try as-is; on overflow drop the largest remaining
     * top-level submenu and retry.  Measuring each candidate costs one
     * archive pass per dropped branch, which is fine at menu-update rates
     * (a handful of sends per app lifetime). */
    /* The inline Mach message's fixed-size payload is the ceiling; measure
     * it from a zeroed Message so the check follows the struct definition
     * without hardcoding 131072. */
    Message probe = {0};
    NSUInteger menuCeiling = sizeof(probe.data);
    NSData *d = [self _menuArchiveForTransmission:menuCopy ceiling:menuCeiling];
    /* First strip nested (depth >= 2) submenus one by one so all top-level
     * menus keep their primary dropdown items. Only if that still exceeds
     * menuCeiling do we fall back to dropping whole top-level branches. */
    while(d == nil && _menuDropDeepestNestedSubmenu(menuCopy, 0)) {
        d = [self _menuArchiveForTransmission:menuCopy ceiling:menuCeiling];
    }
    while(d == nil) {
        /* Largest branch first: pick the top-level submenu with the most
         * items and drop it. */
        int heaviest = -1, heaviestCount = 0;
        NSArray *items = [menuCopy itemArray];
        for(int i = 0; i < (int)[items count]; i++) {
            NSMenuItem *item = [menuCopy itemAtIndex:i];
            if([item hasSubmenu]) {
                NSMenu *sub = [item submenu];
                NSArray *subItems = (sub != nil) ? [sub itemArray] : nil;
                int n = (subItems != nil) ? (int)[subItems count] : 0;
                if(n > heaviestCount) {
                    heaviestCount = n;
                    heaviest = i;
                }
            }
        }
        if(heaviest < 0)
            break;   /* nothing left to prune: cannot fit */
        [self _menuDropSubmenuAt:heaviest inMenu:menuCopy];
        d = [self _menuArchiveForTransmission:menuCopy ceiling:menuCeiling];
    }
    if(d == nil) {
        NSLog(@"Menus too large to transmit even stripped; sending none");
        [menuCopy release];
        return;
    }

    Message msg = {0};
    msg.header.msgh_remote_port = _wsSvcPort;
    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    msg.header.msgh_id = MSG_ID_INLINE;
    msg.header.msgh_size = sizeof(msg);
    msg.code = CODE_MENU_FOR_APP;
    msg.pid = getpid();
    strncpy(msg.bundleID, [bundleID UTF8String], sizeof(msg.bundleID));
    int len = (int)[d length];
    memcpy(msg.data, [d bytes], len);
    msg.len = len;

    if(mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT, sizeof(msg), 0, MACH_PORT_NULL,
            1000 /* ms timeout */, MACH_PORT_NULL) != MACH_MSG_SUCCESS)
        NSLog(@"Failed to send menus to WS");

    [menuCopy release];
}

/* Ask WindowServer to launch a bundle.  Clients cannot exec a GUI app
 * themselves: the child needs the launchd context that only WindowServer's own
 * children inherit, so the actual fork/exec happens on the server side (see
 * CODE_OPEN_BUNDLE in CoreServices/WindowServer/WindowServer.m). */
-(BOOL)openBundlePath:(NSString *)path {
    if(path == nil || _wsSvcPort == MACH_PORT_NULL)
        return NO;

    Message msg = {0};
    msg.header.msgh_remote_port = _wsSvcPort;
    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    msg.header.msgh_id = MSG_ID_INLINE;
    msg.header.msgh_size = sizeof(msg);
    msg.code = CODE_OPEN_BUNDLE;
    msg.pid = getpid();

    const char *p = [path UTF8String];
    size_t len = p ? strlen(p) + 1 : 0;
    if(len > sizeof(msg.data))
        len = sizeof(msg.data);
    if(len) {
        memcpy(msg.data, p, len);
        msg.len = (unsigned int)len;
    }

    return mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
        sizeof(msg), 0, MACH_PORT_NULL,
        1000 /* ms timeout */, MACH_PORT_NULL) == MACH_MSG_SUCCESS;
}

- (void)addRecentItem:(NSURL *)url {
    Message msg = {0};
    msg.header.msgh_remote_port = _wsSvcPort;
    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    msg.header.msgh_id = MSG_ID_INLINE;
    msg.header.msgh_size = sizeof(msg);
    msg.code = CODE_ADD_RECENT_ITEM;
    strncpy(msg.data, [[url absoluteString] UTF8String], sizeof(msg.data));
    msg.len = strlen(msg.data);

    if(mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
        sizeof(msg), 0, MACH_PORT_NULL,
        1000 /* ms timeout */, MACH_PORT_NULL) != MACH_MSG_SUCCESS)
        NSLog(@"Failed to send recent item to WS");
}

- (void)_addStatusItem:(NSStatusItem *)item {
    Message msg = {0};
    msg.header.msgh_remote_port = _wsSvcPort;
    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    msg.header.msgh_id = MSG_ID_INLINE;
    msg.header.msgh_size = sizeof(msg);
    msg.code = CODE_ADD_STATUS_ITEM;

    NSNumber *pid = [NSNumber numberWithUnsignedInt:getpid()];
    NSDictionary *dict = [NSDictionary
        dictionaryWithObjects:@[item,pid]
        forKeys:@[@"StatusItem",@"ProcessID"]];
    NSData *d = [NSKeyedArchiver archivedDataWithRootObject:dict];
    NSObject *o = nil;
    @try {
	o = [NSKeyedUnarchiver unarchiveObjectWithData:d];
    }
    @catch(NSException *localException) {
	NSLog(@"%@",localException);
    }

    if([d length] > sizeof(msg.data)) {
	NSLog(@"Failed to send NSStatusItem to WS: overflow");
	return;
    }

    memcpy(msg.data, [d bytes], [d length]);
    msg.len = [d length];
    [d release];
    [dict release];

    if(mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
        sizeof(msg), 0, MACH_PORT_NULL,
        2000 /* ms timeout */, MACH_PORT_NULL) != MACH_MSG_SUCCESS)
        NSLog(@"Failed to send NSStatusItem to WS");
}

-(void)setMenu:(NSMenu *)menu {
   [self setMainMenu:menu];
}

-(void)setApplicationIconImage:(NSImage *)image {
   image=[image retain];
   [_applicationIconImage release];
   _applicationIconImage=image;
   
	[image setName: @"NSApplicationIcon"];
}

-(void)setWindowsMenu:(NSMenu *)menu {
   [_windowsMenu autorelease];
   _windowsMenu=[menu retain];
    [self sendMenusToWindowServer];
}


-(void)addWindowsItem:(NSWindow *)window title:(NSString *)title filename:(BOOL)isFilename {
    NSMenuItem *item;
    
    if ([[self windowsMenu] indexOfItemWithTarget:window andAction:@selector(makeKeyAndOrderFront:)] != -1)
        return;

    if (isFilename)
        title = [NSString stringWithFormat:@"%@  --  %@", [title lastPathComponent],[title stringByDeletingLastPathComponent]];

    item = [[[NSMenuItem alloc] initWithTitle:title action:@selector(makeKeyAndOrderFront:) keyEquivalent:@""] autorelease];
    [item setTarget:window];

    [[self windowsMenu] addItem:item];
    [self sendMenusToWindowServer];
}

-(void)changeWindowsItem:(NSWindow *)window title:(NSString *)title filename:(BOOL)isFilename {

 	if ([title length] == 0) {
    // Windows with no name aren't in the Windows menu
		[self removeWindowsItem:window];
	} else {
		int itemIndex = [[self windowsMenu] indexOfItemWithTarget:window andAction:@selector(makeKeyAndOrderFront:)];
		
		if (itemIndex != -1) {
			NSMenuItem *item = [[self windowsMenu] itemAtIndex:itemIndex];
			
			if (isFilename)
				title = [NSString stringWithFormat:@"%@  --  %@",[title lastPathComponent], [title stringByDeletingLastPathComponent]];
			
			[item setTitle:title];
			[[self windowsMenu] itemChanged:item];
		} 
		else
			[self addWindowsItem:window title:title filename:isFilename];
	}
    [self sendMenusToWindowServer];
}

-(void)removeWindowsItem:(NSWindow *)window {
    int itemIndex = [[self windowsMenu] indexOfItemWithTarget:window andAction:@selector(makeKeyAndOrderFront:)];
    
    if (itemIndex != -1) {
        [[self windowsMenu] removeItemAtIndex:itemIndex];

        if ([[[[self windowsMenu] itemArray] lastObject] isSeparatorItem]){
            [[self windowsMenu] removeItem:[[[self windowsMenu] itemArray] lastObject]];
          }
    }
    [self sendMenusToWindowServer];
}

-(void)updateWindowsItem:(NSWindow *)window {
   NSMenu *menu=[self windowsMenu];
   int     itemIndex=[[self windowsMenu] indexOfItemWithTarget:window andAction:@selector(makeKeyAndOrderFront:)];
   
   if(itemIndex!=-1){
    NSMenuItem *item=[menu itemAtIndex:itemIndex];
    
   }
    [self sendMenusToWindowServer];
}

-(BOOL)openFiles
{
   BOOL opened = NO;
   id nsOpen = [[NSUserDefaults standardUserDefaults] objectForKey:@"NSOpen"];
   NSArray *openFiles = nil;

   if ([nsOpen isKindOfClass:[NSString class]] && [nsOpen length]) {
      openFiles = [NSArray arrayWithObject:nsOpen];
   } else if ([nsOpen isKindOfClass:[NSArray class]]) {
      openFiles = nsOpen;
   }
   if ([openFiles count] > 0) {
      if ([openFiles count] == 1 && [_delegate respondsToSelector: @selector(application:openFile:)]) {

         if([_delegate application: self openFile: [openFiles lastObject]]) {
            opened = YES;
         }
      } else {
         if ([_delegate respondsToSelector: @selector(application:openFiles:)]) {
            [_delegate application: self openFiles: openFiles];
            opened = YES;

         } else if ([_delegate respondsToSelector: @selector(application:openFile:)]) {
            for (NSString *aFile in openFiles) {
               opened |= [_delegate application: self openFile: aFile];
            }
         }
      }
      /* The delegate did not take the files: the document controller opens
       * them, so an app without an openFile: delegate still works. */
      if (!opened)
         [self _openFiles:openFiles useDelegate:NO];
   }
   [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"NSOpen"];
   return opened;
}

-(void)finishLaunching {
   /* Launch happens once.  Measured on the Dock: applicationWillFinishLaunching:
    * ran twice, so the Dock built two desktop windows -- and the second one, a
    * 1920x1080 window, sat in front of every application until its level was
    * fixed up, swallowing clicks.  Guarding here (rather than only in -run)
    * makes every entry point idempotent. */
   static BOOL finished = NO;
   if(finished)
       return;
   finished = YES;

   NSAutoreleasePool *pool=[NSAutoreleasePool new];
   BOOL               needsUntitled=YES;

   /* The delegate is invoked by this notification, not beside it:
    * -setDelegate: registers the delegate as an observer of exactly this name
    * (-registerDelegate), so posting it here *and* calling the delegate
    * directly ran -applicationWillFinishLaunching: twice.  Measured on the
    * Dock, that built two desktop windows and a second poll timer. */
   [[NSNotificationCenter defaultCenter] postNotificationName: NSApplicationWillFinishLaunchingNotification object:self];

   write(2,"[NSApp] finishLaunching: willFinish posted\n",43);
	// Load the application icon if we have one
	NSString* iconName = [[[NSBundle mainBundle] infoDictionary]
						  objectForKey:@"CFBundleIconFile"];
	if (iconName) {
		iconName = [iconName stringByAppendingPathExtension: @"icns"];
		NSImage* image = [NSImage imageNamed: iconName];
		[self setApplicationIconImage: image];
	}

    /* If there are no menus loaded (e.g. we have no nib), make sure we at least have
     * the application menu
     */
    if([self mainMenu] == nil)
        [self setMenu:[NSMenu new]];
	
   write(2,"[NSApp] finishLaunching: menu ok\n",33);
// Give us a first event
   [NSTimer scheduledTimerWithTimeInterval:0.1 target:nil
     selector:NULL userInfo:nil repeats:NO];

   [self _closeSplashImage];

   write(2,"[NSApp] finishLaunching: splash closed\n",39);
   NSDocumentController *controller = nil;
   id types=[[[NSBundle mainBundle]
		 infoDictionary]
		objectForKey:@"CFBundleDocumentTypes"];
   if([types count] > 0)
       controller = [NSDocumentController sharedDocumentController];

   if ([self openFiles]) {
      needsUntitled = NO;
   }

   if(needsUntitled && _delegate &&
      [_delegate respondsToSelector: @selector(applicationShouldOpenUntitledFile:)]) {
       needsUntitled = [_delegate applicationShouldOpenUntitledFile: self];
   }

   if(needsUntitled && _delegate && [_delegate respondsToSelector: @selector(applicationOpenUntitledFile:)]) {
     needsUntitled = ![_delegate applicationOpenUntitledFile: self];
   }

   if(needsUntitled && controller && ![controller documentClassForType:[controller defaultType]]) {
       needsUntitled = NO;
   }

   if(needsUntitled && controller) {
       [controller _updateRecentDocumentsMenu]; 
       [controller newDocument: self];
   }
   
   [pool release];
   pool = nil;

   write(2,"[NSApp] finishLaunching: posting didFinish\n",43);
   [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationDidFinishLaunchingNotification object:self];

   [[NSAppleEventManager sharedAppleEventManager] dispatchAppleEventForClass:kCoreEventClass id:kAEOpenApplication];
}

-(void)_checkForReleasedWindows {
   int  count=[_windows count];

   while(--count>=0){
    NSWindow *check=[_windows objectAtIndex:count];

    if([check retainCount]==1){
    
        // Use the setters here - give a chance to the observer to notice something happened
        if(check==_keyWindow) {
            [self _setKeyWindow:nil];
        }
      
        if(check==_mainWindow) {
            [self _setMainWindow:nil];
        }

     [_windows removeObjectAtIndex:count];
   }
}
}

-(void)_checkForTerminate {
   int  count=[_windows count];

   while(--count>=0){
    NSWindow *check=[_windows objectAtIndex:count];

    if(![check isKindOfClass:[NSPanel class]] && [check isVisible]){
     return;
    }
   }

   if([_delegate respondsToSelector:@selector(applicationShouldTerminateAfterLastWindowClosed:)] &&
      [_delegate applicationShouldTerminateAfterLastWindowClosed:self]) {
       [self terminate:self];
   }
}


-(void)_checkForAppActivation {
    if([self isActive])
        [_windows makeObjectsPerformSelector:@selector(_showForActivation)];
    else
        [_windows makeObjectsPerformSelector:@selector(_hideForDeactivation)];
}

-(void)run {
  static BOOL didlaunch = NO;
  NSAutoreleasePool *pool;

  _isRunning=YES;

  /* Where a process stops pumping events is invisible from the outside: the
   * WindowServer can log the aim, the queue can log the arrival, and the app
   * can be busy repainting throughout, all while no iteration of this loop
   * ever completes.  Two markers (entered / launched) locate that stall. */
  { static int n = 0;
    if(n < 1) { ++n;
      const char *bid = getenv("RAVYN_BUNDLE_ID");
      fprintf(stderr, "[NSAPPRUN] entered bundle=%s\n", bid ? bid : "(nil)"); } }

  if (!didlaunch) {
    didlaunch = YES;
    [self finishLaunching];
    fprintf(stderr, "[NSAPPRUN] finishLaunching returned\n");
  }

   do {
    // There is another pool inside nextEventMatchingMask. Do we really need this one?
    pool = [NSAutoreleasePool new];
    NSEvent           *event;

    event=[self nextEventMatchingMask:NSAnyEventMask untilDate:[NSDate distantFuture] inMode:NSDefaultRunLoopMode dequeue:YES];

    /* A click that the WindowServer routed to this window but that the
     * application never dispatched is invisible from both ends: the server
     * logged the aim, the view logged nothing.  This pair of traces closes
     * that gap -- [APPPOST] is the event entering the queue, [APPDISP] the
     * event leaving it for a window. */
    if(event != nil) {
        static int nd = 0;
        if(nd < 80) {
            ++nd;
            fprintf(stderr, "[APPDISP] pid=%d display=%p q=%d type=%d win=%d loc=%d,%d\n",
                    (int)getpid(), (void *)_display,
                    (int)[_display queueLength],
                    (int)[event type], (int)[event windowNumber],
                    (int)[event locationInWindow].x,
                    (int)[event locationInWindow].y);
        }
    }

    /* NS_DURING is not used: its setjmp-based prologue never returns on this
     * platform, so it would freeze the event loop. Exceptions are unsupported
     * anyway -- __NSPushExceptionFrame/__NSPopExceptionFrame are no-ops here. */
    [self sendEvent:event];

    [self _checkForReleasedWindows];
    [self _checkForTerminate];

    [pool release];
   }while(_isRunning);
}

-(BOOL)_performKeyEquivalent:(NSEvent *)event {
    if (event.charactersIgnoringModifiers.length > 0) {
    /* order is important here, views may want to handle the event before menu*/

        if([[self keyWindow] performKeyEquivalent:event])
            return YES;
        if([[self mainWindow] performKeyEquivalent:event])
            return YES;
        if([[self mainMenu] performKeyEquivalent:event])
            return YES;
    }
// documentation says to send it to all windows
   return NO;
}

-(void)sendEvent:(NSEvent *)event {
    if(event == nil)
        return;
   if([event type]==NSKeyDown){
    unsigned modifierFlags=[event modifierFlags];
    static int nKeys = 0;
    if(nKeys < 20) {
        nKeys++;
        fprintf(stderr, "[NSApp] keyDown chars=\"%s\" mods=0x%x window=%p\n",
            [[event characters] UTF8String], modifierFlags, [event window]);
    }

    if(modifierFlags&(NSCommandKeyMask|NSAlternateKeyMask))
     if([self _performKeyEquivalent:event])
      return;
   }

   if([event type]==NSLeftMouseDown || [event type]==NSLeftMouseUp){
    static int nMouse = 0;
    if(nMouse < 40) {
        nMouse++;
        fprintf(stderr, "[NSApp] %s window=%p num=%d loc=%d,%d\n",
                [event type]==NSLeftMouseDown ? "down" : "up",
                [event window], (int)[event windowNumber],
                (int)[event locationInWindow].x, (int)[event locationInWindow].y);
    }
   }

   [[event window] sendEvent:event];
}

// This method is used by NSWindow
-(void)_displayAllWindowsIfNeeded {
   [[NSApp windows] makeObjectsPerformSelector:@selector(displayIfNeeded)];
}

-(NSEvent *)nextEventMatchingMask:(unsigned int)mask untilDate:(NSDate *)untilDate inMode:(NSString *)mode dequeue:(BOOL)dequeue {
   NSEvent *nextEvent=nil;

   do {
   NSAutoreleasePool *pool=[NSAutoreleasePool new];

    // This should happen before _makeSureIsOnAScreen so we don't reposition done windows
    [self _checkForReleasedWindows];
    [[NSApp windows] makeObjectsPerformSelector:@selector(_makeSureIsOnAScreen)];
    [self _checkForAppActivation];
     [self _displayAllWindowsIfNeeded];

     /* Gecko (and any app that drives its own XPCOM/CFRunLoop event queue)
      * expects this method to run the current run loop, not just the display
      * pipe: native event callbacks are CFRunLoop sources.  Without this,
      * startup code waiting in ProcessNextNativeEvent never sees its own
      * queued events and the browser hangs before creating a window. */
     CFRunLoopRunInMode((CFStringRef)mode, 0.02, true);

     nextEvent=[_display nextEventMatchingMask:mask untilDate:untilDate inMode:mode dequeue:dequeue];

    if([nextEvent type]==NSAppKitSystem){
     /* _display already returned this one autorelease()d -- an extra release
     * here double-frees it at the pool pop ("overreleased while already
     * deallocating"), which killed Filer before its click was dequeued. */
     nextEvent=nil;
    }

   [pool release];
   }while(nextEvent==nil && [untilDate timeIntervalSinceNow]>0);

  if(nextEvent!=nil){
   nextEvent=[nextEvent retain];

   pthread_mutex_lock(_lock);
     [_currentEvent release];
     _currentEvent=nextEvent;
   pthread_mutex_unlock(_lock);
  }

  return [nextEvent autorelease];
}

-(NSEvent *)currentEvent {
   /* Apps do use currentEvent from secondary threads and it doesn't crash on OS X, so we need to be safe here too. */
   NSEvent *result;

    pthread_mutex_lock(_lock);
     result=[_currentEvent retain];
    pthread_mutex_unlock(_lock);
   
   return [result autorelease];
}

-(void)discardEventsMatchingMask:(unsigned)mask beforeEvent:(NSEvent *)event {
   [_display discardEventsMatchingMask:mask beforeEvent:event];
}

-(void)postEvent:(NSEvent *)event atStart:(BOOL)atStart {
   [_display postEvent:event atStart:atStart];
}

-_searchForAction:(SEL)action responder:target {
  // Search a responder chain 

   while (target != nil) {

    if ([target respondsToSelector:action])
     return target;
          
    if([target respondsToSelector:@selector(nextResponder)])
     target = [target nextResponder];
    else
     break;
   }
  
   return nil;
}

-_searchForAction:(SEL)action window:(NSWindow *)window {
 // Search a windows responder chain and window
 // The window check is done seperately from the responder chain
 // in case the responder chain is broken

// FIXME: should a windows delegate and windowController be checked if a window is found in a responder chain too ?
// Document based facts:
//  An NSWindow's next responder should be the window controller
//  An NSWindow's delegate should be the document
// - This probably means the windowController check is duplicative, but need to make the next responder is window controller

   id check=[self _searchForAction:action responder:[window firstResponder]];
   
   if(check!=nil)
    return check;

   if ([[window delegate] respondsToSelector:action])
    return [window delegate];
    
   if ([[window windowController] respondsToSelector:action])
    return [window windowController];

   return nil;
}

-targetForAction:(SEL)action {
  return [self targetForAction:action to:nil from:nil];
}

-targetForAction:(SEL)action to:target from:sender {
  if (target == nil) 
    {
      target = [self _searchForAction:action window:[self keyWindow]];
      if (target)
        return target;
      
      if ([self mainWindow] != [self keyWindow]) 
        {
          target = [self _searchForAction:action window:[self mainWindow]];
          if (target)
            return target;
        }
    }
  else 
    {
      target = [self _searchForAction:action responder:target];
      if (target)
        return target;
    }
  
  NSDocumentController *documentController = [NSDocumentController sharedDocumentController];
  if ([[documentController currentDocument] respondsToSelector:action])
    return [documentController currentDocument];
  
  if([self respondsToSelector:action])
    return self;
  
  if([[self delegate] respondsToSelector:action])
    return [self delegate];
  
  if([documentController respondsToSelector:action])
    return documentController;
  
  return nil; 
}

-(BOOL)sendAction:(SEL)action to:target from:sender {
  if([target respondsToSelector:action])
    {
      [target performSelector:action withObject:sender];
      return YES;
    }
  
  target=[self targetForAction:action to:target from:sender];
  if (target != nil) 
    {
      [target performSelector:action withObject:sender];
      return YES;
    }
  
  return NO;
}

-(BOOL)tryToPerform:(SEL)selector with:object {
  if ([self respondsToSelector:selector]) 
    {
      [self performSelector:selector withObject:object];
      return YES;
    }
  
  if ([[self delegate] respondsToSelector:selector]) 
    {
      [[self delegate] performSelector:selector withObject:object];
      return YES;
    }
  
  return NO;
}

-(void)setWindowsNeedUpdate:(BOOL)value {
   _windowsNeedUpdate=value;
}

-(void)updateWindows {
   [_windows makeObjectsPerformSelector:@selector(update)];
}

-(NSApplicationActivationPolicy)activationPolicy {
   return _activationPolicy;
}

-(BOOL)setActivationPolicy:(NSApplicationActivationPolicy)policy {
   if(policy!=NSApplicationActivationPolicyRegular &&
      policy!=NSApplicationActivationPolicyAccessory &&
      policy!=NSApplicationActivationPolicyProhibited)
     return NO;
   _activationPolicy=policy;
   /* A regular app is the one that owns the menu bar and appears in the
    * Dock; ask the window server for activation once it is running.  An
    * accessory app is allowed to have windows but no Dock tile, and a
    * prohibited app is a background process. */
   if(policy==NSApplicationActivationPolicyRegular && _isRunning)
     [self activateIgnoringOtherApps:YES];
   return YES;
}

-(void)activateIgnoringOtherApps:(BOOL)flag {
   if(_isHidden)
     [self unhideWithoutActivation];

   NSWindow *win=[self keyWindow];
   if(win==nil)
     win=[self mainWindow];
   if(win==nil)
     win=[_windows lastObject];
   if(win!=nil)
     [win makeKeyAndOrderFront:self];
}

-(void)deactivate {
   if(![self isActive])
      return;

   _isActive = NO;
   BOOL hadActiveWindow = NO;
   NSArray *windowsCopy = [[_windows copy] autorelease];
   for(NSWindow *win in windowsCopy) {
      if([win _isActive]) {
         hadActiveWindow = YES;
         [win platformWindowDeactivated:[win platformWindow] checkForAppDeactivation:YES];
      }
   }

   if(!hadActiveWindow) {
      [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationWillResignActiveNotification object:self];
      [self _checkForAppActivation];
      [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationDidResignActiveNotification object:self];
   }
}

/* Private AppKit query used by applications that run nested event loops:
 * is a modal session currently executing? */
-(BOOL)_isRunningAppModal {
   return [_modalStack count] > 0 ? YES : NO;
}

-(NSWindow *)modalWindow {
   return [[_modalStack lastObject] modalWindow];
}

-(BOOL)_isRunningModal {
   return [_modalStack count] > 0;
}

-(NSModalSession)beginModalSessionForWindow:(NSWindow *)window {
   NSModalSessionX *session=[NSModalSessionX sessionWithWindow:window];

   [_modalStack addObject:session];

   if(![window isVisible]){
    [window center];
   }
   [window makeKeyAndOrderFront:self];

   return session;
}

-(int)runModalSession:(NSModalSession)session {
    while([session stopCode]==NSRunContinuesResponse) {
        NSAutoreleasePool *pool=[NSAutoreleasePool new];
        NSEvent           *event=[self nextEventMatchingMask:NSAnyEventMask untilDate:[NSDate date] inMode:NSModalPanelRunLoopMode dequeue:YES];
        
        if(event==nil){
            [pool release];
            break;
        }
        
        NSWindow          *window=[event window];
        
        
        // in theory this could get weird, but all we want is the ESC-cancel keybinding, afaik NSApp doesn't respond to any other doCommandBySelectors...
        if([event type]==NSKeyDown && window == [session modalWindow])
            [self interpretKeyEvents:[NSArray arrayWithObject:event]];
        
        if(window==[session modalWindow] || [window worksWhenModal])
            [self sendEvent:event];
        else if([event type]==NSLeftMouseDown)
            [[session modalWindow] makeKeyAndOrderFront:self];
        else {
            // We need to preserve some events which are not processed in the modal loop and requeue them.
            // The particular case we need to handle is mouse down. run modal. then actually receive the mouse up when the modal is done.
            // So we know this works in Cocoa, save the mouse up here.
            // We don't want to save mouse moved or such.
            // There is kind of adhoc, probably a better way to do it, find out which combinations should work (e.g. mouse enter, do we get mouse exit?) 
            if([[session unprocessedEvents] count]==0){
                
                switch([event type]){
                        
                    case NSLeftMouseUp:
                    case NSRightMouseUp:
                        [session addUnprocessedEvent: event];
                        break;
                        
                    default:
                        // don't save
                        break;
                }
            }
        }
        [pool release];
    }
    
    
    return [session stopCode];
}

-(void)endModalSession:(NSModalSession)session {
    if(session!=[_modalStack lastObject])   
        [NSException raise:NSInvalidArgumentException format:@"-[%@ %s] modal session %@ is not the current one %@",isa,sel_getName(_cmd),session,[_modalStack lastObject]];
    
    for(NSEvent *requeue in [session unprocessedEvents]){
        [self postEvent:requeue atStart:YES];
    }
    
    [_modalStack removeLastObject];
}

-(void)stopModalWithCode:(int)code {
    // This should silently ignore any attempt to end a session when there is none.
   [[_modalStack lastObject] stopModalWithCode:code];
}

-(void)_mainThreadRunModalForWindow:(NSMutableDictionary *)values {
   NSWindow *window=[values objectForKey:@"NSWindow"];
   
   NSModalSession session=[self beginModalSessionForWindow:window];
   int result;

   while((result=[NSApp runModalSession:session])==NSRunContinuesResponse){
    //NSDate *date = [NSDate dateWithTimeIntervalSinceNow:0.1];
    [[NSRunLoop currentRunLoop] runMode:NSModalPanelRunLoopMode beforeDate:[NSDate distantFuture]];
   }
   
   [self endModalSession:session];

   [values setObject:[NSNumber numberWithInteger:result] forKey:@"result"];
}

-(int)runModalForWindow:(NSWindow *)window {
   NSMutableDictionary *values=[NSMutableDictionary dictionary];
   
   [values setObject:window forKey:@"NSWindow"];
   
   [self performSelectorOnMainThread:@selector(_mainThreadRunModalForWindow:) withObject:values waitUntilDone:YES modes:[NSArray arrayWithObjects:NSDefaultRunLoopMode,NSModalPanelRunLoopMode,nil]];
   
   NSNumber *result=[values objectForKey:@"result"];
   
   return [result integerValue];
}


-(void)stopModal {
   [self stopModalWithCode:NSRunStoppedResponse];
}

-(void)abortModal {
   [self stopModalWithCode:NSRunAbortedResponse];
}

// cancel modal windows
-(void)cancel:sender {
    if ([self modalWindow] != nil)
        [self abortModal];
}

-(void)beginSheet:(NSWindow *)sheet modalForWindow:(NSWindow *)window modalDelegate:modalDelegate didEndSelector:(SEL)didEndSelector contextInfo:(void *)contextInfo {
    NSSheetContext *context=[NSSheetContext sheetContextWithSheet:sheet modalDelegate:modalDelegate didEndSelector:didEndSelector contextInfo:contextInfo frame:[sheet frame]];

	if ([[NSUserDefaults standardUserDefaults] boolForKey: @"NSRunAllSheetsAsModalPanel"]) {
        // Center the sheet on the window
        NSPoint windowCenter = NSMakePoint(NSMidX([window frame]), NSMidY([window frame]));
        NSPoint sheetCenter = NSMakePoint(NSMidX([sheet frame]), NSMidY([sheet frame]));
        NSPoint origin = [sheet frame].origin;
        origin.x += windowCenter.x - sheetCenter.x;
        origin.y += windowCenter.y - sheetCenter.y;
        [sheet setFrameOrigin:origin];
        
		[sheet _setSheetContext: context];
		[sheet setLevel: NSModalPanelWindowLevel];
		NSModalSession session = [self beginModalSessionForWindow: sheet];
		[context setModalSession: session];
		while([NSApp runModalSession:session] == NSRunContinuesResponse){
			[[NSRunLoop currentRunLoop] runMode:NSModalPanelRunLoopMode beforeDate:[NSDate distantFuture]];
		}
		[self endModalSession:session];
	} else {
		[window _attachSheetContextOrderFrontAndAnimate:context];
	}
}

-(void)endSheet:(NSWindow *)sheet returnCode:(int)returnCode {
	
	if ([[NSUserDefaults standardUserDefaults] boolForKey: @"NSRunAllSheetsAsModalPanel"]) {
		NSSheetContext* context = [sheet _sheetContext];
		NSModalSession session = [context modalSession];
		[session stopModalWithCode: NSRunStoppedResponse];
		IMP function=[[context modalDelegate] methodForSelector:[context didEndSelector]];
		
		if(function!=NULL) {
			function([context modalDelegate],[context didEndSelector],sheet,returnCode,[context contextInfo]);
		}
		[sheet _setSheetContext: nil];
		
	} else {
	
   int count=[_windows count];

   while(--count>=0){
    NSWindow       *check=[_windows objectAtIndex:count];
    NSSheetContext *context=[check _sheetContext];
    IMP             function;
    
    if([context sheet]==sheet){
     [[context retain] autorelease];

     [check _detachSheetContextAnimateAndOrderOut];

     function=[[context modalDelegate] methodForSelector:[context didEndSelector]];
     
     if(function!=NULL)
      function([context modalDelegate],[context didEndSelector],sheet,returnCode,[context contextInfo]);

     return;
    }
   }
	}
}

-(void)endSheet:(NSWindow *)sheet {
   [self endSheet:sheet returnCode:0];
}

-(void)reportException:(NSException *)exception {
   NSLog(@"NSApplication got exception: %@",exception);
}

-(void)_attentionTimer:(NSTimer *)timer {
   [_windows makeObjectsPerformSelector:@selector(_flashWindow)];
}

-(int)requestUserAttention:(NSRequestUserAttentionType)attentionType {
   [_attentionTimer invalidate];
   _attentionTimer=[NSTimer scheduledTimerWithTimeInterval:3 target:self selector:@selector(_attentionTimer:) userInfo:nil repeats:YES];

   return 0;
}

-(void)cancelUserAttentionRequest:(int)requestNumber {
   (void)requestNumber;
   [_attentionTimer invalidate];
   _attentionTimer=nil;
}

-(void)runPageLayout:sender {
   [[NSPageLayout pageLayout] runModal];
}

-(void)orderFrontColorPanel:(id)sender {
   [[NSColorPanel sharedColorPanel] orderFront:sender];
}

-(void)orderFrontCharacterPalette:sender {
   (void)sender;
}

-(void)hide:sender {//deactivates the application and hides all windows
	if (!_isHidden)
	{
		[[NSNotificationCenter defaultCenter]postNotificationName:NSApplicationWillHideNotification object:self];
		[_windows makeObjectsPerformSelector:@selector(_forcedHideForDeactivation)];//do no use orderOut here ist causes the application to quit if no window is visible
		[[NSNotificationCenter defaultCenter]postNotificationName:NSApplicationDidHideNotification object:self];
	}
	_isHidden=YES;
	
}

-(void)hideOtherApplications:sender {
   (void)sender;
   if(_wsSvcPort != MACH_PORT_NULL) {
      Message msg = {0};
      msg.header.msgh_remote_port = _wsSvcPort;
      msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
      msg.header.msgh_id = MSG_ID_INLINE;
      msg.header.msgh_size = sizeof(msg);
      msg.code = CODE_APP_HIDE;
      pid_t pid = getpid();
      msg.len = sizeof(pid);
      memcpy(msg.data, &pid, msg.len);
      mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
               sizeof(msg), 0, MACH_PORT_NULL, 1000, MACH_PORT_NULL);
   }
}

-(void)unhide:sender 
{
	
	if (_isHidden)
	{
		[[NSNotificationCenter defaultCenter]postNotificationName:NSApplicationWillUnhideNotification object:self];
		[_windows makeObjectsPerformSelector:@selector(_showForActivation)];//only shows previously hidden windows
		[[NSNotificationCenter defaultCenter]postNotificationName:NSApplicationDidUnhideNotification object:self];
	}
	_isHidden=NO;
	//[self activateIgnoringOtherApps:NO]
	
}

-(void)unhideAllApplications:sender {
   [self unhide:sender];
}

-(void)unhideWithoutActivation {
	if (_isHidden)
	{
		
		[[NSNotificationCenter defaultCenter]postNotificationName:NSApplicationWillUnhideNotification object:self];
		[_windows makeObjectsPerformSelector:@selector(_showForActivation)];//only shows previously hidden windows
		[[NSNotificationCenter defaultCenter]postNotificationName:NSApplicationDidUnhideNotification object:self];
	}
	_isHidden=NO;
}

-(void)stop:sender {
   if([_modalStack lastObject]!=nil){
    [self stopModal];
    return;
   }
   
   _isRunning=NO;
}

-(void)terminate:sender 
{
  [[NSDocumentController sharedDocumentController] closeAllDocumentsWithDelegate:self 
                                                             didCloseAllSelector:@selector(_documentController:didCloseAll:contextInfo:)
                                                                     contextInfo:NULL];
}

-(void)_documentController:(NSDocumentController *)docController didCloseAll:(BOOL)didCloseAll contextInfo:(void *)info
{
  // callback method for terminate:
  if (didCloseAll)
    {
      if ([_delegate respondsToSelector:@selector(applicationShouldTerminate:)])
        [self replyToApplicationShouldTerminate: [_delegate applicationShouldTerminate:self] == NSTerminateNow];
      else
        [self replyToApplicationShouldTerminate:YES];
    }
}

-(void)replyToApplicationShouldTerminate:(BOOL)terminate 
{
  if (terminate == YES)
    {
      [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationWillTerminateNotification object:self];
      
      //[NSClassFromString(@"Win32RunningCopyPipe") performSelector:@selector(invalidateRunningCopyPipe)];
      
      exit(0);
    }
}

-(void)replyToOpenOrPrint:(NSApplicationDelegateReply)reply {
   objc_setAssociatedObject(self, kLastOpenOrPrintReplyKey, [NSNumber numberWithInt:(int)reply], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

-(void)arrangeInFront:sender {
#define CASCADE_DELTA	20		// ? isn't there a call for this?
    NSMutableArray *visibleWindows = [NSMutableArray new];
    NSRect rect=[[[NSScreen screens] objectAtIndex:0] frame], winRect;
    NSArray *windowsItems = [[self windowsMenu] itemArray];
    int i, count=[windowsItems count];

    for (i = 0 ; i < count; ++i) {
        id target = [[windowsItems objectAtIndex:i] target];

        if ([target isKindOfClass:[NSWindow class]])
            [visibleWindows addObject:target];
    }

    count = [visibleWindows count];
    if (count == 0)
        return;

    // find screen center.
    // subtract window w,h /2
    winRect = [[visibleWindows objectAtIndex:0] frame];
    rect.origin.x = (rect.size.width/2) - (winRect.size.width/2);
    rect.origin.x -= count*CASCADE_DELTA/2;
    rect.origin.x=floor(rect.origin.x);

    rect.origin.y = (rect.size.height/2) + (winRect.size.height/2);
    rect.origin.y += count*CASCADE_DELTA/2;
    rect.origin.y=floor(rect.origin.y);

    for (i = 0; i < count; ++i) {
        [[visibleWindows objectAtIndex:i] setFrameTopLeftPoint:rect.origin];
        [[visibleWindows objectAtIndex:i] orderFront:nil];

        rect.origin.x += CASCADE_DELTA;
        rect.origin.y -= CASCADE_DELTA;
    }
}

-(NSMenu *)servicesMenu {
   return (_servicesMenu!=nil)? _servicesMenu :
      [[NSApp mainMenu] _menuWithName:@"_NSServicesMenu"];
}

-(void)setServicesMenu:(NSMenu *)menu {
   /* The Menu framework installs the application's services menu here; keep
    * the client's object so that -servicesMenu, and a right-click that asks
    * for the services context, hand back that same menu. */
   if(menu!=_servicesMenu)
   {
      if(_servicesMenu!=nil)
	 [_servicesMenu release];
      if(menu!=nil)
	 [menu retain];
      _servicesMenu=menu;
   }
}

-servicesProvider {
   return nil;
}

-(void)setServicesProvider:provider {
}

-(void)registerServicesMenuSendTypes:(NSArray *)sendTypes returnTypes:(NSArray *)returnTypes {
   //tiredofthesewarnings NSUnsupportedMethod();
}

-validRequestorForSendType:(NSString *)sendType returnType:(NSString *)returnType {
   NSResponder *candidates[4] = {
      [_keyWindow firstResponder],
      _keyWindow,
      [_mainWindow firstResponder],
      _mainWindow
   };
   for(int i = 0; i < 4; i++) {
      NSResponder *r = candidates[i];
      while(r != nil && r != self) {
         if([r respondsToSelector:@selector(validRequestorForSendType:returnType:)]) {
            id req = [r validRequestorForSendType:sendType returnType:returnType];
            if(req != nil)
               return req;
         }
         r = [r nextResponder];
      }
   }
   if(_delegate != nil && _delegate != self && [_delegate respondsToSelector:@selector(validRequestorForSendType:returnType:)]) {
      id req = [_delegate validRequestorForSendType:sendType returnType:returnType];
      if(req != nil)
         return req;
   }
   return nil;
}


-(void)orderFrontStandardAboutPanel:sender {
   [self orderFrontStandardAboutPanelWithOptions:nil];
}

-(void)orderFrontStandardAboutPanelWithOptions:(NSDictionary *)options {
    NSSystemInfoPanel *standardAboutPanel = [[NSSystemInfoPanel 
standardAboutPanel] retain]; 
   [standardAboutPanel showInfoPanel:self withOptions:options]; 

}

-(void)activateContextHelpMode:sender {
   (void)sender;
   BOOL active = [objc_getAssociatedObject(self, kContextHelpModeKey) boolValue];
   objc_setAssociatedObject(self, kContextHelpModeKey, [NSNumber numberWithBool:!active], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

-(void)showGuessPanel:sender {
	[[[NSSpellChecker sharedSpellChecker] spellingPanel] makeKeyAndOrderFront: self];
}

-(void)showHelp:sender
{
	NSString *helpBookFolder = [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleHelpBookFolder"];
	if(helpBookFolder != nil) {
		BOOL isDir;
		NSString *folder = [[NSBundle mainBundle] pathForResource:helpBookFolder ofType:nil];
		if(folder != nil && [[NSFileManager defaultManager] fileExistsAtPath:folder isDirectory:&isDir] && isDir) {
			NSBundle* helpBundle = [NSBundle bundleWithPath: folder];
			if (helpBundle) {
				NSString *helpBookName = [[helpBundle infoDictionary] objectForKey:@"CFBundleHelpTOCFile"];
				if(helpBookName != nil) {
					NSString* helpFilePath = [helpBundle pathForResource: helpBookName ofType: nil];
					if (helpFilePath) {
						if([[NSWorkspace sharedWorkspace] openFile:helpFilePath withApplication:@"Help Viewer"]==YES) {
							return;
						}
					}
				}
				// Perhaps there's an index.html file that'll be usable?
				NSString* helpFilePath = [helpBundle pathForResource: @"index" ofType: @"html"];
				if (helpFilePath) {
					if([[NSWorkspace sharedWorkspace] openFile:helpFilePath withApplication:@"Help Viewer"]==YES) {
						return;
					}
				}
			}
		}
	}
	
   NSString *processName = [[NSProcessInfo processInfo] processName];
   NSAlert *alert = [[NSAlert alloc] init];
   [alert setMessageText: NSLocalizedStringFromTableInBundle(@"Help", nil, [NSBundle bundleForClass: [NSApplication class]], @"Help alert title")];
   [alert setInformativeText:[NSString stringWithFormat: NSLocalizedStringFromTableInBundle(@"Help isn't available for %@.", nil, [NSBundle bundleForClass: [NSApplication class]], @""), processName]];
   [alert runModal];
   [alert release];
}

-(NSDockTile *)dockTile {
   return _dockTile;
}

- (void)doCommandBySelector:(SEL)selector {
    if ([_delegate respondsToSelector:selector])
        [_delegate performSelector:selector withObject:nil];
    else
        [super doCommandBySelector:selector];
}

-(void)_addWindow:(NSWindow *)window {
   [_windows addObject:window];
}

-(void)_removeWindow:(NSWindow *)window {
    if(window==_keyWindow)
        [self _setKeyWindow:nil];
    if(window==_mainWindow)
        [self _setMainWindow:nil];
    [_windows removeObject:window];
    [self _checkForTerminate];
}

-(void)_windowWillBecomeActive:(NSWindow *)window {
   [_attentionTimer invalidate];
   _attentionTimer=nil;
   
   if(![self isActive]){
    [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationWillBecomeActiveNotification object:self];
   }
}

-(void)_windowDidBecomeActive:(NSWindow *)window {
    if(![self isActiveExcludingWindow:window]){
        if(_wsSvcPort) {
            Message msg = {0};
            msg.header.msgh_remote_port = _wsSvcPort;
            msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
            msg.header.msgh_id = MSG_ID_INLINE;
            msg.header.msgh_size = sizeof(msg);
            msg.code = CODE_APP_BECAME_ACTIVE;

            unsigned int pid = getpid();
            msg.len = sizeof(pid);
            memcpy(msg.data, &pid, msg.len);

            if(mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
                sizeof(msg), 0, MACH_PORT_NULL,
                1000 /* ms timeout */, MACH_PORT_NULL) != MACH_MSG_SUCCESS)
                NSLog(@"Failed to send activation state to WS");
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationDidBecomeActiveNotification object:self];
   }
}

-(void)_windowWillBecomeDeactive:(NSWindow *)window {
   if(![self isActiveExcludingWindow:window]){
	   [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationWillResignActiveNotification object:self];
   }
}

-(void)_windowDidBecomeDeactive:(NSWindow *)window {
    if(![self isActive]){
        if(_wsSvcPort) {
            Message msg = {0};
            msg.header.msgh_remote_port = _wsSvcPort;
            msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
            msg.header.msgh_id = MSG_ID_INLINE;
            msg.header.msgh_size = sizeof(msg);
            msg.code = CODE_APP_BECAME_INACTIVE;

            unsigned int pid = getpid();
            msg.len = sizeof(pid);
            memcpy(msg.data, &pid, msg.len);

            if(mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
                sizeof(msg), 0, MACH_PORT_NULL,
                1000 /* ms timeout */, MACH_PORT_NULL) != MACH_MSG_SUCCESS)
                NSLog(@"Failed to send activation state to WS");
        } 
        // Exposed menus are running tight event tracking loops and would remain visible when the app deactivates (making
        // the UI less than community minded) - unfortunately because they're in these tracking loops they're waiting
        // on events and even though they could receive the notification sent here they can't deal with it until an event is
        // received to let them proceed. This special event type was added to help them get unstuck and remove the menu on
        // deactivation
        NSEvent* appKitEvent = [NSEvent otherEventWithType: NSAppKitDefined location: NSZeroPoint modifierFlags: 0 timestamp: 0 windowNumber: 0 context: nil subtype: NSApplicationDeactivated data1: 0 data2: 0];
        [self postEvent: appKitEvent atStart: YES];
	   
        [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationDidResignActiveNotification object:self];
    }
}

//private method called when the application is reopened
-(void)_reopen {
    BOOL doReopen=YES;
    if ([_delegate respondsToSelector:@selector(applicationShouldHandleReopen:hasVisibleWindows:)])
        doReopen=[_delegate applicationShouldHandleReopen:self hasVisibleWindows:!_isHidden];
    if(!doReopen)
        return;
    if(_isHidden)
        [self unhide:nil];
}

@end


int NSApplicationMain(int argc, const char *argv[]) {
    __NSInitializeProcess(argc, argv);

    NSAutoreleasePool *pool=[NSAutoreleasePool new];
    NSBundle *bundle=[[NSBundle mainBundle] retain];
    Class     class=[bundle principalClass];
    NSString *nibFile=[[bundle infoDictionary] objectForKey:@"NSMainNibFile"];

    if (argc > 1) {
        NSMutableArray *arguments = [NSMutableArray arrayWithCapacity:argc-1];
        for (int i = 1; i < argc; i++)
            if (argv[i][0] != '-')
                [arguments addObject:[NSString stringWithUTF8String:argv[i]]];
            else if (argv[i][1] == '-' && argv[i][2] == '\0')
                break;
            else // (argv[i][0] == '-' && argv[i] != "--")
                if (*(int64_t *)argv[i] != *(int64_t *)"-NSOpen")
                    i++;

        if (argc = [arguments count])
            [[NSUserDefaults standardUserDefaults] setObject:((argc == 1) ? [arguments lastObject] : arguments) forKey:@"NSOpen"];
    }

//     [NSClassFromString(@"Win32RunningCopyPipe") performSelector:@selector(startRunningCopyPipe)];

    if(class==Nil)
        class=[NSApplication class];

    [[class sharedApplication] retain];

    nibFile=[nibFile stringByDeletingPathExtension];

    if(![NSBundle loadNibNamed:nibFile owner:NSApp])
        NSLog(@"Unable to load main nib file %@",nibFile);

    [pool release];

    [NSApp run];

    [NSApp release];
    [bundle release];

    return 0;
}

void NSUpdateDynamicServices(void) {
    NSUnimplementedFunction();
}

BOOL NSPerformService(NSString *itemName, NSPasteboard *pasteboard) {
    NSUnimplementedFunction();
    return NO;
}
