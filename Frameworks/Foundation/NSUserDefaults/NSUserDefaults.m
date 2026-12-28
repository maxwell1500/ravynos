/* Copyright (c) 2006-2007 Christopher J. W. Lloyd

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */

#import <Foundation/NSUserDefaults.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSBundle.h>
#import <Foundation/NSData.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSString.h>
#import <Foundation/NSThread.h>
#import <Foundation/NSProcessInfo.h>
#import <Foundation/NSRaise.h>
#import <Foundation/NSThread-Private.h>
#import <Foundation/NSPlatform.h>
#import <Foundation/NSPersistantDomain.h>
#import <Foundation/NSRaiseException.h>
#import <Foundation/NSNotificationCenter.h>
#import <Foundation/NSException.h>
#import <Foundation/NSSet.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSPathUtilities.h>
#import <objc/runtime.h>
#include <unistd.h>
#include <langinfo.h>

static char kNSUserDefaultsVolatileDomainsKey;

NSString * const NSGlobalDomain=@"NSGlobalDomain";
NSString * const NSArgumentDomain=@"NSArgumentDomain";
NSString * const NSRegistrationDomain=@"NSRegistrationDomain";

NSString * const NSMonthNameArray=@"NSMonthNameArray";
NSString * const NSWeekDayNameArray=@"NSWeekDayNameArray";
NSString * const NSTimeFormatString=@"NSTimeFormatString";
NSString * const NSDateFormatString=@"NSDateFormatString";
NSString * const NSAMPMDesignation=@"NSAMPMDesignation";
NSString * const NSTimeDateFormatString=@"NSTimeDateFormatString";

NSString * const NSShortWeekDayNameArray=@"NSShortWeekDayNameArray";
NSString * const NSShortMonthNameArray=@"NSShortMonthNameArray";

NSString * const NSUserDefaultsDidChangeNotification=@"NSUserDefaultsDidChangeNotification";

@implementation NSUserDefaults

-(void)registerArgumentDefaults {
   NSMutableDictionary *reg=[NSMutableDictionary dictionary];
   NSArray             *args=[[NSProcessInfo processInfo] arguments];
   NSInteger                  i,count=[args count];

   for(i=1;i<count-1;i+=2){
    NSString *key=[args objectAtIndex:i];
    NSString *val=[args objectAtIndex:i+1];
    NSString *pval;

    if([key length]==0 || [key characterAtIndex:0]!='-')
     break;

    key=[key substringFromIndex:1];

    /* Only parse values that actually look like a property list.  Launch
     * arguments such as "-no-remote -foreground" pair a key with the next
     * flag; feeding "-foreground" to the vintage reader raises a
     * NSParseErrorException (logged even though it is caught here). */
    unichar first = [val length] ? [val characterAtIndex:0] : 0;
    if(first=='<' || first=='(' || first=='{' || first=='"' || first=='[') {
     NS_DURING
      pval=[val propertyList];
      if(pval==nil)
       pval=val;
     NS_HANDLER
      pval=val;
     NS_ENDHANDLER
    }
    else
     pval=val;

    [reg setObject:pval forKey:key];
   }

   [_domains setObject:reg forKey:NSArgumentDomain];
}

-(void)registerFoundationDefaults {
   NSDictionary *plist = [NSDictionary dictionaryWithObjectsAndKeys:
      [NSArray arrayWithObjects:@"AM", @"PM", nil], @"NSAMPMDesignation",
      @"%A, %B %d, %Y", @"NSDateFormatString",
      [NSArray arrayWithObjects:@"January", @"February", @"March", @"April", @"May", @"June", @"July", @"August", @"September", @"October", @"November", @"December", nil], @"NSMonthNameArray",
      [NSArray arrayWithObjects:@"Jan", @"Feb", @"Mar", @"Apr", @"May", @"Jun", @"Jul", @"Aug", @"Sep", @"Oct", @"Nov", @"Dec", nil], @"NSShortMonthNameArray",
      [NSArray arrayWithObjects:@"Sunday", @"Monday", @"Tuesday", @"Wednesday", @"Thursday", @"Friday", @"Saturday", nil], @"NSWeekDayNameArray",
      [NSArray arrayWithObjects:@"Sun", @"Mon", @"Tue", @"Wed", @"Thu", @"Fri", @"Sat", nil], @"NSShortWeekDayNameArray",
      @"%A, %B %d, %Y %H:%M:%S %Z", @"NSTimeDateFormatString",
      @"%H:%M:%S", @"NSTimeFormatString",
      @"~/Library/Preferences", @"NSUserDefaultsUserDirectory",
      nil];
   if(plist)
      [_domains setObject:plist forKey:@"Foundation"];
}

