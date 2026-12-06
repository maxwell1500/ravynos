/* Copyright (c) 2006-2007 Christopher J. W. Lloyd
                 2010 Markus Hitter <mah@jump-ing.de>

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */

#import <AppKit/NSEvent.h>
#import <AppKit/NSEvent_mouse.h>
#import <AppKit/NSEvent_keyboard.h>
#import <AppKit/NSEvent_periodic.h>
#import <AppKit/NSEvent_other.h>
#import <AppKit/NSApplication.h>
#import <AppKit/NSWindow.h>
#import <AppKit/NSDisplay.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSException.h>
#import <CoreGraphics/CGEvent.h>
#import <objc/runtime.h>

@interface _NSCGEventBox : NSObject {
@public
   CGEventRef _cgEvent;
}
-(id)initWithCGEvent:(CGEventRef)ev;
@end

@implementation _NSCGEventBox
-(id)initWithCGEvent:(CGEventRef)ev {
   if((self = [super init]) != nil)
      _cgEvent = ev;
   return self;
}
-(void)dealloc {
   if(_cgEvent != NULL)
      CFRelease(_cgEvent);
   [super dealloc];
}
@end

static const char _kNSEventCGEventAssocKey = 0;

@implementation NSEvent

+(NSPoint)mouseLocation {
   return [[NSDisplay currentDisplay] mouseLocation];
}

+(BOOL)isSwipeTrackingFromScrollEventsEnabled {
   return NO;
}

+(void)setSwipeTrackingFromScrollEventsEnabled:(BOOL)flag {
   (void)flag;
}

+(BOOL)isMouseCoalescingEnabled {
   return YES;
}

+(void)setMouseCoalescingEnabled:(BOOL)flag {
   (void)flag;
}

+(NSUInteger)modifierFlags {
   return [[NSDisplay currentDisplay] currentModifierFlags];
}

+(NSUInteger)pressedMouseButtons {
   /* Bit 0 is primary/left, bit 1 is right, bit 2 is other.
    * Default to 0 when no buttons are down. */
   return 0;
}
-initWithType:(NSEventType)type location:(NSPoint)location modifierFlags:(unsigned)modifierFlags window:(NSWindow *)window {
   _type=type;
   _timestamp=[NSDate timeIntervalSinceReferenceDate];
   _locationInWindow=location;
   _modifierFlags=modifierFlags;
   _windowNumber=[window windowNumber];
   return self;
}

-(void)dealloc {
   [super dealloc];
}

+(NSEvent *)mouseEventWithType:(NSEventType)type location:(NSPoint)location modifierFlags:(unsigned)modifierFlags window:(NSWindow *)window clickCount:(int)clickCount deltaX:(CGFloat)deltaX deltaY:(CGFloat)deltaY{
   return [[[NSEvent_mouse alloc] initWithType:type location:location modifierFlags:modifierFlags window:window clickCount:clickCount deltaX:deltaX deltaY:deltaY] autorelease];
}

+(NSEvent *)mouseEventWithType:(NSEventType)type location:(NSPoint)location modifierFlags:(unsigned)modifierFlags window:(NSWindow *)window deltaY:(CGFloat)deltaY {
   return [[[NSEvent_mouse alloc] initWithType:type location:location modifierFlags:modifierFlags window:window deltaY:deltaY] autorelease];
}

+(NSEvent *)enterExitEventWithType:(NSEventType)type location:(NSPoint)location modifierFlags:(NSUInteger)flags timestamp:(NSTimeInterval)timestamp windowNumber:(NSInteger)windowNumber context:(NSGraphicsContext *)context eventNumber:(NSInteger)eventNumber trackingNumber:(NSInteger)tracking userData:(void *)userData {
 return [[[NSEvent_mouse alloc] initWithType:type location:location modifierFlags:flags timestamp:timestamp windowNumber:windowNumber context:context eventNumber:eventNumber trackingNumber:tracking userData:userData] autorelease];
}

