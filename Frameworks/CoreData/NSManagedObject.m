/* Copyright (c) 2008 Dan Knapp

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import <CoreData/NSManagedObject.h>
#import "NSManagedObjectID-Private.h"
#import "NSManagedObjectContext-Private.h"
#import "NSEntityDescription-Private.h"
#import <CoreData/NSAttributeDescription.h>
#import <CoreData/NSRelationshipDescription.h>
#import <CoreData/NSAtomicStoreCacheNode.h>
#import <Foundation/NSError.h>
#import <Foundation/NSKeyValueObserving.h>
#import <Foundation/NSNull.h>
#import <Foundation/NSPredicate.h>
#import <objc/runtime.h>
#import "NSManagedObjectSet.h"
#import "NSManagedObjectSetEnumerator.h"
#import "NSManagedObjectMutableSet.h"

enum {
    CDValidationError = 1550,
    CDValidationMultipleErrorsError = 1560,
    CDValidationMissingMandatoryPropertyError = 1570,
    CDValidationRelationshipExceedsMaximumCountError = 1580,
    CDValidationRelationshipLesserThanMinimumCountError = 1590,
    CDValidationRelationshipDeniedDeleteError = 1600
};

@implementation NSManagedObject

- (id)init {
    NSLog(@"Error - can't initialize an NSManagedObject with -init");
    [self release];
    return nil;
}

- (id)initWithObjectID:(NSManagedObjectID *)objectID managedObjectContext:(NSManagedObjectContext *)context {
    NSEntityDescription *entity = [objectID entity];
    NSString *className = [entity managedObjectClassName];
    Class class = className ? NSClassFromString(className) : Nil;

    if (class == Nil) {
        NSLog(@"Unable to find class %@ specified by entity %@ in the runtime, using NSManagedObject,objectID=%@",
              className, [entity name], objectID);
        class = [NSManagedObject class];
    }

    [super dealloc];
    self = [class allocWithZone:NULL];

    _objectID = [objectID copy];
    _context = context;
    _committedValues = nil;
    _changedValues = [[NSMutableDictionary alloc] init];
    _isInserted = NO;
    _isUpdated = NO;
    _isDeleted = NO;
    _isFault = YES;
    _observationInfo = NULL;
    return self;
}

- (id)initWithEntity:(NSEntityDescription *)entity insertIntoManagedObjectContext:(NSManagedObjectContext *)context {
    NSManagedObjectID *objectID = [[[NSManagedObjectID alloc] initWithEntity:entity] autorelease];

    if ((self = [self initWithObjectID:objectID managedObjectContext:context]) == nil)
        return nil;

    _isFault = NO;
    _isInserted = (context != nil);

    NSDictionary *attributes = [entity attributesByName];
    NSEnumerator *state = [attributes keyEnumerator];
    NSString *key;

    while ((key = [state nextObject]) != nil) {
        id object = [attributes objectForKey:key];
        id value = [object defaultValue];

        if (value != nil)
            [self setPrimitiveValue:value forKey:key];
    }

    [self awakeFromInsert];

    if (context != nil)
        [context insertObject:self];

    return self;
}

- (void)dealloc {
    [self didTurnIntoFault];

    [_objectID release];
    [_committedValues release];
    [_changedValues release];
    [super dealloc];
}

- (NSUInteger)hash {
    return [_objectID hash];
}

- (BOOL)isEqual:(id)otherX {
    if (![otherX isKindOfClass:[NSManagedObject class]])
        return NO;

    NSManagedObject *other = otherX;
    return [_objectID isEqual:other->_objectID];
}

- (NSEntityDescription *)entity {
    return [_objectID entity];
}

- (NSManagedObjectID *)objectID {
    return _objectID;
}

- (id)self {
    return self;
}

- (NSManagedObjectContext *)managedObjectContext {
    return _context;
}

- (BOOL)isInserted {
    return _isInserted;
}

- (BOOL)isUpdated {
    return _isUpdated;
}

- (BOOL)isDeleted {
    return _isDeleted;
}

- (BOOL)isFault {
    return _isFault;
}

- (void)_setInserted:(BOOL)flag {
    _isInserted = flag;
}

- (void)_setUpdated:(BOOL)flag {
    _isUpdated = flag;
}

- (void)_setDeleted:(BOOL)flag {
    _isDeleted = flag;
}

- (void)_setFault:(BOOL)flag {
    _isFault = flag;
}

- (void)_clearCommittedValues {
    [_committedValues release];
    _committedValues = nil;
}

- (void)_revertChanges {
    [_changedValues removeAllObjects];
    _isUpdated = NO;
    _isDeleted = NO;
}

- (void)_didSaveResetState {
    _isInserted = NO;
    _isUpdated = NO;
    _isDeleted = NO;
    [_committedValues release];
    _committedValues = nil;
    [_changedValues removeAllObjects];
    [self didSave];
}

- (void)_detachFromContext {
    _context = nil;
}

- (void)_materializeFaultIfNeeded {
    if (_isFault && _context != nil && ![[self objectID] isTemporaryID]) {
        [self _committedValues];
        _isFault = NO;
        [self awakeFromFetch];
    }
}

- (BOOL)hasFaultForRelationshipNamed:(NSString *)key {
    NSRelationshipDescription *rel = [[[self entity] relationshipsByName] objectForKey:key];
    if (rel == nil)
        return NO;
    if (_isInserted || [[self objectID] isTemporaryID])
        return NO;
    if (_isFault)
        return YES;
    if ([_changedValues objectForKey:key] != nil)
        return NO;
    if (![rel isToMany]) {
        id targetID = [self primitiveValueForKey:key];
        if ([targetID isKindOfClass:[NSManagedObjectID class]] && _context != nil) {
            NSManagedObject *target = [_context objectRegisteredForID:targetID];
            if (target == nil || [target isFault])
                return YES;
        }
    }
    return NO;
}

- (void)awakeFromFetch {
}

- (void)awakeFromInsert {
}

- (NSDictionary *)changedValues {
    return [NSDictionary dictionaryWithDictionary:_changedValues];
}

- (NSDictionary *)_committedValues {
    if ([[self objectID] isTemporaryID])
        return nil;

    if (_committedValues == nil) {
        NSAtomicStoreCacheNode *node = [_context _cacheNodeForObjectID:[self objectID]];
        NSDictionary *propertyCache = [node propertyCache];
        NSMutableDictionary *storedValues = [[NSMutableDictionary alloc] init];

        NSArray *properties = [[self entity] properties];

        for (NSPropertyDescription *property in properties) {
            NSString *name = [property name];

            if ([property isKindOfClass:[NSAttributeDescription class]]) {
                id value = [propertyCache objectForKey:name];
                if (value != nil)
                    [storedValues setObject:value forKey:name];
            } else if ([property isKindOfClass:[NSRelationshipDescription class]]) {
                NSRelationshipDescription *relationship = (NSRelationshipDescription *)property;
                id indirectValue = [propertyCache objectForKey:name];

                if (indirectValue != nil) {
                    id value;

                    if (![relationship isToMany]) {
                        value = [indirectValue objectID];
                    } else {
                        value = [NSMutableSet set];
                        for (NSAtomicStoreCacheNode *relNode in indirectValue)
                            [value addObject:[relNode objectID]];
                    }

                    if (value != nil)
                        [storedValues setObject:value forKey:name];
                }
            }
        }

        [_committedValues release];
        _committedValues = storedValues;
    }
    return _committedValues;
}

- (NSDictionary *)committedValuesForKeys:(NSArray *)keys {
    if (keys == nil)
        return [self _committedValues];

    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSDictionary *committed = [self _committedValues];

    for (NSString *key in keys) {
        id object = [committed objectForKey:key];
        if (object != nil)
            [result setObject:object forKey:key];
    }

    return result;
}

- (void)didSave {
}

- (void)willTurnIntoFault {
}

- (void)didTurnIntoFault {
}

- (void)willSave {
}

- (NSPropertyDescription *)_propertyNamed:(NSString *)key {
    NSPropertyDescription *property = [[[self entity] propertiesByName] objectForKey:key];
    if (property == nil && key != nil)
        property = [[self entity] _propertyForSelector:NSSelectorFromString(key)];
    return property;
}

- (id)valueForKey:(NSString *)key {
    if (!key)
        return [self valueForUndefinedKey:nil];

    NSPropertyDescription *property = [self _propertyNamed:key];
    NSString *propertyName = property ? [property name] : key;

    if ([property isKindOfClass:[NSAttributeDescription class]]) {
        [self willAccessValueForKey:propertyName];
        id result = [self primitiveValueForKey:propertyName];
        [self didAccessValueForKey:propertyName];
        return result;
    } else if ([property isKindOfClass:[NSRelationshipDescription class]]) {
        NSRelationshipDescription *relationship = (NSRelationshipDescription *)property;

        [self willAccessValueForKey:propertyName];

        id result = [self primitiveValueForKey:propertyName];

        if (result != nil) {
            if ([relationship isToMany])
                result = [[[NSManagedObjectSet alloc] initWithManagedObjectContext:_context set:result] autorelease];
            else
                result = [_context objectWithID:result];
        }

        [self didAccessValueForKey:propertyName];

        return result;
    }

    return [super valueForKey:key];
}

- (void)setValue:(id)value forKey:(NSString *)key {
    NSPropertyDescription *property = [self _propertyNamed:key];
    NSString *propertyName = property ? [property name] : key;

    if ([property isKindOfClass:[NSAttributeDescription class]]) {
        [self willChangeValueForKey:propertyName];
        [self setPrimitiveValue:value forKey:propertyName];
        [self didChangeValueForKey:propertyName];
        return;
    } else if ([property isKindOfClass:[NSRelationshipDescription class]]) {
        NSRelationshipDescription *relationship = (NSRelationshipDescription *)property;
        NSRelationshipDescription *inverse = [relationship inverseRelationship];
        NSString *inverseName = [inverse name];
        id valueByID = nil;

        if ([relationship isToMany]) {
            NSMutableSet *set = [NSMutableSet set];
            for (NSManagedObject *object in value)
                [set addObject:[object objectID]];
            valueByID = set;
        } else {
            valueByID = [value objectID];
        }

        if (inverse != nil) {
            id primitivePrevious = [self primitiveValueForKey:propertyName];

            if (primitivePrevious != nil) {
                NSSet *allPrevious = [relationship isToMany] ? primitivePrevious : [NSSet setWithObject:primitivePrevious];

                for (NSManagedObjectID *previousID in allPrevious) {
                    NSManagedObject *previous = [_context objectWithID:previousID];

                    [previous willChangeValueForKey:inverseName];

                    if ([inverse isToMany])
                        [[previous primitiveValueForKey:inverseName] removeObject:[self objectID]];
                    else
                        [previous setPrimitiveValue:nil forKey:inverseName];

                    [previous didChangeValueForKey:inverseName];
                }
            }
        }

        [self willChangeValueForKey:propertyName];
        [self setPrimitiveValue:valueByID forKey:propertyName];
        [self didChangeValueForKey:propertyName];

        if (inverse != nil && valueByID != nil) {
            NSSet *allValues = [relationship isToMany] ? valueByID : [NSSet setWithObject:valueByID];

            for (NSManagedObjectID *valueID in allValues) {
                NSManagedObject *target = [_context objectWithID:valueID];

                [target willChangeValueForKey:inverseName];

                if ([inverse isToMany]) {
                    NSMutableSet *set = [target primitiveValueForKey:inverseName];

                    if (set == nil) {
                        set = [NSMutableSet set];
                        [target setPrimitiveValue:set forKey:inverseName];
                    }

                    [set addObject:[self objectID]];
                } else {
                    [target setPrimitiveValue:[self objectID] forKey:inverseName];
                }

                [target didChangeValueForKey:inverseName];
            }
        }
        return;
    }

    [super setValue:value forKey:key];
}

- (NSMutableSet *)mutableSetValueForKey:(NSString *)key {
    return [[[NSManagedObjectMutableSet alloc] initWithManagedObject:self key:key] autorelease];
}

- (id)primitiveValueForKey:(NSString *)key {
    id result = [_changedValues objectForKey:key];

    if (result == [NSNull null])
        return nil;

    if (result == nil)
        result = [[self _committedValues] objectForKey:key];

    return result;
}

- (void)setPrimitiveValue:(id)value forKey:(NSString *)key {
    if (key == nil)
        return;

    if (value == nil) {
        if ([[self _committedValues] objectForKey:key] != nil)
            [_changedValues setObject:[NSNull null] forKey:key];
        else
            [_changedValues removeObjectForKey:key];
    } else {
        [_changedValues setObject:value forKey:key];
    }
}

- (NSError *)_validationErrorWithCode:(NSInteger)code key:(NSString *)key message:(NSString *)message {
    NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
    [userInfo setObject:(message ?: @"Validation error") forKey:NSLocalizedDescriptionKey];
    [userInfo setObject:self forKey:@"NSValidationErrorObject"];
    if (key != nil)
        [userInfo setObject:key forKey:@"NSValidationErrorKey"];
    return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:userInfo];
}

- (BOOL)validateValue:(id *)value forKey:(NSString *)key error:(NSError **)error {
    if (key == nil || value == NULL)
        return YES;

    NSPropertyDescription *property = [[[self entity] propertiesByName] objectForKey:key];
    if (property == nil)
        return [super validateValue:value forKey:key error:error];

    if ([key length] > 0) {
        NSString *upper = [[[key substringToIndex:1] uppercaseString]
            stringByAppendingString:[key substringFromIndex:1]];
        SEL customSel = NSSelectorFromString([NSString stringWithFormat:@"validate%@:error:", upper]);
        if ([self respondsToSelector:customSel]) {
            BOOL (*imp)(id, SEL, id *, NSError **) = (BOOL (*)(id, SEL, id *, NSError **))[self methodForSelector:customSel];
            if (!imp(self, customSel, value, error))
                return NO;
        }
    }

    id val = *value;
    if (val == nil || val == [NSNull null]) {
        if (![property isOptional]) {
            if (error != NULL) {
                *error = [self _validationErrorWithCode:CDValidationMissingMandatoryPropertyError
                                                    key:key
                                                message:[NSString stringWithFormat:@"%@ is a required property.", key]];
            }
            return NO;
        }
        return YES;
    }

    if ([property isKindOfClass:[NSAttributeDescription class]]) {
        NSAttributeDescription *attr = (NSAttributeDescription *)property;
        NSString *className = [attr attributeValueClassName];
        if (className != nil) {
            Class expectedClass = NSClassFromString(className);
            if (expectedClass != Nil && ![val isKindOfClass:expectedClass]) {
                if (error != NULL) {
                    *error = [self _validationErrorWithCode:CDValidationError
                                                        key:key
                                                    message:[NSString stringWithFormat:@"Value for %@ must be of class %@.", key, className]];
                }
                return NO;
            }
        }
    } else if ([property isKindOfClass:[NSRelationshipDescription class]]) {
        NSRelationshipDescription *rel = (NSRelationshipDescription *)property;
        if ([rel isToMany]) {
            NSUInteger count = [val respondsToSelector:@selector(count)] ? [val count] : 0;
            int minCount = [rel minCount];
            int maxCount = [rel maxCount];
            if (minCount > 0 && count < (NSUInteger)minCount) {
                if (error != NULL) {
                    *error = [self _validationErrorWithCode:CDValidationRelationshipLesserThanMinimumCountError
                                                        key:key
                                                    message:[NSString stringWithFormat:@"%@ has fewer than %d items.", key, minCount]];
                }
                return NO;
            }
            if (maxCount > 0 && count > (NSUInteger)maxCount) {
                if (error != NULL) {
                    *error = [self _validationErrorWithCode:CDValidationRelationshipExceedsMaximumCountError
                                                        key:key
                                                    message:[NSString stringWithFormat:@"%@ exceeds maximum of %d items.", key, maxCount]];
                }
                return NO;
            }
        }
    }

    NSArray *predicates = [property validationPredicates];
    NSArray *warnings = [property validationWarnings];
    NSUInteger predCount = [predicates count];
    for (NSUInteger i = 0; i < predCount; i++) {
        NSPredicate *predicate = [predicates objectAtIndex:i];
        if (![predicate evaluateWithObject:val]) {
            if (error != NULL) {
                NSString *warning = (i < [warnings count])
                    ? [warnings objectAtIndex:i]
                    : [NSString stringWithFormat:@"Validation failed for property %@.", key];
                *error = [self _validationErrorWithCode:CDValidationError key:key message:warning];
            }
            return NO;
        }
    }

    return YES;
}

- (BOOL)_validateAllProperties:(NSError **)error {
    NSDictionary *props = [[self entity] propertiesByName];
    for (NSString *key in [props allKeys]) {
        id val = [self valueForKey:key];
        if (![self validateValue:&val forKey:key error:error])
            return NO;
    }
    return YES;
}

- (BOOL)validateForDelete:(NSError **)error {
    NSDictionary *rels = [[self entity] relationshipsByName];
    for (NSString *key in [rels allKeys]) {
        NSRelationshipDescription *rel = [rels objectForKey:key];
        if ([rel deleteRule] == NSDenyDeleteRule) {
            id val = [self valueForKey:key];
            BOOL nonEmpty = [rel isToMany] ? ([val count] > 0) : (val != nil);
            if (nonEmpty) {
                if (error != NULL) {
                    *error = [self _validationErrorWithCode:CDValidationRelationshipDeniedDeleteError
                                                        key:key
                                                    message:[NSString stringWithFormat:@"Delete denied by relationship %@.", key]];
                }
                return NO;
            }
        }
    }
    return YES;
}

- (BOOL)validateForInsert:(NSError **)error {
    return [self _validateAllProperties:error];
}

- (BOOL)validateForUpdate:(NSError **)error {
    return [self _validateAllProperties:error];
}

+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    (void)key;
    return NO;
}

- (void)willAccessValueForKey:(NSString *)key {
    (void)key;
    [self _materializeFaultIfNeeded];
}

- (void)didAccessValueForKey:(NSString *)key {
    (void)key;
}

- (void)willChangeValueForKey:(NSString *)key {
    [self _materializeFaultIfNeeded];
    [super willChangeValueForKey:key];
}

- (void)didChangeValueForKey:(NSString *)key {
    [super didChangeValueForKey:key];
    if (key != nil && [[[self entity] propertiesByName] objectForKey:key] != nil) {
        if (!_isInserted && !_isDeleted)
            _isUpdated = YES;
    }
}

- (void *)observationInfo {
    return _observationInfo;
}

- (void)setObservationInfo:(void *)value {
    _observationInfo = value;
}

- (NSString *)description {
    NSMutableDictionary *values = [NSMutableDictionary dictionaryWithDictionary:[self _committedValues]];
    [values addEntriesFromDictionary:_changedValues];

    return [NSString stringWithFormat:@"<%@ %p:objectID=%@ entity name=%@, values=%@>",
            object_getClass(self), self, _objectID, [self entity], values];
}

@end
