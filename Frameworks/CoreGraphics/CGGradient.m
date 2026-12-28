#import <CoreFoundation/CFArray.h>
#import <CoreGraphics/CGGradient.h>
#import <CoreGraphics/CGColor.h>
#import <Foundation/NSObject.h>
#import <Foundation/NSString.h>
#include <stdlib.h>
#include <string.h>

@interface _CGGradient : NSObject {
@public
   CGColorSpaceRef _colorSpace;
   CGFloat *_components;
   CGFloat *_locations;
   size_t _count;
   size_t _numberOfComponents;
}
@end

@implementation _CGGradient
-(void)dealloc {
   if(_colorSpace != NULL)
      CGColorSpaceRelease(_colorSpace);
   free(_components);
   free(_locations);
   [super dealloc];
}
@end

static void _CGColorToRGBA(CGColorRef color, CGFloat outRGBA[4]) {
   outRGBA[0] = 0.0;
   outRGBA[1] = 0.0;
   outRGBA[2] = 0.0;
   outRGBA[3] = CGColorGetAlpha(color);

   CGColorSpaceRef space = CGColorGetColorSpace(color);
   const CGFloat *src = CGColorGetComponents(color);
   size_t count = CGColorGetNumberOfComponents(color);
   if(src == NULL || count == 0)
      return;

   CGColorSpaceModel model = (space != NULL) ? CGColorSpaceGetModel(space) : kCGColorSpaceModelUnknown;
   switch(model) {
    case kCGColorSpaceModelMonochrome:
     outRGBA[0] = outRGBA[1] = outRGBA[2] = src[0];
     if(count >= 2)
        outRGBA[3] = src[1];
     break;
    case kCGColorSpaceModelRGB:
     outRGBA[0] = src[0];
     outRGBA[1] = (count >= 2) ? src[1] : src[0];
     outRGBA[2] = (count >= 3) ? src[2] : src[0];
     if(count >= 4)
        outRGBA[3] = src[3];
     break;
    case kCGColorSpaceModelCMYK: {
     CGFloat c = src[0];
     CGFloat m = (count >= 2) ? src[1] : 0.0;
     CGFloat y = (count >= 3) ? src[2] : 0.0;
     CGFloat k = (count >= 4) ? src[3] : 0.0;
     outRGBA[0] = (1.0 - c) * (1.0 - k);
     outRGBA[1] = (1.0 - m) * (1.0 - k);
     outRGBA[2] = (1.0 - y) * (1.0 - k);
     if(count >= 5)
        outRGBA[3] = src[4];
     break;
    }
    default:
     if(count >= 3) {
        outRGBA[0] = src[0];
        outRGBA[1] = src[1];
        outRGBA[2] = src[2];
        if(count >= 4)
           outRGBA[3] = src[3];
     } else {
        outRGBA[0] = outRGBA[1] = outRGBA[2] = src[0];
        if(count >= 2)
           outRGBA[3] = src[1];
     }
     break;
   }
}

CGGradientRef CGGradientCreateWithColorComponents(CGColorSpaceRef colorSpace,const CGFloat components[],const CGFloat locations[],size_t count) {
   if(components == NULL || count == 0)
      return NULL;

   CGColorSpaceRef ownSpace = NULL;
   if(colorSpace == NULL) {
      ownSpace = CGColorSpaceCreateDeviceRGB();
      colorSpace = ownSpace;
   }

   size_t numComps = CGColorSpaceGetNumberOfComponents(colorSpace) + 1;
   _CGGradient *grad = [[_CGGradient alloc] init];
   if(grad == nil) {
      if(ownSpace != NULL)
         CGColorSpaceRelease(ownSpace);
      return NULL;
   }

   grad->_colorSpace = CGColorSpaceRetain(colorSpace);
   grad->_count = count;
   grad->_numberOfComponents = numComps;
   grad->_components = (CGFloat *)calloc(count * numComps, sizeof(CGFloat));
   grad->_locations = (CGFloat *)calloc(count, sizeof(CGFloat));
   if(grad->_components == NULL || grad->_locations == NULL) {
      [grad release];
      if(ownSpace != NULL)
         CGColorSpaceRelease(ownSpace);
      return NULL;
   }

   memcpy(grad->_components, components, count * numComps * sizeof(CGFloat));
   if(locations != NULL) {
      memcpy(grad->_locations, locations, count * sizeof(CGFloat));
   } else if(count == 1) {
      grad->_locations[0] = 0.0;
   } else {
      for(size_t i = 0; i < count; i++)
         grad->_locations[i] = (CGFloat)i / (CGFloat)(count - 1);
   }

   if(ownSpace != NULL)
      CGColorSpaceRelease(ownSpace);

   return (CGGradientRef)grad;
}