+(NSEvent *)mouseEventWithType:(NSEventType)type location:(NSPoint)location modifierFlags:(NSUInteger)modifierFlags timestamp:(NSTimeInterval)timestamp windowNumber:(NSInteger)windowNumber context:(NSGraphicsContext*)context eventNumber:(NSInteger)eventNumber clickCount:(NSInteger)clickCount pressure:(float)pressure {
   return [[[NSEvent_mouse alloc] initWithType:type location:location modifierFlags:modifierFlags timestamp:timestamp windowNumber:windowNumber context:context eventNumber:eventNumber clickCount:clickCount pressure:pressure] autorelease];
}

+(NSEvent *)keyEventWithType:(NSEventType)type location:(NSPoint)location modifierFlags:(unsigned)modifierFlags window:(NSWindow *)window characters:(NSString *)characters charactersIgnoringModifiers:(NSString *)charactersIgnoringModifiers isARepeat:(BOOL)isARepeat keyCode:(unsigned short)keyCode {
   return [[[NSEvent_keyboard alloc] initWithType:type location:location modifierFlags:modifierFlags window:window characters:characters charactersIgnoringModifiers:charactersIgnoringModifiers isARepeat:isARepeat keyCode:keyCode] autorelease];
}

+(NSEvent *)keyEventWithType:(NSEventType)type location:(NSPoint)location modifierFlags:(unsigned int)modifierFlags timestamp:(NSTimeInterval)timestamp windowNumber:(int)windowNumber context:(NSGraphicsContext *)context characters:(NSString *)characters charactersIgnoringModifiers:(NSString *)charactersIgnoringModifiers isARepeat:(BOOL)isARepeat keyCode:(unsigned short)keyCode {   
   return [[[NSEvent_keyboard alloc] initWithType:type location:location modifierFlags:modifierFlags window:[NSApp windowWithWindowNumber:windowNumber] characters:characters charactersIgnoringModifiers:charactersIgnoringModifiers isARepeat:isARepeat keyCode:keyCode] autorelease];
}

+(NSEvent *)otherEventWithType:(NSEventType)type location:(NSPoint)location modifierFlags:(NSUInteger)flags timestamp:(NSTimeInterval)timestamp windowNumber:(NSInteger)windowNum context:(NSGraphicsContext *)context subtype:(short)subtype data1:(NSInteger)data1 data2:(NSInteger)data2 {
   return [[NSEvent_other alloc] initWithType:type location:location modifierFlags:flags timestamp:timestamp windowNumber:windowNum context:context subtype:subtype data1:data1 data2:data2];
}


-(NSEventType)type {
   return _type;
}

-(NSTimeInterval)timestamp {
   return _timestamp;
}

-(NSPoint)locationInWindow {
   return _locationInWindow;
}

-(unsigned)modifierFlags {
   return _modifierFlags;
}

-(NSWindow *)window {
   return [NSApp windowWithWindowNumber:[self windowNumber]];
}

-(NSInteger)windowNumber {
    return _windowNumber;
}

-(NSInteger)clickCount {
   return 0;
}

-(NSInteger)buttonNumber {
   switch (_type) {
    case NSRightMouseDown:
    case NSRightMouseUp:
    case NSRightMouseDragged:
     return 1;
    case NSOtherMouseDown:
    case NSOtherMouseUp:
    case NSOtherMouseDragged:
     return 2;
    default:
     return 0;
   }
}

-(CGFloat)deltaX {
   return 0.0;
}

-(CGFloat)deltaY {
   return 0.0;
}

-(CGFloat)deltaZ {
   return 0.0;
}

-(BOOL)hasPreciseScrollingDeltas {
   return NO;
}

-(CGFloat)scrollingDeltaX {
   return [self deltaX];
}

-(CGFloat)scrollingDeltaY {
   return [self deltaY];
}

-(NSUInteger)phase {
   return 0;
}

-(NSUInteger)momentumPhase {
   return 0;
}

-(BOOL)isDirectionInvertedFromDevice {
   return NO;
}

