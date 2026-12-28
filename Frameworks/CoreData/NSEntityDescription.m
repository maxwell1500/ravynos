/* Copyright (c) 2008 Dan Knapp

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import "NSEntityDescription-Private.h"
#import <CoreData/NSManagedObjectContext.h>
#import <CoreData/NSManagedObjectModel.h>
#import <CoreData/NSPersistentStoreCoordinator.h>
#import <CoreData/NSPropertyDescription.h>
#import <CoreData/NSAttributeDescription.h>
#import <CoreData/NSRelationshipDescription.h>
#import <CoreData/NSManagedObject.h>
#import <Foundation/NSKeyedUnarchiver.h>
#import <Foundation/NSException.h>
#import <objc/runtime.h>
#import <ctype.h>
#import <string.h>
#import <stdint.h>

@interface NSPropertyDescription (CoreDataInternal)
- (void)_setEntity:(NSEntityDescription *)entity;
@end

@implementation NSEntityDescription

static id getValue(id self, SEL selector) {
    NSPropertyDescription *property = [[self entity] _propertyForSelector:selector];
    return [self valueForKey:[property name]];
}

static void setValue(id self, SEL selector, id newValue) {
    NSPropertyDescription *property = [[self entity] _propertyForSelector:selector];
    [self setValue:newValue forKey:[property name]];
}

static void addObject(id self, SEL selector, id value) {
    NSPropertyDescription *property = [[self entity] _propertyForSelector:selector];
    NSMutableSet *set = [self mutableSetValueForKey:[property name]];
    [set addObject:value];
}

static void removeObject(id self, SEL selector, id value) {
    NSPropertyDescription *property = [[self entity] _propertyForSelector:selector];
    NSMutableSet *set = [self mutableSetValueForKey:[property name]];
    [set removeObject:value];
}

static void addObjectSet(id self, SEL selector, NSSet *values) {
    NSPropertyDescription *property = [[self entity] _propertyForSelector:selector];
    NSMutableSet *set = [self mutableSetValueForKey:[property name]];
    [set unionSet:values];
}

static void removeObjectSet(id self, SEL selector, NSSet *values) {
    NSPropertyDescription *property = [[self entity] _propertyForSelector:selector];
    NSMutableSet *set = [self mutableSetValueForKey:[property name]];
    [set minusSet:values];
}

id keyObjectForSelector(SEL selector) {
    return NSStringFromSelector(selector);
}

static void appendMethodToList(Class class, NSString *selectorName, IMP imp, const char *types, SEL *selectorp) {
    SEL selector = NSSelectorFromString(selectorName);
    if (class != Nil && selector != NULL)
        class_addMethod(class, selector, imp, types);
    *selectorp = selector;
}

- (void)_registerPropertyAccessors {
    if (_selectorPropertyMap == nil)
        _selectorPropertyMap = [[NSMutableDictionary alloc] init];
    else
        [_selectorPropertyMap removeAllObjects];

    Class class = _className ? NSClassFromString(_className) : Nil;

    for (NSPropertyDescription *property in [_properties allValues]) {
        NSString *propertyName = [property name];
        if ([propertyName length] == 0)
            continue;

        NSString *upperName = [[[propertyName substringToIndex:1] uppercaseString]
            stringByAppendingString:[propertyName substringFromIndex:1]];
        SEL selector;

        appendMethodToList(class, propertyName, (IMP)getValue, "@@:", &selector);
        [_selectorPropertyMap setObject:property forKey:keyObjectForSelector(selector)];

        appendMethodToList(class, [NSString stringWithFormat:@"set%@:", upperName], (IMP)setValue, "v@:@", &selector);
        [_selectorPropertyMap setObject:property forKey:keyObjectForSelector(selector)];

        if ([property isKindOfClass:[NSRelationshipDescription class]]) {
            NSRelationshipDescription *relationship = (NSRelationshipDescription *)property;

            if ([relationship isToMany]) {
                appendMethodToList(class, [NSString stringWithFormat:@"add%@Object:", upperName], (IMP)addObject, "v@:@", &selector);
                [_selectorPropertyMap setObject:property forKey:keyObjectForSelector(selector)];

                appendMethodToList(class, [NSString stringWithFormat:@"remove%@Object:", upperName], (IMP)removeObject, "v@:@", &selector);
                [_selectorPropertyMap setObject:property forKey:keyObjectForSelector(selector)];

                appendMethodToList(class, [NSString stringWithFormat:@"add%@:", upperName], (IMP)addObjectSet, "v@:@", &selector);
                [_selectorPropertyMap setObject:property forKey:keyObjectForSelector(selector)];

                appendMethodToList(class, [NSString stringWithFormat:@"remove%@:", upperName], (IMP)removeObjectSet, "v@:@", &selector);
                [_selectorPropertyMap setObject:property forKey:keyObjectForSelector(selector)];
            }
        }
    }
}

- (void)_setSuperentity:(NSEntityDescription *)superentity {
    _superentity = superentity;
}

- (id)init {
    if ((self = [super init]) == nil)
        return nil;

    _properties = [[NSMutableDictionary alloc] init];
    _subentities = [[NSMutableDictionary alloc] init];
    _selectorPropertyMap = [[NSMutableDictionary alloc] init];
    _isAbstract = NO;
    _hasBeenInstantiated = NO;
    return self;
}

- (void)dealloc {
    [_className release];
    [_name release];
    [_properties release];
    [_subentities release];
    [_userInfo release];
    [_versionHashModifier release];
    [_selectorPropertyMap release];
    [super dealloc];
}

- (id)initWithCoder:(NSCoder *)coder {
    if (![coder allowsKeyedCoding]) {
        [NSException raise:NSInvalidArgumentException format:@"%@ can not initWithCoder:%@", object_getClass(self), [coder class]];
        return nil;
    }
    if ((self = [super init]) == nil)
        return nil;

    _className = [[coder decodeObjectForKey:@"NSClassNameForEntity"] retain];
    _name = [[coder decodeObjectForKey:@"NSEntityName"] retain];
    _model = [coder decodeObjectForKey:@"NSManagedObjectModel"];
    _properties = [[coder decodeObjectForKey:@"NSProperties"] mutableCopy];
    if (_properties == nil)
        _properties = [[NSMutableDictionary alloc] init];
    _subentities = [[coder decodeObjectForKey:@"NSSubentities"] mutableCopy];
    if (_subentities == nil)
        _subentities = [[NSMutableDictionary alloc] init];
    _superentity = [coder decodeObjectForKey:@"NSSuperentity"];
    _userInfo = [[coder decodeObjectForKey:@"NSUserInfo"] retain];
    _versionHashModifier = [[coder decodeObjectForKey:@"NSVersionHashModifier"] retain];
    _isAbstract = [coder decodeBoolForKey:@"NSIsAbstract"];

    _selectorPropertyMap = [[NSMutableDictionary alloc] init];
    _hasBeenInstantiated = NO;

    for (NSPropertyDescription *property in [_properties allValues])
        [property _setEntity:self];

    [self _registerPropertyAccessors];
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    if (![coder allowsKeyedCoding]) {
        [NSException raise:NSInvalidArgumentException format:@"%@ can not encodeWithCoder:%@", object_getClass(self), [coder class]];
        return;
    }

    if (_className != nil)
        [coder encodeObject:_className forKey:@"NSClassNameForEntity"];
    if (_name != nil)
        [coder encodeObject:_name forKey:@"NSEntityName"];
    if (_model != nil)
        [coder encodeConditionalObject:_model forKey:@"NSManagedObjectModel"];
    if (_properties != nil)
        [coder encodeObject:_properties forKey:@"NSProperties"];
    if (_subentities != nil)
        [coder encodeObject:_subentities forKey:@"NSSubentities"];
    if (_superentity != nil)
        [coder encodeConditionalObject:_superentity forKey:@"NSSuperentity"];
    if (_userInfo != nil)
        [coder encodeObject:_userInfo forKey:@"NSUserInfo"];
    if (_versionHashModifier != nil)
        [coder encodeObject:_versionHashModifier forKey:@"NSVersionHashModifier"];
    [coder encodeBool:_isAbstract forKey:@"NSIsAbstract"];
}

- (id)copyWithZone:(NSZone *)zone {
    NSEntityDescription *copy = [[[self class] allocWithZone:zone] init];
    if (copy == nil)
        return nil;

    copy->_className = [_className copy];
    copy->_name = [_name copy];
    copy->_model = nil;
    copy->_superentity = nil;
    copy->_userInfo = [_userInfo copyWithZone:zone];
    copy->_versionHashModifier = [_versionHashModifier copyWithZone:zone];
    copy->_isAbstract = _isAbstract;
    copy->_hasBeenInstantiated = NO;

    NSMutableArray *copiedProps = [NSMutableArray arrayWithCapacity:[_properties count]];
    for (NSPropertyDescription *prop in [_properties allValues]) {
        NSPropertyDescription *propCopy = [[prop copyWithZone:zone] autorelease];
        if (propCopy != nil)
            [copiedProps addObject:propCopy];
    }
    [copy setProperties:copiedProps];

    NSMutableArray *copiedSubs = [NSMutableArray arrayWithCapacity:[_subentities count]];
    for (NSEntityDescription *sub in [_subentities allValues]) {
        NSEntityDescription *subCopy = [[sub copyWithZone:zone] autorelease];
        if (subCopy != nil)
            [copiedSubs addObject:subCopy];
    }
    [copy setSubentities:copiedSubs];

    return copy;
}

- (NSUInteger)hash {
    return [_name hash] ^ [_className hash] ^ (_isAbstract ? 1U : 0U) ^ [_properties count];
}

- (BOOL)isEqual:(id)object {
    if (object == self)
        return YES;
    if (![object isKindOfClass:[NSEntityDescription class]])
        return NO;

    NSEntityDescription *other = (NSEntityDescription *)object;
    if (_name != other->_name && ![_name isEqualToString:other->_name])
        return NO;
    NSString *myClass = [self managedObjectClassName];
    NSString *otherClass = [other managedObjectClassName];
    if (myClass != otherClass && ![myClass isEqualToString:otherClass])
        return NO;
    if (_isAbstract != other->_isAbstract)
        return NO;
    if (_userInfo != other->_userInfo && ![_userInfo isEqualToDictionary:other->_userInfo])
        return NO;
    if (_versionHashModifier != other->_versionHashModifier &&
        ![_versionHashModifier isEqual:other->_versionHashModifier])
        return NO;

    NSDictionary *myProps = [self propertiesByName];
    NSDictionary *otherProps = [other propertiesByName];
    if (myProps != otherProps && ![myProps isEqualToDictionary:otherProps])
        return NO;

    NSDictionary *mySubs = [self subentitiesByName];
    NSDictionary *otherSubs = [other subentitiesByName];
    if (mySubs != otherSubs && ![mySubs isEqualToDictionary:otherSubs])
        return NO;

    return YES;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<NSEntityDescription %@>", _name];
}

- (NSPropertyDescription *)_propertyForSelector:(SEL)selector {
    id keyObject = keyObjectForSelector(selector);
    NSEntityDescription *entity;

    for (entity = self; entity; entity = [entity superentity]) {
        NSPropertyDescription *result = [entity->_selectorPropertyMap objectForKey:keyObject];
        if (result)
            return result;
    }
    return nil;
}

- (BOOL)_hasBeenInstantiated {
    return _hasBeenInstantiated;
}

+ (NSEntityDescription *)entityForName:(NSString *)entityName inManagedObjectContext:(NSManagedObjectContext *)context {
    NSDictionary *entities = [[[context persistentStoreCoordinator] managedObjectModel] entitiesByName];
    return [entities objectForKey:entityName];
}

+ (id)insertNewObjectForEntityForName:(NSString *)entityName inManagedObjectContext:(NSManagedObjectContext *)context {
    NSEntityDescription *entity = [self entityForName:entityName inManagedObjectContext:context];
    if (entity == nil)
        return nil;

    NSString *className = [entity managedObjectClassName];
    Class class = className ? NSClassFromString(className) : Nil;

    if (class == Nil) {
        NSLog(@"Unable to find class %@ specified by entity %@ in the runtime", className, [entity name]);
        class = [NSManagedObject class];
    }

    return [[[class alloc] initWithEntity:entity insertIntoManagedObjectContext:context] autorelease];
}

- (NSManagedObjectModel *)managedObjectModel {
    return _model;
}

- (NSString *)name {
    return _name;
}

- (BOOL)isAbstract {
    return _isAbstract;
}

- (NSString *)managedObjectClassName {
    if (_className == nil)
        return @"NSManagedObject";

    return _className;
}

- (NSArray *)properties {
    return _properties ? [_properties allValues] : [NSArray array];
}

- (NSArray *)subentities {
    return _subentities ? [_subentities allValues] : [NSArray array];
}

- (NSDictionary *)userInfo {
    return _userInfo;
}

- (NSString *)versionHashModifier {
    return _versionHashModifier;
}

- (void)setName:(NSString *)value {
    if (_hasBeenInstantiated) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }

    value = [value copy];
    [_name release];
    _name = value;
}

- (void)setAbstract:(BOOL)value {
    if (_hasBeenInstantiated) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }

    _isAbstract = value;
}

- (void)setManagedObjectClassName:(NSString *)value {
    if (_hasBeenInstantiated) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }

    value = [value copy];
    [_className release];
    _className = value;
    [self _registerPropertyAccessors];
}

- (void)setProperties:(NSArray *)value {
    if (_hasBeenInstantiated) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }

    if (_properties == nil)
        _properties = [[NSMutableDictionary alloc] init];
    else {
        for (NSPropertyDescription *oldProp in [_properties allValues])
            [oldProp _setEntity:nil];
        [_properties removeAllObjects];
    }

    for (NSPropertyDescription *prop in value) {
        NSString *propName = [prop name];
        if (propName != nil) {
            [prop _setEntity:self];
            [_properties setObject:prop forKey:propName];
        }
    }

    [self _registerPropertyAccessors];
}

- (void)setSubentities:(NSArray *)value {
    if (_hasBeenInstantiated) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }

    if (_subentities == nil)
        _subentities = [[NSMutableDictionary alloc] init];
    else {
        for (NSEntityDescription *oldSub in [_subentities allValues])
            [oldSub _setSuperentity:nil];
        [_subentities removeAllObjects];
    }

    for (NSEntityDescription *sub in value) {
        NSString *subName = [sub name];
        if (subName != nil) {
            [sub _setSuperentity:self];
            [_subentities setObject:sub forKey:subName];
        }
    }
}

- (void)setUserInfo:(NSDictionary *)value {
    if (_hasBeenInstantiated) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }

    value = [value copy];
    [_userInfo release];
    _userInfo = value;
}

- (void)setVersionHashModifier:(NSString *)value {
    if (_hasBeenInstantiated) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }

    value = [value copy];
    [_versionHashModifier release];
    _versionHashModifier = value;
}

- (NSEntityDescription *)superentity {
    return _superentity;
}

- (NSDictionary *)subentitiesByName {
    return _subentities ? [NSDictionary dictionaryWithDictionary:_subentities] : [NSDictionary dictionary];
}

- (NSDictionary *)attributesByName {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];

    for (NSPropertyDescription *check in [_properties allValues]) {
        if ([check isKindOfClass:[NSAttributeDescription class]])
            [result setObject:check forKey:[check name]];
    }

    return result;
}

- (NSDictionary *)propertiesByName {
    return _properties ? [NSDictionary dictionaryWithDictionary:_properties] : [NSDictionary dictionary];
}

- (NSDictionary *)relationshipsByName {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];

    for (NSPropertyDescription *check in [_properties allValues]) {
        if ([check isKindOfClass:[NSRelationshipDescription class]])
            [result setObject:check forKey:[check name]];
    }

    return result;
}

- (NSArray *)relationshipsWithDestinationEntity:(NSEntityDescription *)entity {
    NSMutableArray *result = [NSMutableArray array];

    for (NSPropertyDescription *check in [_properties allValues]) {
        if ([check isKindOfClass:[NSRelationshipDescription class]]) {
            NSRelationshipDescription *rel = (NSRelationshipDescription *)check;
            if ([[rel destinationEntity] isEqual:entity])
                [result addObject:rel];
        }
    }

    return result;
}

- (BOOL)_isKindOfEntity:(NSEntityDescription *)other {
    NSEntityDescription *check = self;

    for (; check != nil; check = check->_superentity)
        if (check == other)
            return YES;

    return NO;
}

@end
