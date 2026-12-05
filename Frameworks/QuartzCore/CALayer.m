#import <QuartzCore/CALayer.h>
#import <QuartzCore/CAAnimation.h>

#import <QuartzCore/CATransaction.h>
#import <Foundation/NSDictionary.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdio.h>

static pthread_mutex_t ravyn_layer_lock;
static pthread_once_t ravyn_layer_lock_once = PTHREAD_ONCE_INIT;

static void ravyn_layer_lock_init(void) {
   pthread_mutexattr_t attr;
   pthread_mutexattr_init(&attr);
   pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
   pthread_mutex_init(&ravyn_layer_lock, &attr);
   pthread_mutexattr_destroy(&attr);
}

static inline void ravyn_lock(void) {
   pthread_once(&ravyn_layer_lock_once, ravyn_layer_lock_init);
   pthread_mutex_lock(&ravyn_layer_lock);
}

static inline void ravyn_unlock(void) {
   pthread_mutex_unlock(&ravyn_layer_lock);
}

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
#define RAVYN_FREED_RING 16384
static void *ravyn_freed_ring[RAVYN_FREED_RING];
static int ravyn_freed_index;

void ravyn_note_freed(void *object) {
   ravyn_lock();
   ravyn_freed_ring[ravyn_freed_index++ % RAVYN_FREED_RING] = object;
   ravyn_unlock();
}

/* Membership of the live layer set.  Layers are added by -init and dropped
 * by -dealloc; a second -dealloc for the same address means something
 * released one reference too many and the allocator has already handed the
 * block out again, so every ivar read in that frame is another object's
 * bytes (Firefox died on _contentsGravity == "COND...", the text of a
 * reused block, released into objc_release).  A pointer-keyed open table
 * answers in constant time without touching the object itself. */
#define RAVYN_LAYER_SLOTS 32768
static void *ravyn_layer_set[RAVYN_LAYER_SLOTS];
static int ravyn_layer_count;

static unsigned ravyn_layer_hash(void *object) {
   unsigned long h = (unsigned long)object;

   h ^= h >> 33;
   h *= 0xff51afd7ed558ccdUL;
   h ^= h >> 29;
   return (unsigned)h;
}

static int ravyn_layer_live_insert(void *object) {
   unsigned i = ravyn_layer_hash(object) % RAVYN_LAYER_SLOTS;
   int probe;
   int first_tombstone = -1;

   for (probe = 0; probe < RAVYN_LAYER_SLOTS; probe++) {
    unsigned idx = (i + probe) % RAVYN_LAYER_SLOTS;
    void *slot = ravyn_layer_set[idx];

    if (slot == object)
     return 0;
    if (slot == (void *)-1 && first_tombstone < 0) {
     first_tombstone = (int)idx;
    } else if (slot == NULL) {
     unsigned dst = (first_tombstone >= 0) ? (unsigned)first_tombstone : idx;
     ravyn_layer_set[dst] = object;
     ++ravyn_layer_count;
     return 1;
    }
   }
   if (first_tombstone >= 0) {
    ravyn_layer_set[first_tombstone] = object;
    ++ravyn_layer_count;
    return 1;
   }
   return 0;
}

/* Returns 1 when the layer was live and has now been removed.  Deletion
 * leaves a hole; lookups tolerate holes by stopping only at an empty slot,
 * which stays correct because the table is never rehashed. */
static int ravyn_layer_live_remove(void *object) {
   unsigned i = ravyn_layer_hash(object) % RAVYN_LAYER_SLOTS;
   int probe;

   for (probe = 0; probe < RAVYN_LAYER_SLOTS; probe++) {
    void **slot = &ravyn_layer_set[(i + probe) % RAVYN_LAYER_SLOTS];

    if (*slot == NULL)
     return 0;
    if (*slot == object) {
     *slot = (void *)-1;
     --ravyn_layer_count;
     return 1;
    }
   }
   return 0;
}

int ravyn_is_freed(void *object) {
   int i;

   ravyn_lock();
   for (i = 0; i < RAVYN_FREED_RING; i++) {
    if (ravyn_freed_ring[i] == object) {
     ravyn_unlock();
     return 1;
    }
   }
   ravyn_unlock();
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

/* NSView registers itself in the ring when it dies, so a layer that still
 * reaches its view through the context can name the stale pointer instead of
 * messaging the recycled block (the crash read an isa out of string bytes). */
#define RAVYN_LIVE_VIEW(v) ({                           \
   id _v = (v);                                         \
   if (_v != nil && ravyn_is_freed((void *)_v)) {       \
    static int _w;                                      \
    if (_w++ < 8)                                       \
     fprintf(stderr, "[CALAYER] stale view %p skipped\n", \
         (void *)_v);                                   \
    _v = nil;                                           \
   }                                                    \
   _v;                                                  \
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
   ravyn_lock();
   _context=context;
   NSArray *subs = [_sublayers copy];
   ravyn_unlock();
   [subs makeObjectsPerformSelector:@selector(_setContext:) withObject:context];
   [subs release];
}