-(void *)CGEvent {
   _NSCGEventBox *box = objc_getAssociatedObject(self, &_kNSEventCGEventAssocKey);
   if(box != nil)
      return (void *)box->_cgEvent;

   NSPoint loc = [self locationInWindow];
   NSWindow *win = [self window];
   if(win != nil) {
      NSRect f = [win frame];
      loc.x += f.origin.x;
      loc.y += f.origin.y;
   }
   CGPoint cgLoc = CGPointMake(loc.x, loc.y);
   CGEventRef ev = NULL;

   switch([self type]) {
      case NSLeftMouseDown:
         ev = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, cgLoc, kCGMouseButtonLeft);
         break;
      case NSLeftMouseUp:
         ev = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseUp, cgLoc, kCGMouseButtonLeft);
         break;
      case NSRightMouseDown:
         ev = CGEventCreateMouseEvent(NULL, kCGEventRightMouseDown, cgLoc, kCGMouseButtonRight);
         break;
      case NSRightMouseUp:
         ev = CGEventCreateMouseEvent(NULL, kCGEventRightMouseUp, cgLoc, kCGMouseButtonRight);
         break;
      case NSOtherMouseDown:
         ev = CGEventCreateMouseEvent(NULL, kCGEventOtherMouseDown, cgLoc, (CGMouseButton)[self buttonNumber]);
         break;
      case NSOtherMouseUp:
         ev = CGEventCreateMouseEvent(NULL, kCGEventOtherMouseUp, cgLoc, (CGMouseButton)[self buttonNumber]);
         break;
      case NSMouseMoved:
         ev = CGEventCreateMouseEvent(NULL, kCGEventMouseMoved, cgLoc, kCGMouseButtonLeft);
         break;
      case NSLeftMouseDragged:
         ev = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDragged, cgLoc, kCGMouseButtonLeft);
         break;
      case NSRightMouseDragged:
         ev = CGEventCreateMouseEvent(NULL, kCGEventRightMouseDragged, cgLoc, kCGMouseButtonRight);
         break;
      case NSOtherMouseDragged:
         ev = CGEventCreateMouseEvent(NULL, kCGEventOtherMouseDragged, cgLoc, (CGMouseButton)[self buttonNumber]);
         break;
      case NSScrollWheel:
         ev = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, 2,
                                            (int32_t)[self deltaY], (int32_t)[self deltaX]);
         if(ev != NULL) {
            CGEventSetLocation(ev, cgLoc);
            CGEventSetDoubleValueField(ev, kCGScrollWheelEventFixedPtDeltaAxis1, (double)[self deltaY]);
            CGEventSetDoubleValueField(ev, kCGScrollWheelEventFixedPtDeltaAxis2, (double)[self deltaX]);
            CGEventSetIntegerValueField(ev, kCGScrollWheelEventPointDeltaAxis1, (int64_t)[self scrollingDeltaY]);
            CGEventSetIntegerValueField(ev, kCGScrollWheelEventPointDeltaAxis2, (int64_t)[self scrollingDeltaX]);
            CGEventSetIntegerValueField(ev, kCGScrollWheelEventScrollPhase, (int64_t)[self phase]);
            CGEventSetIntegerValueField(ev, kCGScrollWheelEventMomentumPhase, (int64_t)[self momentumPhase]);
         }
         break;
      case NSKeyDown:
      case NSKeyUp: {
         ev = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)[self keyCode], ([self type] == NSKeyDown));
         if(ev != NULL) {
            CGEventSetLocation(ev, cgLoc);
            NSString *chars = [self characters];
            NSUInteger len = [chars length];
            if(len > 0) {
               if(len > 32)
                  len = 32;
               UniChar buf[32];
               [chars getCharacters:buf range:NSMakeRange(0, len)];
               CGEventKeyboardSetUnicodeString(ev, (UniCharCount)len, buf);
            }
         }
         break;
      }
      case NSFlagsChanged:
         ev = CGEventCreate(NULL);
         if(ev != NULL) {
            CGEventSetType(ev, kCGEventFlagsChanged);
            CGEventSetLocation(ev, cgLoc);
         }
         break;
      default:
         ev = CGEventCreate(NULL);
         if(ev != NULL)
            CGEventSetLocation(ev, cgLoc);
         break;
   }

   if(ev == NULL)
      return NULL;

   CGEventSetFlags(ev, (CGEventFlags)[self modifierFlags]);
   if([self timestamp] > 0.0)
      CGEventSetTimestamp(ev, (CGEventTimestamp)([self timestamp] * 1e9));

   switch([self type]) {
      case NSLeftMouseDown:
      case NSLeftMouseUp:
      case NSRightMouseDown:
      case NSRightMouseUp:
      case NSOtherMouseDown:
      case NSOtherMouseUp:
         CGEventSetIntegerValueField(ev, kCGMouseEventClickState, (int64_t)[self clickCount]);
         break;
      case NSMouseMoved:
      case NSLeftMouseDragged:
      case NSRightMouseDragged:
      case NSOtherMouseDragged:
         CGEventSetIntegerValueField(ev, kCGMouseEventDeltaX, (int64_t)[self deltaX]);
         CGEventSetIntegerValueField(ev, kCGMouseEventDeltaY, (int64_t)[self deltaY]);
         break;
      default:
         break;
   }

   box = [[_NSCGEventBox alloc] initWithCGEvent:ev];
   objc_setAssociatedObject(self, &_kNSEventCGEventAssocKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
   [box release];
   return (void *)ev;
}