-(void)registerProcessNameDefaults {
   NSString *name = [[NSProcessInfo processInfo] processName];
   if(name == nil)
      name = @"default";

   NSPersistantDomain *domain = [[[NSPlatform currentPlatform] persistantDomainClass] persistantDomainWithName:name];
   if(domain)
      [_domains setObject:domain forKey:name];

   NSString *bundleId = [[NSBundle mainBundle] bundleIdentifier];
   if(bundleId != nil && [bundleId length] > 0) {
      NSString *sysPath = [NSString stringWithFormat:@"/Library/Preferences/%@.plist", bundleId];
      NSDictionary *sysPlist = [NSDictionary dictionaryWithContentsOfFile:sysPath];
      if(sysPlist != nil)
         [_domains setObject:sysPlist forKey:@"SystemApplication"];
   }
}

-init {
   _domains=[NSMutableDictionary new];
   _searchList=[[NSArray allocWithZone:NULL] initWithObjects:
      NSArgumentDomain,
      [[NSProcessInfo processInfo] processName],
      @"SystemApplication",
      NSGlobalDomain,
      NSRegistrationDomain,
     @"Foundation",
      nil];

   [[NSProcessInfo processInfo] environment];
   
   udtrace("UD-init-start\n");
   [self registerFoundationDefaults];
   udtrace("UD-registerFoundation done\n");
   [self registerArgumentDefaults];
   [self registerProcessNameDefaults];
   udtrace("UD-registerProcessName done\n");

    NSMutableDictionary *dict = [NSMutableDictionary new];
    [dict addEntriesFromDictionary:[_domains objectForKey:NSGlobalDomain]];
    [_domains setObject:dict forKey:NSGlobalDomain];
    
    [dict setObject:@[ @"Sunday", @"Monday", @"Tuesday", @"Wednesday", @"Thursday", @"Friday", @"Saturday" ] forKey:NSWeekDayNameArray];
    [dict setObject:@[ @"Sun", @"Mon", @"Tue", @"Wed", @"Thu", @"Fri", @"Sat" ] forKey:NSShortWeekDayNameArray];
    [dict setObject:@[ @"January", @"February", @"March", @"April", @"May", @"June", @"July", @"August", @"September", @"October", @"November", @"December" ] forKey:NSMonthNameArray];
    [dict setObject:@[ @"Jan", @"Feb", @"Mar", @"Apr", @"May", @"Jun", @"Jul", @"Aug", @"Sep", @"Oct", @"Nov", @"Dec" ] forKey:NSShortMonthNameArray];
    [dict setObject:@"%H:%M:%S" forKey:NSTimeFormatString];
    [dict setObject:@"%m/%d/%y" forKey:NSDateFormatString];
    [dict setObject:@"%a %b %e %H:%M:%S %Z %Y" forKey:NSTimeDateFormatString];
    [dict setObject:@[ @"AM", @"PM" ] forKey:NSAMPMDesignation];

   [_domains setObject:[NSMutableDictionary dictionary]
                forKey:NSRegistrationDomain];

   return self;
}

-initWithSuiteName:(NSString *)suiteName {
   /* The suite-specific persistent domain is not modelled here; the
    * standard domains still answer, which is enough for clients that use
    * a suite name to partition their own keys. */
   (void)suiteName;
   return [self init];
}

