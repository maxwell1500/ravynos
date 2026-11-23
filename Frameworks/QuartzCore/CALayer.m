#import <QuartzCore/CALayer.h>
#import <QuartzCore/CAAnimation.h>

#import <QuartzCore/CATransaction.h>
#import <Foundation/NSDictionary.h>
#include <stdio.h>

NSString * const kCAFilterLinear=@"linear";
NSString * const kCAFilterNearest=@"nearest";
NSString * const kCAFilterTrilinear=@"trilinear";

/* Firefox died messaging an object at an address the allocator had already
 * freed and filled with 0xE5 (receiver 0x12530fb00, "isa" 0x65e5e5e5e5e0,
 * reached from -[CALayer setContents:]/setNeedsDisplay through the KVC
 * "_view" lookup).  CALayer keeps its _context unretained and AppKit frees
 * the context with its view, so a layer that outlives or migrates between
 * view trees holds a dead pointer.  Track recently freed layers and
 * contexts: every site that messages them checks the ring first, so the
 * stale reference is named instead of faulting. */
#define RAVYN_FREED_RING 256
static void *ravyn_freed_ring[RAVYN_FREED_RING];
static int ravyn_freed_index;

void ravyn_note_freed(void *object) {
   ravyn_freed_ring[ravyn_freed_index++ % RAVYN_FREED_RING] = object;
}

int ravyn_is_freed(void *object) {
   int i;

   for (i = 0; i < RAVYN_FREED_RING; i++)
    if (ravyn_freed_ring[i] == object)
     return 1;
   return 0;
}

/* Message a context only when it is still alive. */
#define RAVYN_LIVE_CONTEXT(ctx) ({                       \
   CALayerContext *_c = (ctx);                           \
   if (_c != nil && ravyn_is_freed(_c)) {                \
    static int _w;                                       \
    if (_w++ < 8)                                        \
     fprintf(stderr, "[CALAYER] stale context %p skipped\n", \
         (void *)_c);                                    \
    _c = nil;                                            \
   }                                                     \
   _c;                                                   \
})

@implementation CALayer

+layer {
   return [[[self alloc] init] autorelease];
}


#if defined(__linux__)

-(CALayerContext *)_context {
   return _context;
}

-(void)_setContext:(CALayerContext *)context {
   if(_context!=context){
    [_context deleteTextureId:_textureId];
    [_textureId release];
    _textureId=nil;
   }
   
   _context=context;
   [_sublayers makeObjectsPerformSelector:@selector(_setContext:) withObject:context];
}
#else

-(CALayerContext *)_context {
   return _context;
}

-(void)_setContext:(CALayerContext *)context {
   _context=context;
   [_sublayers makeObjectsPerformSelector:@selector(_setContext:) withObject:context];
}

#endif

/* Firefox's layer-hosting ChildView installs its WebRender IOSurface as
 * CALayer.contents. A CALayer is a plain ObjC object, so self-recursive
 * selector calls only resolve against this implementation's own interface;
 * declare the propagation helper before first use or setContents: below
 * compiles to an unresolvable message. */
extern int ravyn_was_freed_array(const void *object);

-(void)_setNeedsDisplayOfSublayers {
   /* Name a sublayers array that the allocator has already freed: Firefox
    * reaches here from -setContents: with a dead array (see the freed-array
    * ring in objc4's NSObject.mm) and fast-enumerating it faults on the
    * 0xE5 fill. */
   if (_sublayers != nil && ravyn_was_freed_array(_sublayers)) {
    static int warned;
    if (warned++ < 8)
     fprintf(stderr, "[CALAYER] _sublayers %p for layer %p was freed\n",
         (void *)_sublayers, (void *)self);
    return;
   }
   for(CALayer *child in _sublayers)
    [child setNeedsDisplay];
}

static NSString * const kCAGravityResizeDefault = @"resize";

-(NSString *)contentsGravity {
   return _contentsGravity != nil ? _contentsGravity : kCAGravityResizeDefault;
}

-(void)setContentsGravity:(NSString *)gravity {
   if (_contentsGravity != gravity) {
      [_contentsGravity release];
      _contentsGravity = [gravity copy];
   }
}

-(CGFloat)contentsScale {
   return _contentsScale == 0.0 ? 1.0 : _contentsScale;
}

-(void)setContentsScale:(CGFloat)scale {
   _contentsScale = scale;
}

-(BOOL)masksToBounds {
   return _masksToBounds;
}

-(void)setMasksToBounds:(BOOL)flag {
   _masksToBounds = flag ? YES : NO;
}

-(BOOL)contentsOpaque {
   return _contentsOpaque;
}

-(void)setContentsOpaque:(BOOL)flag {
   _contentsOpaque = flag ? YES : NO;
}

-(BOOL)geometryFlipped {
   return _geometryFlipped;
}

-(void)setGeometryFlipped:(BOOL)flag {
   _geometryFlipped = flag ? YES : NO;
}

-(unsigned)edgeAntialiasingMask {
   return _edgeAntialiasingMask;
}

-(void)setEdgeAntialiasingMask:(unsigned)mask {
   _edgeAntialiasingMask = mask;
}