-(NSString *)characters {
   return nil;
}

-(NSString *)charactersIgnoringModifiers {
   return nil;
}

-(unsigned short)keyCode {
   return 0xFFFF;
}

-(NSString *)description {
    return [NSString stringWithFormat:@"<NSEvent: type=%d loc=(%f,%f) time=%f flags=0x%X win=%p winNum=%d",[self type], [self locationInWindow].x, [self locationInWindow].y, [self timestamp], [self modifierFlags], [self window], [self windowNumber]];
}


static NSTimer *_periodicTimer=nil;

+(void)_periodicDelay:(NSTimer *)timer {
   NSTimeInterval period=[[timer userInfo] doubleValue];

   [_periodicTimer invalidate];
   [_periodicTimer release];

   _periodicTimer=[[NSTimer timerWithTimeInterval:period
     target:self selector:@selector(_periodicEvent:) userInfo:nil
     repeats:YES] retain];

   [[NSRunLoop currentRunLoop] addTimer:_periodicTimer forMode:NSEventTrackingRunLoopMode];
}

+(void)_periodicEvent:(NSTimer *)timer {
   NSEvent *event=[[[NSEvent_periodic alloc] initWithType:NSPeriodic location:NSMakePoint(0,0) modifierFlags:0 window:nil] autorelease];

   [[NSDisplay currentDisplay] postEvent:event atStart:NO];
   [[NSDisplay currentDisplay] discardEventsMatchingMask:NSPeriodicMask beforeEvent:event];
}


+(void)startPeriodicEventsAfterDelay:(NSTimeInterval)delay withPeriod:(NSTimeInterval)period {
   NSNumber *userInfo=[NSNumber numberWithDouble:period];

   if(_periodicTimer!=nil)
     [NSException raise:NSInternalInconsistencyException format:@"periodic events already enabled"];

   _periodicTimer=[[NSTimer timerWithTimeInterval:delay
     target:self selector:@selector(_periodicDelay:) userInfo:userInfo
     repeats:NO] retain];

   [[NSRunLoop currentRunLoop] addTimer:_periodicTimer forMode:NSEventTrackingRunLoopMode];
}

+(void)stopPeriodicEvents {
   [_periodicTimer invalidate];
   [_periodicTimer release];
   _periodicTimer=nil;
}

-(short)subtype {
   return 0;
}

-(NSInteger)data1 {
   return 0;
}

-(NSInteger)data2 {
   return 0;
}

-(void *)userData {
	[NSException raise:NSInternalInconsistencyException format:@"No userData in %@",[self class]];
	return 0;
}

-(NSInteger)trackingNumber {
	[NSException raise:NSInternalInconsistencyException format:@"No trackingNumber in %@",[self class]];
	return 0;
}

-(NSTrackingArea *)trackingArea {
	[NSException raise:NSInternalInconsistencyException format:@"No trackingArea in %@",[self class]];
    return nil;
}

@end

unsigned NSEventMaskFromType(NSEventType type){
   return 1<<type;
}

