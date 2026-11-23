#import <QuartzCore/CIAffineTransform.h>
#import <Foundation/NSKeyedUnarchiver.h>
#import <Foundation/NSString.h>
#import <AppKit/NSRaise.h>

@implementation CIAffineTransform

-(void)encodeWithCoder:(NSCoder *)coder {
   NSUnimplementedMethod();
}

-init {
   _transform=nil;
   _ciEnabled=NO;
   return self;
}

-initWithCoder:(NSCoder *)coder {
   /* Not every unarchiver allows keyed coding; without a default the ivar
    * keeps the allocator's bytes and -dealloc releases them. */
   _transform=nil;
   _ciEnabled=NO;
   if([coder allowsKeyedCoding]){
    NSKeyedUnarchiver *keyed=(NSKeyedUnarchiver *)coder;
    
    _transform=[[keyed decodeObjectForKey:@"CI_inputTransform"] copy];
    _ciEnabled=[keyed decodeBoolForKey:@"CIEnabled"];
   }
   return self;
}

-(void)dealloc {
  [_transform release];
  [super dealloc];
}

-(NSAffineTransform *)affineTransform {
   return _transform;
}

@end