-(CGRect)contentsRect {
   return _contentsRect;
}

-(void)setContentsRect:(CGRect)rect {
   _contentsRect = rect;
}

-(CALayer *)superlayer {
   return _superlayer;
}

-(NSArray *)sublayers {
   return _sublayers;
}

-(void)setSublayers:(NSArray *)sublayers {
   sublayers=[sublayers copy];
   [_sublayers release];
   _sublayers=sublayers;
   [_sublayers makeObjectsPerformSelector:@selector(_setSuperLayer:) withObject:self];
   [_sublayers makeObjectsPerformSelector:@selector(_setContext:) withObject:_context];
}

-(id)delegate {
   return _delegate;
}

-(void)setDelegate:value {
   _delegate=value;
}

-(CGPoint)anchorPoint {
   return _anchorPoint;
}

-(void)setAnchorPoint:(CGPoint)value {
   _anchorPoint=value;
}

-(CGPoint)position {
   return _position;
}

-(void)setPosition:(CGPoint)value {
   CAAnimation *animation=[self animationForKey:@"position"];
      
   if(animation==nil && ![CATransaction disableActions]){
    id action=[self actionForKey:@"position"];
    
    if(action!=nil)
     [self addAnimation:action forKey:@"position"];
   }
   
   _position=value;
}

-(CGRect)bounds {
   return _bounds;
}

-(void)setBounds:(CGRect)value {
   CAAnimation *animation=[self animationForKey:@"bounds"];
   
   if(animation==nil && ![CATransaction disableActions]){
    id action=[self actionForKey:@"bounds"];

    if(action!=nil)
     [self addAnimation:action forKey:@"bounds"];
   }
   
   _bounds=value;
}

-(CGRect)frame {
   CGRect result;
   
   result.size=_bounds.size;
   result.origin.x=_position.x-result.size.width*_anchorPoint.x;
   result.origin.y=_position.y-result.size.height*_anchorPoint.y;
   
   return result;
}

-(void)setFrame:(CGRect)value {

   CGPoint position;
   
   position.x=value.origin.x+value.size.width*_anchorPoint.x;
   position.y=value.origin.y+value.size.height*_anchorPoint.y;
   
   [self setPosition:position];
   
   CGRect bounds=_bounds;

   bounds.size=value.size;
      
   [self setBounds:bounds];
}

-(float)opacity {
   return _opacity;
}

-(void)setOpacity:(float)value {
   CAAnimation *animation=[self animationForKey:@"opacity"];
   
   if(animation==nil && ![CATransaction disableActions]){
    id action=[self actionForKey:@"opacity"];

    if(action!=nil)
     [self addAnimation:action forKey:@"opacity"];
   }

   _opacity=value;
}

-(BOOL)opaque {
   return _opaque;
}

-(void)setOpaque:(BOOL)value {
   _opaque=value;
}

-(id)contents {
   return _contents;
}

extern unsigned char _CFIsCFInstance(const void *cf);
extern unsigned char _CFIsObjCType(const void *cf);
-(void)setContents:(id)value {
   if(value==_contents)
    return;

   if(_contentsKind==1)
    [_contents release];
   else if(_contentsKind==2)
    CFRelease((const void *)_contents);

   if(value!=nil && _CFIsObjCType((const void *)value)) {
    [value retain];
    _contentsKind=1;
   } else if(value!=nil && _CFIsCFInstance((const void *)value)) {
    CFRetain((const void *)value);
    _contentsKind=2;
   } else {
    /* IOSurfaceRef is not an Objective-C object and not a CFRuntime
     * instance in this tree; keep the pointer without ObjC messaging. */
    _contentsKind=3;
   }
   _contents=value;
  CALayerContext *viewContext=RAVYN_LIVE_CONTEXT(_context);
  if(viewContext!=nil){
   id view=[viewContext valueForKey:@"view"];
   if(view != nil)
    [view setNeedsDisplay:YES];
  }
  /* WebRender hands Firefox a new IOSurfaceRef (or mutates the existing one)
   * per frame. The hosting view flag alone is not enough: sublayers of a
   * layer-hosting tree carry their own _needsDisplay, and AppKit's paint
   * path (_renderLayer: in NSView.m) consults it per layer before drawing.
   * Mark the whole subtree dirty on every contents swap. */
  [self setNeedsDisplay];
  [self _setNeedsDisplayOfSublayers];
}

-(CATransform3D)transform {
   return _transform;
}

-(void)setTransform:(CATransform3D)value {
   _transform=value;
}

-(CATransform3D)sublayerTransform {
   return _sublayerTransform;
}

-(void)setSublayerTransform:(CATransform3D)value {
   _sublayerTransform=value;
}

-(NSString *)minificationFilter {
   return _minificationFilter;
}

-(void)setMinificationFilter:(NSString *)value {
   value=[value copy];
   [_minificationFilter release];
   _minificationFilter=value;
}

-(NSString *)magnificationFilter {
   return _magnificationFilter;
}

