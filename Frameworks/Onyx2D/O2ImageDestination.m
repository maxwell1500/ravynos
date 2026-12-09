#import <Onyx2D/O2ImageDestination.h>
#import <Onyx2D/O2Image.h>
#import <Onyx2D/O2Exceptions.h>
#import <Onyx2D/O2Encoder_TIFF.h>
#import <Onyx2D/O2Encoder_PNG.h>
#import <Onyx2D/O2Encoder_JPG.h>

// Using the same value as CoreGraphics - that's removing the needs for conversion
const CFStringRef kO2ImageDestinationLossyCompressionQuality = (const CFStringRef)@"kCGImageDestinationLossyCompressionQuality";
const CFStringRef kO2ImageDestinationBackgroundColor = (const CFStringRef)@"kCGImageDestinationBackgroundColor";
const CFStringRef kO2ImageDestinationDPI = (const CFStringRef)@"kCGImageDestinationDPI";

@interface _O2ImageDestination : O2ImageDestination
@end

@implementation O2ImageDestination

typedef enum {
 O2ImageFileUnknown,
 O2ImageFileTIFF,
 O2ImageFileBMP,
 O2ImageFileGIF,
 O2ImageFileJPEG,
 O2ImageFilePNG,
 O2ImageFileJPEG2000,
} O2ImageFileType;

static O2ImageFileType fileTypeForUTI(CFStringRef uti){

   if([(NSString *)uti isEqualToString:@"public.tiff"])
    return O2ImageFileTIFF;
     
   if([(NSString *)uti isEqualToString:@"com.microsoft.bmp"])
    return O2ImageFileBMP;
     
   if([(NSString *)uti isEqualToString:@"com.compuserve.gif"])
    return O2ImageFileGIF;
     
   if([(NSString *)uti isEqualToString:@"public.jpeg"])
    return O2ImageFileJPEG;
     
   if([(NSString *)uti isEqualToString:@"public.png"])
    return O2ImageFilePNG;
     
   if([(NSString *)uti isEqualToString:@"public.jpeg-2000"])
    return O2ImageFileJPEG2000;

   return O2ImageFileUnknown;
}

CFTypeID O2ImageDestinationGetTypeID(void) {
   return 0;
}

CFArrayRef O2ImageDestinationCopyTypeIdentifiers(void) {
   NSMutableArray *types = [NSMutableArray arrayWithObjects:
      @"public.png",
      @"public.tiff",
#ifdef LIBJPEG_PRESENT
      @"public.jpeg",
#endif
      nil];
   return (CFArrayRef)[types copy];
}


O2ImageDestinationRef O2ImageDestinationCreateWithData(CFMutableDataRef data,CFStringRef type,size_t imageCount,CFDictionaryRef options) {
   if(data==NULL)
    return NULL;
   O2DataConsumerRef consumer=O2DataConsumerCreateWithCFData(data);
   if(consumer==NULL)
    return NULL;
   O2ImageDestinationRef self=O2ImageDestinationCreateWithDataConsumer(consumer,type,imageCount,options);
   O2DataConsumerRelease(consumer);
   return self;
}

O2ImageDestinationRef O2ImageDestinationCreateWithDataConsumer(O2DataConsumerRef dataConsumer,CFStringRef type,size_t imageCount,CFDictionaryRef options) {
   if(dataConsumer==NULL || type==NULL)
    return NULL;
   O2ImageFileType fileType=fileTypeForUTI(type);
   if(fileType==O2ImageFileUnknown)
    return NULL;

   O2ImageDestinationRef self=NSAllocateObject([O2ImageDestination class],0,NULL);

    if (self) {
        
       self->_consumer=O2DataConsumerRetain(dataConsumer);
       self->_type=fileType;
       self->_imageCount=imageCount;
       self->_options=(options==NULL)?NULL:CFRetain(options);
       
       switch(self->_type){
       
        case O2ImageFileUnknown:
         break;
         
        case O2ImageFileTIFF:
         self->_encoder=O2TIFFEncoderCreate(self->_consumer);
         if(self->_encoder!=NULL)
          O2TIFFEncoderBegin(self->_encoder);
         break;

        case O2ImageFileBMP:
         break;

        case O2ImageFileGIF:
         break;

        case O2ImageFileJPEG:
    #ifdef LIBJPEG_PRESENT
         self->_encoder=O2JPGEncoderCreate(self->_consumer);
    #endif
         break;

        case O2ImageFilePNG:
         self->_encoder=O2PNGEncoderCreate(self->_consumer);
         break;

        case O2ImageFileJPEG2000:
         break;
       }
       if(self->_encoder==NULL) {
        if(self->_options!=NULL)
         CFRelease(self->_options);
        O2DataConsumerRelease(self->_consumer);
        [self dealloc];
        return NULL;
       }
    }
    
   return self;
}

