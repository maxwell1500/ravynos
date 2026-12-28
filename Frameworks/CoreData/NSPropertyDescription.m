/* Copyright (c) 2008 Dan Knapp

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import <CoreData/NSPropertyDescription.h>
#import <CoreData/NSEntityDescription.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSCoder.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSException.h>
#import <Foundation/NSString.h>
#import <objc/runtime.h>

@interface _NSPropertyDescriptionState : NSObject {
@public
    BOOL _isOptional;
    BOOL _isTransient;
    NSDictionary *_userInfo;
    NSArray *_validationPredicates;
    NSArray *_validationWarnings;
    NSString *_versionHashModifier;
    NSString *_renamingIdentifier;
}
@end

@implementation _NSPropertyDescriptionState

- (id)init {
    if ((self = [super init]) == nil)
        return nil;
    _isOptional = YES;
    _isTransient = NO;
    _validationPredicates = [[NSArray alloc] init];
    _validationWarnings = [[NSArray alloc] init];
    return self;
}

- (void)dealloc {
    [_userInfo release];
    [_validationPredicates release];
    [_validationWarnings release];
    [_versionHashModifier release];
    [_renamingIdentifier release];
    [super dealloc];
}

@end

static char kPropertyStateKey;

@implementation NSPropertyDescription

- (_NSPropertyDescriptionState *)_propertyState {
    _NSPropertyDescriptionState *state = objc_getAssociatedObject(self, &kPropertyStateKey);
    if (state == nil) {
        state = [[[_NSPropertyDescriptionState alloc] init] autorelease];
        objc_setAssociatedObject(self, &kPropertyStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

- (void)_setEntity:(NSEntityDescription *)entity {
    _entity = entity;
}

- (id)init {
    if ((self = [super init]) == nil)
        return nil;
    [self _propertyState];
    return self;
}

- (void)dealloc {
    [_propertyName release];
    _propertyName = nil;
    [super dealloc];
}

- (id)initWithCoder:(NSCoder *)coder {
    if (![coder allowsKeyedCoding]) {
        [NSException raise:NSInvalidArgumentException format:@"%@ can not initWithCoder:%@", object_getClass(self), [coder class]];
        return nil;
    }
    if ((self = [super init]) == nil)
        return nil;

    _entity = [coder decodeObjectForKey:@"NSEntity"];
    _propertyName = [[coder decodeObjectForKey:@"NSPropertyName"] copy];

    _NSPropertyDescriptionState *state = [self _propertyState];
    if ([coder containsValueForKey:@"NSIsOptional"])
        state->_isOptional = [coder decodeBoolForKey:@"NSIsOptional"];
    if ([coder containsValueForKey:@"NSIsTransient"])
        state->_isTransient = [coder decodeBoolForKey:@"NSIsTransient"];

    NSDictionary *userInfo = [coder decodeObjectForKey:@"NSUserInfo"];
    if (userInfo != nil) {
        [state->_userInfo release];
        state->_userInfo = [userInfo copy];
    }

    NSArray *predicates = [coder decodeObjectForKey:@"NSValidationPredicates"];
    NSArray *warnings = [coder decodeObjectForKey:@"NSValidationWarnings"];
    if (predicates != nil) {
        [state->_validationPredicates release];
        state->_validationPredicates = [predicates copy];
    }
    if (warnings != nil) {
        [state->_validationWarnings release];
        state->_validationWarnings = [warnings copy];
    }

    state->_versionHashModifier = [[coder decodeObjectForKey:@"NSVersionHashModifier"] copy];
    state->_renamingIdentifier = [[coder decodeObjectForKey:@"NSRenamingIdentifier"] copy];

    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    if (![coder allowsKeyedCoding]) {
        [NSException raise:NSInvalidArgumentException format:@"%@ can not encodeWithCoder:%@", object_getClass(self), [coder class]];
        return;
    }

    _NSPropertyDescriptionState *state = [self _propertyState];
    [coder encodeConditionalObject:_entity forKey:@"NSEntity"];
    [coder encodeObject:_propertyName forKey:@"NSPropertyName"];
    [coder encodeBool:state->_isOptional forKey:@"NSIsOptional"];
    [coder encodeBool:state->_isTransient forKey:@"NSIsTransient"];
    if (state->_userInfo != nil)
        [coder encodeObject:state->_userInfo forKey:@"NSUserInfo"];
    if ([state->_validationPredicates count] > 0)
        [coder encodeObject:state->_validationPredicates forKey:@"NSValidationPredicates"];
    if ([state->_validationWarnings count] > 0)
        [coder encodeObject:state->_validationWarnings forKey:@"NSValidationWarnings"];
    if (state->_versionHashModifier != nil)
        [coder encodeObject:state->_versionHashModifier forKey:@"NSVersionHashModifier"];
    if (state->_renamingIdentifier != nil)
        [coder encodeObject:state->_renamingIdentifier forKey:@"NSRenamingIdentifier"];
}

- (NSUInteger)hash {
    _NSPropertyDescriptionState *state = [self _propertyState];
    return [_propertyName hash] ^ (state->_isOptional ? 1U : 0U) ^ (state->_isTransient ? 2U : 0U);
}

- (BOOL)isEqual:(id)object {
    if (object == self)
        return YES;
    if (![object isKindOfClass:[NSPropertyDescription class]])
        return NO;
    NSPropertyDescription *other = (NSPropertyDescription *)object;
    NSString *otherName = [other name];
    if (_propertyName != otherName && ![_propertyName isEqualToString:otherName])
        return NO;
    if ([self isOptional] != [other isOptional])
        return NO;
    if ([self isTransient] != [other isTransient])
        return NO;
    NSDictionary *myInfo = [self userInfo];
    NSDictionary *otherInfo = [other userInfo];
    if (myInfo != otherInfo && ![myInfo isEqualToDictionary:otherInfo])
        return NO;
    NSArray *myPreds = [self validationPredicates];
    NSArray *otherPreds = [other validationPredicates];
    if (myPreds != otherPreds && ![myPreds isEqualToArray:otherPreds])
        return NO;
    NSArray *myWarnings = [self validationWarnings];
    NSArray *otherWarnings = [other validationWarnings];
    if (myWarnings != otherWarnings && ![myWarnings isEqualToArray:otherWarnings])
        return NO;
    return YES;
}

- (id)copyWithZone:(NSZone *)zone {
    NSPropertyDescription *copy = [[[self class] allocWithZone:zone] init];
    if (copy == nil)
        return nil;

    copy->_entity = nil;
    copy->_propertyName = [_propertyName copy];

    _NSPropertyDescriptionState *src = [self _propertyState];
    _NSPropertyDescriptionState *dst = [copy _propertyState];
    dst->_isOptional = src->_isOptional;
    dst->_isTransient = src->_isTransient;
    dst->_userInfo = [src->_userInfo copyWithZone:zone];
    [dst->_validationPredicates release];
    dst->_validationPredicates = [src->_validationPredicates copyWithZone:zone];
    [dst->_validationWarnings release];
    dst->_validationWarnings = [src->_validationWarnings copyWithZone:zone];
    dst->_versionHashModifier = [src->_versionHashModifier copy];
    dst->_renamingIdentifier = [src->_renamingIdentifier copy];

    return copy;
}

- (NSEntityDescription *)entity {
    return _entity;
}

- (NSString *)name {
    return _propertyName;
}

- (BOOL)isOptional {
    return [self _propertyState]->_isOptional;
}

- (BOOL)isTransient {
    return [self _propertyState]->_isTransient;
}

- (NSDictionary *)userInfo {
    return [self _propertyState]->_userInfo;
}

- (NSArray *)validationPredicates {
    return [self _propertyState]->_validationPredicates;
}

- (NSArray *)validationWarnings {
    return [self _propertyState]->_validationWarnings;
}

- (NSString *)versionHashModifier {
    return [self _propertyState]->_versionHashModifier;
}

- (NSString *)renamingIdentifier {
    return [self _propertyState]->_renamingIdentifier;
}

- (void)setName:(NSString *)value {
    if ([_entity _hasBeenInstantiated]) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }
    value = [value copy];
    [_propertyName release];
    _propertyName = value;
}

- (void)setOptional:(BOOL)value {
    if ([_entity _hasBeenInstantiated]) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }
    [self _propertyState]->_isOptional = value;
}

- (void)setTransient:(BOOL)value {
    if ([_entity _hasBeenInstantiated]) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }
    [self _propertyState]->_isTransient = value;
}

- (void)setUserInfo:(NSDictionary *)value {
    if ([_entity _hasBeenInstantiated]) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }
    _NSPropertyDescriptionState *state = [self _propertyState];
    value = [value copy];
    [state->_userInfo release];
    state->_userInfo = value;
}

- (void)setValidationPredicates:(NSArray *)predicates
         withValidationWarnings:(NSArray *)warnings {
    if ([_entity _hasBeenInstantiated]) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }
    if (predicates != nil && warnings != nil && [predicates count] != [warnings count]) {
        [NSException raise:NSInvalidArgumentException
                    format:@"validationPredicates count (%lu) must match validationWarnings count (%lu)",
                           (unsigned long)[predicates count], (unsigned long)[warnings count]];
    }
    _NSPropertyDescriptionState *state = [self _propertyState];
    NSArray *predCopy = predicates ? [predicates copy] : [[NSArray alloc] init];
    NSArray *warnCopy = warnings ? [warnings copy] : [[NSArray alloc] init];
    [state->_validationPredicates release];
    state->_validationPredicates = predCopy;
    [state->_validationWarnings release];
    state->_validationWarnings = warnCopy;
}

- (void)setVersionHashModifier:(NSString *)value {
    if ([_entity _hasBeenInstantiated]) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }
    _NSPropertyDescriptionState *state = [self _propertyState];
    value = [value copy];
    [state->_versionHashModifier release];
    state->_versionHashModifier = value;
}

- (void)setRenamingIdentifier:(NSString *)value {
    _NSPropertyDescriptionState *state = [self _propertyState];
    value = [value copy];
    [state->_renamingIdentifier release];
    state->_renamingIdentifier = value;
}

@end
