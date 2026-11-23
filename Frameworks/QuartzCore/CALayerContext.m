#import <QuartzCore/CALayerContext.h>
#import <QuartzCore/CALayer.h>
#import <QuartzCore/CARenderer.h>
#import <Foundation/NSString.h>
#if defined(__linux__)
#import <OpenGL/gl.h>
#endif

@interface CALayer(private)
-(void)_setContext:(CALayerContext *)context;
-(NSNumber *)_textureId;
-(void)_setTextureId:(NSNumber *)value;
@end

@implementation CALayerContext

-initWithFrame:(CGRect)rect {
   _frame=rect;
   _timer=nil;   /* -dealloc sends -invalidate and -release; before this the
                  * ivar held the allocator's recycled bytes */
#if defined(__linux__)
   CGLError error;
   
   CGLPixelFormatAttribute attributes[1]={
    0,
   };
   GLint numberOfVirtualScreens;
      
   CGLChoosePixelFormat(attributes,&_pixelFormat,&numberOfVirtualScreens);

   if((error=CGLCreateContext(_pixelFormat,NULL,&_glContext))!=kCGLNoError)
    NSLog(@"CGLCreateContext failed with %d in %s %d",error,__FILE__,__LINE__);

   GLint width=rect.size.width;
   GLint height=rect.size.height;
   
   GLint backingOrigin[2]={rect.origin.x,rect.origin.y};
   GLint backingSize[2]={width,height};

   CGLSetParameter(_glContext,kCGLCPSurfaceBackingOrigin,backingOrigin);
   CGLSetParameter(_glContext,kCGLCPSurfaceBackingSize,backingSize);
   
   GLint opacity=0;
   CGLSetParameter(_glContext,kCGLCPSurfaceOpacity,&opacity);

   _renderer=[[CARenderer rendererWithCGLContext:_glContext options:nil] retain];
#endif
      
   return self;
}

extern void ravyn_note_freed(void *object);

-(void)dealloc {
   ravyn_note_freed(self);
   [_timer invalidate];
   [_timer release];
   [super dealloc];
}

#if defined(__linux__)
-(void)setFrame:(CGRect)rect {
   _frame=rect;
   
   GLint width=rect.size.width;
   GLint height=rect.size.height;
   
   GLint backingOrigin[2]={rect.origin.x,rect.origin.y};
   GLint backingSize[2]={width,height};

   CGLSetParameter(_glContext,kCGLCPSurfaceBackingOrigin,backingOrigin);
   CGLSetParameter(_glContext,kCGLCPSurfaceBackingSize,backingSize);
}
#endif

-(void)setLayer:(CALayer *)layer {
   layer=[layer retain];
   [_layer release];
   _layer=layer;

   [_layer _setContext:self];
   [_renderer setLayer:layer];
}

-(void)invalidate {
   /* The view is held unretained and every layer in the tree reaches it
    * through -valueForKey:@"view" to request a repaint.  NSView calls this
    * while tearing its layer tree down, before the view dies; leaving the
    * pointer in place made -[CALayer setContents:nil] message a freed view
    * (Firefox crashed reading the recycled block's text as an isa, from
    * -[NSArray_concrete dealloc] releasing sublayers). */
   _view=nil;
}

#if defined(__linux__)
-(void)assignTextureIdsToLayerTree:(CALayer *)layer {

   if([layer _textureId]==nil){
    GLuint texture;
    
    glGenTextures(1,&texture);
    [layer _setTextureId:[NSNumber numberWithUnsignedInt:texture]];
   }
   
   for(CALayer *child in layer.sublayers)
    [self assignTextureIdsToLayerTree:child];
}

-(void)renderLayer:(CALayer *)layer {
   CGLSetCurrentContext(_glContext);

   glEnable(GL_DEPTH_TEST);
   //glShadeModel(GL_SMOOTH);

   GLint width=_frame.size.width;
   GLint height=_frame.size.height;
   
   glViewport(0,0,width,height);
   //glMatrixMode(GL_PROJECTION);                      
   glLoadIdentity();
   glOrtho (0, width, 0, height, -1, 1);
   
   GLsizei i=0;
   GLuint  deleteIds[[_deleteTextureIds count]];

   for(NSNumber *number in _deleteTextureIds)
    deleteIds[i++]=[number unsignedIntValue];
   
   if(i>0)
    glDeleteTextures(i,deleteIds);
   
   [_deleteTextureIds removeAllObjects];
   
   [self assignTextureIdsToLayerTree:layer];
   
   [_renderer render];
}
#endif

-(void)setFrame:(CGRect)rect {
   _frame=rect;
}

-(void)render {
#if defined(__linux__)
   [self renderLayer:_layer];
#endif
   /* macOS has no OpenGL CARenderer in this tree yet.  Layer contents are
    * composited by the AppKit layer path; do not send an undefined selector. */
}

-(void)timer:(NSTimer *)timer {
   [_renderer beginFrameAtTime:CACurrentMediaTime() timeStamp:NULL];

   [self render];

   [_renderer endFrame];
}

-(void)startTimerIfNeeded {
   if(_timer==nil)
    _timer=[[NSTimer scheduledTimerWithTimeInterval:1.0/60.0 target:self selector:@selector(timer:) userInfo:nil repeats:YES] retain];
}

-(void)deleteTextureId:(NSNumber *)textureId {
   [_deleteTextureIds addObject:textureId];
}

@end