O2ImageDestinationRef O2ImageDestinationCreateWithURL(CFURLRef url,CFStringRef type,size_t imageCount,CFDictionaryRef options) {
   if(url==NULL)
    return NULL;
   O2DataConsumerRef consumer=O2DataConsumerCreateWithURL(url);
   if(consumer==NULL)
    return NULL;
   O2ImageDestinationRef self=O2ImageDestinationCreateWithDataConsumer(consumer,type,imageCount,options);
   O2DataConsumerRelease(consumer);
   return self;
}

void O2ImageDestinationSetProperties(O2ImageDestinationRef self,CFDictionaryRef properties) {
   if(self==NULL)
    return;
   if(properties!=NULL)
    CFRetain(properties);
   if(self->_options!=NULL)
    CFRelease(self->_options);
   self->_options=properties;
}

void O2ImageDestinationAddImage(O2ImageDestinationRef self,O2ImageRef image,CFDictionaryRef properties) {
   if(self==NULL || image==NULL || self->_encoder==NULL)
    return;
   if(self->_imageCount>0)
    self->_imageCount--;
   
   CFDictionaryRef props=(properties!=NULL)?properties:self->_options;
   switch(self->_type){
   
    case O2ImageFileUnknown:
     break;
     
    case O2ImageFileTIFF:
     O2TIFFEncoderWriteImage(self->_encoder,image,props,(self->_imageCount==0)?YES:NO);
     break;

    case O2ImageFileBMP:
     break;

    case O2ImageFileGIF:
     break;

    case O2ImageFileJPEG:
#ifdef LIBJPEG_PRESENT
     O2JPGEncoderWriteImage(self->_encoder,image,props);
#endif
     break;

    case O2ImageFilePNG:
     O2PNGEncoderWriteImage(self->_encoder,image,props);
     break;

    case O2ImageFileJPEG2000:
     break;
   }
   
}

void O2ImageDestinationAddImageFromSource(O2ImageDestinationRef self,O2ImageSourceRef imageSource,size_t index,CFDictionaryRef properties) {
   if(self==NULL || imageSource==NULL)
    return;
   O2ImageRef image=O2ImageSourceCreateImageAtIndex(imageSource,index,NULL);
   if(image!=NULL) {
    O2ImageDestinationAddImage(self,image,properties);
    O2ImageRelease(image);
   }
}

bool O2ImageDestinationFinalize(O2ImageDestinationRef self) {
   if(self==NULL || self->_encoder==NULL)
    return FALSE;
   switch(self->_type){
   
    case O2ImageFileUnknown:
     return FALSE;
     
    case O2ImageFileTIFF:
     O2TIFFEncoderEnd(self->_encoder);
     O2TIFFEncoderDealloc(self->_encoder);
     self->_encoder=NULL;
     break;

    case O2ImageFileBMP:
     break;

    case O2ImageFileGIF:
     break;

    case O2ImageFileJPEG:
#ifdef LIBJPEG_PRESENT
     O2JPGEncoderDealloc(self->_encoder);
     self->_encoder=NULL;
#endif
     break;

    case O2ImageFilePNG:
     O2PNGEncoderDealloc(self->_encoder);
     self->_encoder=NULL;
     break;

    case O2ImageFileJPEG2000:
     break;
   }
	[self->_consumer release]; // This is needed so the consumer can finalize its work before we exit this function
	self->_consumer = nil;
   if (self->_options)
	   CFRelease(self->_options);
	self->_options = NULL;
	
   return TRUE;
}

@end