CGGradientRef CGGradientCreateWithColors(CGColorSpaceRef colorSpace,CFArrayRef colors,const CGFloat locations[]) {
   if(colors == NULL)
      return NULL;
   CFIndex count = CFArrayGetCount(colors);
   if(count <= 0)
      return NULL;

   CGColorSpaceRef ownedSpace = NULL;
   if(colorSpace == NULL) {
      ownedSpace = CGColorSpaceCreateDeviceRGB();
      colorSpace = ownedSpace;
   }

   size_t numberOfComponents = CGColorSpaceGetNumberOfComponents(colorSpace) + 1;
   BOOL needsDeviceRGB = NO;

   for(CFIndex i = 0; i < count; i++) {
      CGColorRef color = (CGColorRef)CFArrayGetValueAtIndex(colors, i);
      CGColorSpaceRef stopSpace = CGColorGetColorSpace(color);
      size_t stopComponents = CGColorGetNumberOfComponents(color);
      if(stopComponents != numberOfComponents ||
         (stopSpace != NULL && CGColorSpaceGetModel(stopSpace) != CGColorSpaceGetModel(colorSpace))) {
         needsDeviceRGB = YES;
         break;
      }
   }

   CGColorSpaceRef targetSpace = colorSpace;
   CGColorSpaceRef rgbSpace = NULL;
   if(needsDeviceRGB) {
      rgbSpace = CGColorSpaceCreateDeviceRGB();
      targetSpace = rgbSpace;
      numberOfComponents = 4;
   }

   CGFloat *components = (CGFloat *)calloc((size_t)count * numberOfComponents, sizeof(CGFloat));
   if(components == NULL) {
      if(rgbSpace != NULL)
         CGColorSpaceRelease(rgbSpace);
      if(ownedSpace != NULL)
         CGColorSpaceRelease(ownedSpace);
      return NULL;
   }

   for(CFIndex i = 0; i < count; i++) {
      CGColorRef color = (CGColorRef)CFArrayGetValueAtIndex(colors, i);
      if(!needsDeviceRGB) {
         const CGFloat *copy = CGColorGetComponents(color);
         if(copy != NULL) {
            for(size_t j = 0; j < numberOfComponents; j++)
               components[(size_t)i * numberOfComponents + j] = copy[j];
         }
      } else {
         _CGColorToRGBA(color, &components[(size_t)i * 4]);
      }
   }

   CGGradientRef result = CGGradientCreateWithColorComponents(targetSpace, components, locations, (size_t)count);
   free(components);
   if(rgbSpace != NULL)
      CGColorSpaceRelease(rgbSpace);
   if(ownedSpace != NULL)
      CGColorSpaceRelease(ownedSpace);
   return result;
}

void CGGradientRelease(CGGradientRef self) {
   if(self == NULL)
      return;
   [(id)self release];
}

CGGradientRef CGGradientRetain(CGGradientRef self) {
   if(self == NULL)
      return NULL;
   return (CGGradientRef)[(id)self retain];
}
