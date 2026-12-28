/* Copyright (c) 2008 Dan Knapp

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import <CoreData/NSAttributeDescription.h>
#import <CoreData/NSEntityDescription.h>
#import <Foundation/NSException.h>
#import <Foundation/NSKeyedUnarchiver.h>
#import <objc/runtime.h>

@implementation NSAttributeDescription

static NSString *
_classNameForAttributeType(NSAttributeType type) {
    switch (type) {
    case NSInteger16AttributeType:
    case NSInteger32AttributeType:
    case NSInteger64AttributeType:
    case NSDoubleAttributeType:
    case NSFloatAttributeType:
    case NSBooleanAttributeType:
        return @"NSNumber";
    case NSDecimalAttributeType:
        return @"NSDecimalNumber";
    case NSStringAttributeType:
        return @"NSString";
    case NSDateAttributeType:
        return @"NSDate";
    case NSBinaryDataAttributeType:
        return @"NSData";
    case NSTransformableAttributeType:
    case NSUndefinedAttributeType:
    default:
        return nil;
    }
}

- (id)initWithCoder:(NSCoder *)coder {
    if (![coder allowsKeyedCoding]) {
        [NSException raise:NSInvalidArgumentException format:@"%@ can not initWithCoder:%@", object_getClass(self), [coder class]];
        return nil;
    }

    if ((self = [super initWithCoder:coder]) == nil)
        return nil;

    _attributeType = [coder decodeIntForKey:@"NSAttributeType"];
    _valueClassName = [[coder decodeObjectForKey:@"NSAttributeValueClassName"] copy];
    _defaultValue = [[coder decodeObjectForKey:@"NSDefaultValue"] retain];
    _valueTransformerName = [[coder decodeObjectForKey:@"NSValueTransformerName"] copy];

    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    if (![coder allowsKeyedCoding])
        return;

    [coder encodeInt:(int)_attributeType forKey:@"NSAttributeType"];
    if (_valueClassName != nil)
        [coder encodeObject:_valueClassName forKey:@"NSAttributeValueClassName"];
    if (_defaultValue != nil)
        [coder encodeObject:_defaultValue forKey:@"NSDefaultValue"];
    if (_valueTransformerName != nil)
        [coder encodeObject:_valueTransformerName forKey:@"NSValueTransformerName"];
}

- (id)copyWithZone:(NSZone *)zone {
    NSAttributeDescription *copy = [super copyWithZone:zone];
    if (copy == nil)
        return nil;

    copy->_attributeType = _attributeType;
    copy->_valueClassName = [_valueClassName copy];
    copy->_defaultValue = [_defaultValue retain];
    copy->_valueTransformerName = [_valueTransformerName copy];
    return copy;
}

- (NSUInteger)hash {
    return [super hash] ^ (NSUInteger)_attributeType ^ [_valueClassName hash];
}

- (BOOL)isEqual:(id)object {
    if (object == self)
        return YES;
    if (![super isEqual:object])
        return NO;
    if (![object isKindOfClass:[NSAttributeDescription class]])
        return NO;
    NSAttributeDescription *other = (NSAttributeDescription *)object;
    if (_attributeType != other->_attributeType)
        return NO;
    if (_valueClassName != other->_valueClassName && ![_valueClassName isEqualToString:other->_valueClassName])
        return NO;
    if (_defaultValue != other->_defaultValue && ![_defaultValue isEqual:other->_defaultValue])
        return NO;
    if (_valueTransformerName != other->_valueTransformerName && ![_valueTransformerName isEqualToString:other->_valueTransformerName])
        return NO;
    return YES;
}

- (void)dealloc {
    [_valueClassName release];
    [_defaultValue release];
    [_valueTransformerName release];
    [super dealloc];
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<NSAttributeDescription: %@ %@>", [self attributeValueClassName], _propertyName];
}

- (NSString *)attributeValueClassName {
    if (_valueClassName != nil)
        return _valueClassName;
    return _classNameForAttributeType(_attributeType);
}

- (void)setAttributeValueClassName:(NSString *)className {
    if ([_entity _hasBeenInstantiated]) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }
    className = [className copy];
    [_valueClassName release];
    _valueClassName = className;
}

- (NSAttributeType)attributeType {
    return _attributeType;
}

- (id)defaultValue {
    return _defaultValue;
}

- (NSString *)valueTransformerName {
    return _valueTransformerName;
}

- (void)setAttributeType:(NSAttributeType)value {
    if ([_entity _hasBeenInstantiated]) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }

    _attributeType = value;
    NSString *defaultClassName = _classNameForAttributeType(value);
    [_valueClassName release];
    _valueClassName = [defaultClassName copy];
}

- (void)setDefaultValue:(id)value {
    if ([_entity _hasBeenInstantiated]) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }

    value = [value retain];
    [_defaultValue release];
    _defaultValue = value;
}

- (void)setValueTransformerName:(NSString *)name {
    if ([_entity _hasBeenInstantiated]) {
        NSLog(@"Attempt to modify entity after instantiating it.");
        return;
    }
    name = [name copy];
    [_valueTransformerName release];
    _valueTransformerName = name;
}

@end