-(NSMutableSet *)_volatileDomainSet {
   NSMutableSet *set = objc_getAssociatedObject(self, &kNSUserDefaultsVolatileDomainsKey);
   if (set == nil) {
    set = [[NSMutableSet alloc] initWithObjects:NSArgumentDomain, NSRegistrationDomain, nil];
    objc_setAssociatedObject(self, &kNSUserDefaultsVolatileDomainsKey, set, OBJC_ASSOCIATION_RETAIN);
    [set release];
   }
   return set;
}

-initWithUser:(NSString *)user {
   (void)user;
   return [self init];
}
static void udtrace(const char *s)
{
	size_t n = 0;
	while (s[n]) n++;
	(void)write(2, s, n);
}

static NSUserDefaults* stdUserDefaults = nil;

+(NSUserDefaults *)standardUserDefaults {
	@synchronized(self) {
		if (nil == stdUserDefaults) {
			stdUserDefaults = [[NSUserDefaults alloc] init];
		}
	}
	return stdUserDefaults;
}

+(void)resetStandardUserDefaults {
   @synchronized(self) {
    [stdUserDefaults synchronize];
    [stdUserDefaults release];
    stdUserDefaults = nil;
   }
}

+ (BOOL)standardUserDefaultsAvailable
{
    return stdUserDefaults != nil;
}

-(void)addSuiteNamed:(NSString *)name {
   if (name == nil || [name length] == 0)
    return;
   if ([name isEqualToString:[[NSProcessInfo processInfo] processName]] ||
       [name isEqualToString:NSGlobalDomain])
    return;

   @synchronized(self) {
    if ([_domains objectForKey:name] == nil) {
     NSPersistantDomain *domain = [[[NSPlatform currentPlatform] persistantDomainClass] persistantDomainWithName:name];
     if (domain != nil)
      [_domains setObject:domain forKey:name];
    }
    if (![_searchList containsObject:name]) {
     NSMutableArray *updated = [_searchList mutableCopy];
     NSString *procName = [[NSProcessInfo processInfo] processName];
     NSUInteger idx = [updated indexOfObject:procName];
     if (idx != NSNotFound)
      [updated insertObject:name atIndex:idx + 1];
     else
      [updated insertObject:name atIndex:0];
     [_searchList release];
     _searchList = [[NSArray alloc] initWithArray:updated];
     [updated release];
    }
    [_dictionaryRep release];
    _dictionaryRep = nil;
   }
}

-(void)removeSuiteNamed:(NSString *)name {
   if (name == nil || [name length] == 0)
    return;

   @synchronized(self) {
    if ([_searchList containsObject:name]) {
     NSMutableArray *updated = [_searchList mutableCopy];
     [updated removeObject:name];
     [_searchList release];
     _searchList = [[NSArray alloc] initWithArray:updated];
     [updated release];
    }
    if (![name isEqualToString:NSArgumentDomain] &&
        ![name isEqualToString:NSRegistrationDomain] &&
        ![name isEqualToString:NSGlobalDomain] &&
        ![name isEqualToString:@"Foundation"] &&
        ![name isEqualToString:@"SystemApplication"] &&
        ![name isEqualToString:[[NSProcessInfo processInfo] processName]]) {
     [_domains removeObjectForKey:name];
    }
    [_dictionaryRep release];
    _dictionaryRep = nil;
   }
}

-(NSArray *)searchList {
   return _searchList;
}

-(void)setSearchList:(NSArray *)array {
	@synchronized(self) {
		[array retain];
	   [_searchList release];
	   _searchList=array;
	}
}

-(NSDictionary *)_buildDictionaryRep {
	NSMutableDictionary *result=[NSMutableDictionary dictionary];
	@synchronized(self) {
	   NSInteger                  i,count=[_searchList count];

	   for(i=0;i<count;i++){
		NSDictionary *domain=[_domains objectForKey:[_searchList objectAtIndex:i]];
		NSEnumerator *state=[domain keyEnumerator];
		id            key;

		while((key=[state nextObject])!=nil){
		 id value=[domain objectForKey:key];

	// NSPersistantDomain may return nil, addEntriesFromDictionary doesn't do that test
		 if(value!=nil)
		  [result setObject:value forKey:key];
		}
	   }
	}
   return result;
}