#endif

/* Firefox's layer-hosting ChildView installs its WebRender IOSurface as
 * CALayer.contents. A CALayer is a plain ObjC object, so self-recursive
 * selector calls only resolve against this implementation's own interface;
 * declare the propagation helper before first use or setContents: below
 * compiles to an unresolvable message. */
extern int ravyn_was_freed_array(const void *object);

-(void)_setNeedsDisplayOfSublayers {
   ravyn_lock();
   if (_sublayers != nil && ravyn_was_freed_array(_sublayers)) {
    static int warned;
    if (warned++ < 8)
     fprintf(stderr, "[CALAYER] _sublayers %p for layer %p was freed\n",
         (void *)_sublayers, (void *)self);
    ravyn_unlock();
    return;
   }
   NSArray *subs = [_sublayers copy];
   ravyn_unlock();
   for(CALayer *child in subs)
    [child setNeedsDisplay];
   [subs release];
}

static NSString * const kCAGravityResizeDefault = @"resize";

-(NSString *)contentsGravity {
   return _contentsGravity != nil ? _contentsGravity : kCAGravityResizeDefault;
}

-(void)setContentsGravity:(NSString *)gravity {
   if (_contentsGravity != gravity) {
      if (gravity != nil) {
       static int logged;
       if (logged++ < 16)
        fprintf(stderr, "[CALAYER] gravity %p class=%s for layer %p\n",
            (void *)gravity, object_getClass(gravity) != Nil ?
            class_getName(object_getClass(gravity)) : "(nil)", (void *)self);
      }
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
   ravyn_lock();
   CALayer *sup = _superlayer;
   ravyn_unlock();
   return sup;
}

-(NSArray *)sublayers {
   ravyn_lock();
   NSArray *subs = [[_sublayers retain] autorelease];
   ravyn_unlock();
   return subs;
}

-(void)setSublayers:(NSArray *)sublayers {
   NSArray *copied = [sublayers copy];
   ravyn_lock();
   NSArray *old = _sublayers;
   _sublayers = copied;
   CALayerContext *ctx = _context;
   for (CALayer *child in old) {
    if (child->_superlayer == self)
     child->_superlayer = nil;
   }
   ravyn_unlock();
   [copied makeObjectsPerformSelector:@selector(_setSuperLayer:) withObject:self];
   [copied makeObjectsPerformSelector:@selector(_setContext:) withObject:ctx];
   [old release];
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
   ravyn_lock();
   id c = _contents;
   if (c != nil && _contentsKind == 1) {
    c = [[c retain] autorelease];
   } else if (c != nil && _contentsKind == 2) {
    c = (id)CFAutorelease(CFRetain((const void *)c));
   }
   ravyn_unlock();
   return c;
}

extern unsigned char _CFIsCFInstance(const void *cf);
extern unsigned char _CFIsObjCType(const void *cf);
-(void)setContents:(id)value {
   ravyn_lock();
   if(value==_contents) {
    ravyn_unlock();
    return;
   }

   {
    static int logged;

    if (logged++ < 24)
     fprintf(stderr, "[CALAYER] setContents layer=%p old=%p kind=%d new=%p objc=%d cf=%d\n",
         (void *)self, (void *)_contents, (int)_contentsKind, (void *)value,
         value != nil ? (int)_CFIsObjCType((const void *)value) : -1,
         value != nil ? (int)_CFIsCFInstance((const void *)value) : -1);
   }
   id oldContents = _contents;
   int oldKind = _contentsKind;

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
   CALayerContext *ctx = _context;
   ravyn_unlock();

   if(oldKind==1)
    [oldContents release];
   else if(oldKind==2)
    CFRelease((const void *)oldContents);

  /* Clearing contents is what -dealloc does, and a layer on its way out must
   * not ask anyone to repaint: the view it would reach is already leaving
   * the tree (Firefox crashed here messaging a recycled block, reached from
   * -[NSArray_concrete dealloc] releasing sublayers). */
  if(value == nil)
   return;
  {
   CALayerContext *viewContext=RAVYN_LIVE_CONTEXT(ctx);

   if(viewContext!=nil){
    id view=RAVYN_LIVE_VIEW([viewContext valueForKey:@"view"]);
    if(view != nil)
     [view setNeedsDisplay:YES];
   }
  }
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
   ravyn_lock();
   ravyn_layer_live_insert(self);
   ravyn_unlock();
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
   /* Both are released in -dealloc and were left holding whatever the
    * allocator handed back: a layer allocated over a recycled string block
    * released the block's text ("ZTUM", "COND") and died in objc_release,
    * reached from -[NSArray_concrete dealloc] releasing its sublayers. */
   _contentsGravity=nil;
   _textureId=nil;
   _transform=CATransform3DIdentity;
   _sublayerTransform=CATransform3DIdentity;
   _minificationFilter=kCAFilterLinear;
   _magnificationFilter=kCAFilterLinear;
   _animations=[[NSMutableDictionary alloc] init];
   return self;
}

-(void)dealloc {
   ravyn_lock();
   if (!ravyn_layer_live_remove(self)) {
    static int warned;

    if (warned++ < 8)
     fprintf(stderr, "[CALAYER] double dealloc %p skipped\n", (void *)self);
    ravyn_unlock();
    return;
   }
   ravyn_note_freed(self);
   NSArray *oldSublayers = _sublayers;
   _sublayers = nil;
   for (CALayer *child in oldSublayers) {
    if (child->_superlayer == self)
     child->_superlayer = nil;
   }
   NSMutableDictionary *oldAnims = _animations;
   _animations = nil;
   NSString *oldMin = _minificationFilter;
   _minificationFilter = nil;
   NSString *oldMag = _magnificationFilter;
   _magnificationFilter = nil;
   NSString *oldGrav = _contentsGravity;
   _contentsGravity = nil;
   NSNumber *oldTex = _textureId;
   _textureId = nil;
   id oldContents = _contents;
   int oldKind = _contentsKind;
   _contents = nil;
   _contentsKind = 0;
   CALayerContext *ctx = _context;
   _context = nil;
   _superlayer = nil;
   ravyn_unlock();

   [oldSublayers release];
   [oldAnims release];
   [oldMin release];
   [oldMag release];
   {
    static int logged;

    if (logged++ < 24)
     fprintf(stderr, "[CALAYER] dealloc %p contents=%p kind=%d objc=%d cf=%d "
         "ctx=%p ctxstale=%d\n",
         (void *)self, (void *)oldContents, oldKind,
         oldContents != nil ? (int)_CFIsObjCType((const void *)oldContents) : -1,
         oldContents != nil ? (int)_CFIsCFInstance((const void *)oldContents) : -1,
         (void *)ctx, ctx != nil ? ravyn_is_freed((void *)ctx) : -1);
   }
   if(oldKind==1)
    [oldContents release];
   else if(oldKind==2)
    CFRelease((const void *)oldContents);
   if (oldGrav != nil) {
    static int logged;

    if (logged++ < 16)
     fprintf(stderr, "[CALAYER] dealloc %p gravity %p class=%s\n", (void *)self,
         (void *)oldGrav, object_getClass(oldGrav) != Nil ?
         class_getName(object_getClass(oldGrav)) : "(nil)");
   }
   [oldGrav release];
   [oldTex release];
   [super dealloc];
}

-(void)_setSuperLayer:(CALayer *)parent {
   ravyn_lock();
   _superlayer=parent;
   ravyn_unlock();
}

-(void)_removeSublayer:(CALayer *)child {
   ravyn_lock();
   if (_sublayers == nil) {
    ravyn_unlock();
    return;
   }
   NSMutableArray *layers=[_sublayers mutableCopy];
   [layers removeObjectIdenticalTo:child];
   ravyn_unlock();
   [self setSublayers:layers];
   [layers release];
}

-(void)addSublayer:(CALayer *)layer {
   if (layer == nil)
    return;
   ravyn_lock();
   NSArray *next = _sublayers != nil ? [_sublayers arrayByAddingObject:layer] : [NSArray arrayWithObject:layer];
   CALayerContext *ctx = _context;
   ravyn_unlock();
   [self setSublayers:next];
   [layer _setContext:ctx];
   { CALayerContext *viewCtx=RAVYN_LIVE_CONTEXT(ctx);
     [RAVYN_LIVE_VIEW([viewCtx valueForKey:@"view"]) setNeedsDisplay:YES]; }
}

-(void)replaceSublayer:(CALayer *)layer with:(CALayer *)other {
   ravyn_lock();
   NSMutableArray *layers=[_sublayers mutableCopy];
   NSUInteger      index=[_sublayers indexOfObjectIdenticalTo:layer];
   ravyn_unlock();
   if (index == NSNotFound) {
    [layers release];
    return;
   }
   [layers replaceObjectAtIndex:index withObject:other];
   
   [self setSublayers:layers];
   [layers release];
   
   [layer _setSuperLayer:nil];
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
   /* Retain self across _removeSublayer: in case the superlayer's _sublayers
    * array held the last reference to self. */
   [self retain];
   ravyn_lock();
   CALayer *sup = _superlayer;
   _superlayer = nil;
   ravyn_unlock();
   [sup _removeSublayer:self];
   [self _setContext:nil];
   [self autorelease];
}

-(void)setNeedsDisplay {
   _needsDisplay=YES;
   CALayerContext *viewContext=RAVYN_LIVE_CONTEXT(_context);
   if(viewContext!=nil){
    id view=RAVYN_LIVE_VIEW([viewContext valueForKey:@"view"]);
    if(view != nil)
     [view setNeedsDisplay:YES];
   }
}

-(void)setNeedsDisplayInRect:(CGRect)rect {
   _needsDisplay=YES;
   CALayerContext *viewContext=RAVYN_LIVE_CONTEXT(_context);
   if(viewContext!=nil){
    id view=RAVYN_LIVE_VIEW([viewContext valueForKey:@"view"]);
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