-(void)setMagnificationFilter:(NSString *)value {
   value=[value copy];
   [_magnificationFilter release];
   _magnificationFilter=value;
}

-init {
   _superlayer=nil;
   _sublayers=[NSArray new];
   _delegate=nil;
   _anchorPoint=CGPointMake(0.5,0.5);
   _position=CGPointMake(0,0);   /* not the CGPointZero dylib constant: it cannot be resolved when this framework is cross-linked with -undefined dynamic_lookup */
   _bounds=CGRectMake(0,0,0,0);
   _opacity=1.0;
   _opaque=YES;
   _contentsRect=CGRectMake(0,0,1,1);
   _contents=nil;
   _contentsKind=0;
   _transform=CATransform3DIdentity;
   _sublayerTransform=CATransform3DIdentity;
   _minificationFilter=kCAFilterLinear;
   _magnificationFilter=kCAFilterLinear;
   _animations=[[NSMutableDictionary alloc] init];
   return self;
}

-(void)dealloc {
   ravyn_note_freed(self);
   [_sublayers release];
   [_animations release];
   [_minificationFilter release];
   [_magnificationFilter release];
   [self setContents:nil];
   [_contentsGravity release];
   [_textureId release];
   [super dealloc];
}

-(void)_setSuperLayer:(CALayer *)parent {
   _superlayer=parent;
}

-(void)_removeSublayer:(CALayer *)child {
   NSMutableArray *layers=[_sublayers mutableCopy];
   [layers removeObjectIdenticalTo:child];
   [self setSublayers:layers];
   [layers release];
}

-(void)addSublayer:(CALayer *)layer {
   [self setSublayers:[_sublayers arrayByAddingObject:layer]];
   [layer _setContext:_context];
   { CALayerContext *ctx=RAVYN_LIVE_CONTEXT(_context);
     [[ctx valueForKey:@"view"] setNeedsDisplay:YES]; }
}

-(void)replaceSublayer:(CALayer *)layer with:(CALayer *)other {
   NSMutableArray *layers=[_sublayers mutableCopy];
   NSUInteger      index=[_sublayers indexOfObjectIdenticalTo:layer];
   
   [layers replaceObjectAtIndex:index withObject:other];
   
   [self setSublayers:layers];
   [layers release];
   
   layer->_superlayer=nil;
}

-(void)display {
   if([_delegate respondsToSelector:@selector(displayLayer:)])
    [_delegate displayLayer:self];
   else {
#if 0


#warning create bitmap context

    [self drawInContext:context];
    _contents=image;
    [self setContents:image];
#endif
}
}

-(void)displayIfNeeded {
   if(_needsDisplay){
    _needsDisplay=NO;
    [self display];
   }
}

-(void)drawInContext:(CGContextRef)context {
   if([_delegate respondsToSelector:@selector(drawLayer:inContext:)])
    [_delegate drawLayer:self inContext:context];
}

-(BOOL)needsDisplay {
   return _needsDisplay;
}

-(void)removeFromSuperlayer {
   [_superlayer _removeSublayer:self];
   _superlayer=nil;
   [self _setContext:nil];
}

-(void)setNeedsDisplay {
   _needsDisplay=YES;
   CALayerContext *viewContext=RAVYN_LIVE_CONTEXT(_context);
   if(viewContext!=nil){
    id view=[viewContext valueForKey:@"view"];
    if(view != nil)
     [view setNeedsDisplay:YES];
   }
}

-(void)setNeedsDisplayInRect:(CGRect)rect {
   _needsDisplay=YES;
   CALayerContext *viewContext=RAVYN_LIVE_CONTEXT(_context);
   if(viewContext!=nil){
    id view=[viewContext valueForKey:@"view"];
    if(view != nil)
     [view setNeedsDisplay:YES];
   }
}

-(void)addAnimation:(CAAnimation *)animation forKey:(NSString *)key {
#if defined(__linux__)
   if(_context==nil)
    return;
    
   [_animations setObject:animation forKey:key];
   [_context startTimerIfNeeded];
#endif
}

-(CAAnimation *)animationForKey:(NSString *)key {
   return [_animations objectForKey:key];
}

-(void)removeAllAnimations {
   [_animations removeAllObjects];
}

-(void)removeAnimationForKey:(NSString *)key {
   [_animations removeObjectForKey:key];
}

-(NSArray *)animationKeys {
   return [_animations allKeys];
}

-valueForKey:(NSString *)key {
// FIXME: KVC appears broken for structs

   if([key isEqualToString:@"bounds"])
    return [NSValue valueWithRect:_bounds];
   if([key isEqualToString:@"frame"])
    return [NSValue valueWithRect:[self frame]];
    
   return [super valueForKey:key];
}

-(id <CAAction>)actionForKey:(NSString *)key {
   CABasicAnimation *basic=[CABasicAnimation animationWithKeyPath:key];
   
   [basic setFromValue:[self valueForKey:key]];
   
   return basic;
}

-(NSNumber *)_textureId {
   return _textureId;
}

-(void)_setTextureId:(NSNumber *)value {
   value=[value copy];
   [_textureId release];
   _textureId=value;
}

@end