-(NSDictionary *)dictionaryRepresentation {
	NSDictionary* dictRep = nil;
	@synchronized(self) {
	   if(_dictionaryRep==nil)
		_dictionaryRep=[[self _buildDictionaryRep] retain];

		dictRep = _dictionaryRep;
	}
	return dictRep;
}

-(void)registerDefaults:(NSDictionary *)values {
	@synchronized(self) {
		[[_domains objectForKey:NSRegistrationDomain] addEntriesFromDictionary:values];
	}
}


-(NSArray *)volatileDomainNames {
   @synchronized(self) {
    return [[self _volatileDomainSet] allObjects];
   }
}

-(NSArray *)persistentDomainNames {
   @synchronized(self) {
    NSMutableArray *names = [NSMutableArray array];
    NSMutableSet *vol = [self _volatileDomainSet];
    NSEnumerator *e = [_domains keyEnumerator];
    NSString *key;
    while ((key = [e nextObject]) != nil) {
     if (![vol containsObject:key] &&
         ![key isEqualToString:@"Foundation"] &&
         ![key isEqualToString:@"SystemApplication"]) {
      [names addObject:key];
     }
    }
    if ([names count] == 0)
     return [NSArray arrayWithObject:[[NSProcessInfo processInfo] processName]];
    return names;
   }
}

-(NSDictionary *)volatileDomainForName:(NSString *)name {
   if (name == nil)
    return nil;
   @synchronized(self) {
    if (![[self _volatileDomainSet] containsObject:name])
     return nil;
    NSDictionary *dom = [_domains objectForKey:name];
    return (dom != nil) ? [NSDictionary dictionaryWithDictionary:dom] : nil;
   }
}

-(NSDictionary *)persistentDomainForName:(NSString *)name {
   NSMutableDictionary   *result=[NSMutableDictionary dictionary];
   NSPersistantDomain    *domain=[[[NSPlatform currentPlatform] persistantDomainClass] persistantDomainWithName:name];
   NSArray               *allKeys=[domain allKeys];
   NSInteger                    i,count=[allKeys count];

   for(i=0;i<count;i++){
    NSString *key=[allKeys objectAtIndex:i];
       id value = [domain objectForKey: key];
       if (value) {
           [result setObject:value forKey:key];
       }
   }

   return result;
}

-(void)setVolatileDomain:(NSDictionary *)domain
  forName:(NSString *)name {
   if (name == nil || domain == nil)
    return;
   @synchronized(self) {
    NSMutableDictionary *copy = [domain mutableCopy];
    [_domains setObject:copy forKey:name];
    [copy release];
    [[self _volatileDomainSet] addObject:name];
    if (![_searchList containsObject:name]) {
     NSMutableArray *updated = [_searchList mutableCopy];
     NSUInteger regIdx = [updated indexOfObject:NSRegistrationDomain];
     if (regIdx != NSNotFound)
      [updated insertObject:name atIndex:regIdx];
     else
      [updated addObject:name];
     [_searchList release];
     _searchList = [[NSArray alloc] initWithArray:updated];
     [updated release];
    }
    [_dictionaryRep release];
    _dictionaryRep = nil;
   }
}

-(void)setPersistentDomain:(NSDictionary *)domain
   forName:(NSString *)name {
   if (name == nil || domain == nil)
    return;
   @synchronized(self) {
    NSPersistantDomain *pDomain = [_domains objectForKey:name];
    if (pDomain == nil || ![pDomain isKindOfClass:[[NSPlatform currentPlatform] persistantDomainClass]]) {
     pDomain = [[[NSPlatform currentPlatform] persistantDomainClass] persistantDomainWithName:name];
     if (pDomain != nil)
      [_domains setObject:pDomain forKey:name];
    }
    if (pDomain != nil) {
     NSArray *existingKeys = [pDomain allKeys];
     NSEnumerator *ke = [existingKeys objectEnumerator];
     NSString *k;
     while ((k = [ke nextObject]) != nil)
      [pDomain removeObjectForKey:k];

     ke = [domain keyEnumerator];
     while ((k = [ke nextObject]) != nil) {
      id v = [domain objectForKey:k];
      if (v != nil)
       [pDomain setObject:v forKey:k];
     }
     if([pDomain respondsToSelector:@selector(synchronize)])
      [(id)pDomain synchronize];
    }
    [_dictionaryRep release];
    _dictionaryRep = nil;
    [[NSNotificationCenter defaultCenter] postNotificationName:NSUserDefaultsDidChangeNotification object:self];
   }
}


