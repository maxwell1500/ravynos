#import <Foundation/NSTextCheckingResult.h>
#import <Foundation/NSRaise.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSString.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSTimeZone.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSOrthography.h>

NSString * const NSTextCheckingNameKey = @"Name";
NSString * const NSTextCheckingJobTitleKey = @"JobTitle";
NSString * const NSTextCheckingOrganizationKey = @"Organization";
NSString * const NSTextCheckingStreetKey = @"Street";
NSString * const NSTextCheckingCityKey = @"City";
NSString * const NSTextCheckingStateKey = @"State";
NSString * const NSTextCheckingZIPKey = @"ZIP";
NSString * const NSTextCheckingCountryKey = @"Country";
NSString * const NSTextCheckingPhoneKey = @"Phone";

static NSString * const kAddressComponentsKey = @"addressComponents";
static NSString * const kReplacementStringKey = @"replacementString";
static NSString * const kDateKey = @"date";
static NSString * const kTimeZoneKey = @"timeZone";
static NSString * const kDurationKey = @"duration";
static NSString * const kGrammarDetailsKey = @"grammarDetails";
static NSString * const kURLKey = @"URL";
static NSString * const kOrthographyKey = @"orthography";

@implementation NSTextCheckingResult

-initWithResultType:(NSTextCheckingType)resultType range:(NSRange)range properties:(NSDictionary *)properties {
   _resultType=resultType;
   _range=range;
   _properties=[properties copy];
   return self;
}

-initWithResultType:(NSTextCheckingType)resultType range:(NSRange)range property:property name:(NSString *)name {
   NSDictionary *properties=(property!=nil && name!=nil)?[NSDictionary dictionaryWithObject:property forKey:name]:nil;

   return [self initWithResultType:resultType range:range properties:properties];
}

-(void)dealloc {
   [_properties release];
   [super dealloc];
}

+(NSTextCheckingResult *)addressCheckingResultWithRange:(NSRange)range components:(NSDictionary *)components {
   NSDictionary *copied=(components!=nil)?[[components copy] autorelease]:nil;
   return [[[self alloc] initWithResultType:NSTextCheckingTypeAddress range:range property:copied name:kAddressComponentsKey] autorelease];
}

+(NSTextCheckingResult *)correctionCheckingResultWithRange:(NSRange)range replacementString:(NSString *)replacement {
   NSDictionary *props=(replacement!=nil)?[NSDictionary dictionaryWithObject:[[replacement copy] autorelease] forKey:kReplacementStringKey]:nil;
   return [[[self alloc] initWithResultType:NSTextCheckingTypeCorrection range:range properties:props] autorelease];
}

+(NSTextCheckingResult *)dashCheckingResultWithRange:(NSRange)range replacementString:(NSString *)replacement {
   NSDictionary *props=(replacement!=nil)?[NSDictionary dictionaryWithObject:[[replacement copy] autorelease] forKey:kReplacementStringKey]:nil;
   return [[[self alloc] initWithResultType:NSTextCheckingTypeDash range:range properties:props] autorelease];
}

+(NSTextCheckingResult *)dateCheckingResultWithRange:(NSRange)range date:(NSDate *)date {
   return [[[self alloc] initWithResultType:NSTextCheckingTypeDate range:range property:date name:kDateKey] autorelease];
}

+(NSTextCheckingResult *)dateCheckingResultWithRange:(NSRange)range date:(NSDate *)date timeZone:(NSTimeZone *)timeZone duration:(NSTimeInterval)duration {
   NSMutableDictionary *props=[NSMutableDictionary dictionary];
   if(date!=nil)
    [props setObject:date forKey:kDateKey];
   if(timeZone!=nil)
    [props setObject:timeZone forKey:kTimeZoneKey];
   [props setObject:[NSNumber numberWithDouble:duration] forKey:kDurationKey];
   return [[[self alloc] initWithResultType:NSTextCheckingTypeDate range:range properties:props] autorelease];
}

+(NSTextCheckingResult *)grammarCheckingResultWithRange:(NSRange)range details:(NSArray *)details {
   NSArray *copied=(details!=nil)?[[details copy] autorelease]:nil;
   return [[[self alloc] initWithResultType:NSTextCheckingTypeGrammar range:range property:copied name:kGrammarDetailsKey] autorelease];
}

+(NSTextCheckingResult *)linkCheckingResultWithRange:(NSRange)range URL:(NSURL *)url {
   return [[[self alloc] initWithResultType:NSTextCheckingTypeLink range:range property:url name:kURLKey] autorelease];
}

+(NSTextCheckingResult *)orthographyCheckingResultWithRange:(NSRange)range orthography:(NSOrthography *)orthography {
   return [[[self alloc] initWithResultType:NSTextCheckingTypeOrthography range:range property:orthography name:kOrthographyKey] autorelease];
}

+(NSTextCheckingResult *)quoteCheckingResultWithRange:(NSRange)range replacementString:(NSString *)replacement {
   NSDictionary *props=(replacement!=nil)?[NSDictionary dictionaryWithObject:[[replacement copy] autorelease] forKey:kReplacementStringKey]:nil;
   return [[[self alloc] initWithResultType:NSTextCheckingTypeQuote range:range properties:props] autorelease];
}

+(NSTextCheckingResult *)replacementCheckingResultWithRange:(NSRange)range replacementString:(NSString *)replacement {
   NSDictionary *props=(replacement!=nil)?[NSDictionary dictionaryWithObject:[[replacement copy] autorelease] forKey:kReplacementStringKey]:nil;
   return [[[self alloc] initWithResultType:NSTextCheckingTypeReplacement range:range properties:props] autorelease];
}

+(NSTextCheckingResult *)spellCheckingResultWithRange:(NSRange)range {
   return [[[self alloc] initWithResultType:NSTextCheckingTypeSpelling range:range properties:nil] autorelease];
}

-(NSDictionary *)addressComponents {
   return [_properties objectForKey:kAddressComponentsKey];
}

-(NSDate *)date {
   return [_properties objectForKey:kDateKey];
}

-(NSTimeInterval)duration {
   return [[_properties objectForKey:kDurationKey] doubleValue];
}

-(NSArray *)grammarDetails {
   return [_properties objectForKey:kGrammarDetailsKey];
}

-(NSOrthography *)orthography {
   return [_properties objectForKey:kOrthographyKey];
}

-(NSRange)range {
   return _range;
}

-(NSString *)replacementString {
   return [_properties objectForKey:kReplacementStringKey];
}

-(NSTextCheckingType)resultType {
   return _resultType;
}

-(NSTimeZone *)timeZone {
   return [_properties objectForKey:kTimeZoneKey];
}

-(NSURL *)URL {
   return [_properties objectForKey:kURLKey];
}

@end