-(void)removeVolatileDomainForName:(NSString *)name {
   if (name == nil)
    return;
   @synchronized(self) {
    [[self _volatileDomainSet] removeObject:name];
    [_domains removeObjectForKey:name];
    if ([_searchList containsObject:name]) {
     NSMutableArray *updated = [_searchList mutableCopy];
     [updated removeObject:name];
     [_searchList release];
     _searchList = [[NSArray alloc] initWithArray:updated];
     [updated release];
    }
    [_dictionaryRep release];
    _dictionaryRep = nil;
   }
}

-(void)removePersistentDomainForName:(NSString *)name {
   if (name == nil)
    return;
   @synchronized(self) {
    NSPersistantDomain *pDomain = [_domains objectForKey:name];
    if (pDomain != nil && [pDomain isKindOfClass:[[NSPlatform currentPlatform] persistantDomainClass]]) {
     NSArray *existingKeys = [pDomain allKeys];
     NSEnumerator *ke = [existingKeys objectEnumerator];
     NSString *k;
     while ((k = [ke nextObject]) != nil)
      [pDomain removeObjectForKey:k];
     if([pDomain respondsToSelector:@selector(synchronize)])
      [(id)pDomain synchronize];
    }
    NSString *plistPath = [[[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences"]
                            stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"plist"];
    [[NSFileManager defaultManager] removeItemAtPath:plistPath error:NULL];
    if (![name isEqualToString:[[NSProcessInfo processInfo] processName]])
     [_domains removeObjectForKey:name];
    [_dictionaryRep release];
    _dictionaryRep = nil;
    [[NSNotificationCenter defaultCenter] postNotificationName:NSUserDefaultsDidChangeNotification object:self];
   }
}

-(BOOL)synchronize {
   NSMutableDictionary *p = [self persistantDomain];
   if(p)
      [p synchronize];

   /* Pick up values other processes wrote to the same domain: callers use
    * synchronize after a CODE_PREFS_CHANGED broadcast to reload state. */
   NSEnumerator *names=[_domains keyEnumerator];
   NSString     *name;

   while((name=[names nextObject])!=nil) {
    id domain=[_domains objectForKey:name];

    if([domain respondsToSelector:@selector(reload)])
     [domain reload];
   }

   [_dictionaryRep release];
   _dictionaryRep=nil;
   return YES;
}

-(NSMutableDictionary *)persistantDomain {
	NSMutableDictionary *dict = nil;
	@synchronized(self) {
		dict = [_domains objectForKey:[[NSProcessInfo processInfo] processName]];
		[[dict retain] autorelease];
	}
	return dict;
}

-objectForKey:(NSString *)defaultName {
	@synchronized(self) {
	   NSInteger i,count=[_searchList count];

	   for(i=0;i<count;i++){
		NSDictionary *domain=[_domains objectForKey:[_searchList objectAtIndex:i]];
		id            object=[domain objectForKey:defaultName];

		if(object!=nil)
		 return object;
	   }
	}
   return nil;
}

-(NSData *)dataForKey:(NSString *)defaultName {
   NSData *data=[self objectForKey:defaultName];

   return [data isKindOfClass:objc_lookUpClass("NSData")]?data:(NSData *)nil;
}

-(NSString *)stringForKey:(NSString *)defaultName {
   NSString *string=[self objectForKey:defaultName];

   return [string isKindOfClass:objc_lookUpClass("NSString")]?string:(NSString *)nil;
}

-(NSArray *)arrayForKey:(NSString *)defaultName {
   NSArray *array=[self objectForKey:defaultName];

   return [array isKindOfClass:objc_lookUpClass("NSArray")]?array:(NSArray *)nil;
}


-(NSDictionary *)dictionaryForKey:(NSString *)defaultName {
   NSDictionary *dictionary=[self objectForKey:defaultName];

   return [dictionary isKindOfClass:objc_lookUpClass("NSDictionary")]?dictionary:(NSDictionary *)nil;
}

-(NSArray *)stringArrayForKey:(NSString *)defaultName {
   NSArray *array=[self objectForKey:defaultName];
   NSInteger      count;

   if(![array isKindOfClass:objc_lookUpClass("NSArray")])
    return nil;

   count=[array count];
   while(--count>=0)
    if(![[array objectAtIndex:count] isKindOfClass:objc_lookUpClass("NSString")])
     return nil;

   return array;
}


-(BOOL)boolForKey:(NSString *)defaultName {
   id object=[self objectForKey:defaultName];

   if([object isKindOfClass:[NSNumber class]] || [object isKindOfClass:[NSString class]])
    return [object boolValue];
   
   return NO;
}

-(NSInteger)integerForKey:(NSString *)defaultName {
   id number=[self objectForKey:defaultName];

   return [number isKindOfClass:objc_lookUpClass("NSString")]?[(NSString *)number intValue]:
     ([number isKindOfClass:objc_lookUpClass("NSNumber")]?[(NSNumber *)number intValue]:0);
}


-(float)floatForKey:(NSString *)defaultName {
   id number=[self objectForKey:defaultName];

   return [number isKindOfClass:objc_lookUpClass("NSString")]?[(NSString *)number floatValue]:
     ([number isKindOfClass:objc_lookUpClass("NSNumber")]?[(NSNumber *)number floatValue]:0.0);

}

-(double)doubleForKey:(NSString *)defaultName {
	id number=[self objectForKey:defaultName];
	
	return [number isKindOfClass:objc_lookUpClass("NSString")]?[(NSString *)number doubleValue]:
	([number isKindOfClass:objc_lookUpClass("NSNumber")]?[(NSNumber *)number doubleValue]:0.0);
	
}

-(void)setObject:value forKey:(NSString *)key {
	@synchronized(self) {
        // We'll remove from the persistant domain the values that are equal to the registered one
        // Cocoa does that - even if the method documentation says nothing about it
        if ([value isEqual:[[_domains objectForKey:NSRegistrationDomain] objectForKey:key]]) {
            value = nil;
        }
        if (value) {
            [[self persistantDomain] setObject:value forKey:key];
        } else {
            [[self persistantDomain] removeObjectForKey:key];
        }
	   [_dictionaryRep autorelease];
	   _dictionaryRep=nil;
	   
	   [[NSNotificationCenter defaultCenter] postNotificationName:NSUserDefaultsDidChangeNotification object:self];
	}
}

-(void)setBool:(BOOL)value forKey:(NSString *)defaultName {
   [self setObject:value?@"YES":@"NO" forKey:defaultName];
}

-(void)setInteger:(NSInteger)value forKey:(NSString *)defaultName {
   [self setObject:[NSNumber numberWithInteger:value] forKey:defaultName];
}

-(void)setFloat:(float)value forKey:(NSString *)defaultName {
   [self setObject:[NSNumber numberWithFloat:value] forKey:defaultName];
}

-(void)setDouble:(double)value forKey:(NSString *)defaultName {
	[self setObject:[NSNumber numberWithDouble:value] forKey:defaultName];
}

-(void)removeObjectForKey:(NSString *)key {
	@synchronized(self) {
	   [[self persistantDomain] removeObjectForKey:key];
	   
	   [[NSNotificationCenter defaultCenter] postNotificationName:NSUserDefaultsDidChangeNotification object:self];
	}
}

-(BOOL)objectIsForcedForKey:(NSString *)key {
   (void)key;
   return NO;
}

-(BOOL)objectIsForcedForKey:(NSString *)key inDomain:(NSString *)domain {
   (void)key;
   (void)domain;
   return NO;
}

@end
