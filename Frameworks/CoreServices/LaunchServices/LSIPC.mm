/*
 * ravynOS LaunchServices
 *
 * Copyright (C) 2021-2022 Zoe Knox <zoe@pixin.net>
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
 * THE SOFTWARE.
 */

#import "LSIPC.h"

static void dictIterator(const launch_data_t lval, const char *key, void *ctx)
{
    NSMutableDictionary *dict = (__bridge NSMutableDictionary *)ctx;
    /* Either side can be nil (invalid UTF-8, or an unsupported launch data
     * type -- LAUNCH_DATA_ERRNO maps to nil), and setObject:forKey: raises on
     * nil. Skip the pair instead of crashing launchd's client. */
    id obj = objectWithLaunchData(lval);
    NSString *k = [NSString stringWithUTF8String:key];
    if(obj != nil && k != nil)
        [dict setObject:obj forKey:k];
}

id objectWithLaunchData(launch_data_t data) {
    if(data == NULL)
        return nil;
    switch(launch_data_get_type(data)) {
        case LAUNCH_DATA_STRING: {
            const char *s = launch_data_get_string(data);
            return s ? [NSString stringWithUTF8String:s] : nil;
        }
        case LAUNCH_DATA_INTEGER:
            return [NSNumber numberWithLongLong:launch_data_get_integer(data)];
        case LAUNCH_DATA_REAL:
            return [NSNumber numberWithDouble:launch_data_get_real(data)];
        case LAUNCH_DATA_BOOL:
            return [NSNumber numberWithBool:launch_data_get_bool(data)];
        case LAUNCH_DATA_OPAQUE: {
            const void *bytes = launch_data_get_opaque(data);
            size_t sz = launch_data_get_opaque_size(data);
            return (bytes != NULL || sz == 0) ? [NSData dataWithBytes:bytes length:sz] : nil;
        }
        case LAUNCH_DATA_ARRAY:
        {
            NSMutableArray *array = [NSMutableArray arrayWithCapacity:
                launch_data_array_get_count(data)];
            for(size_t i = 0; i < launch_data_array_get_count(data); ++i) {
                id v = objectWithLaunchData(launch_data_array_get_index(data, i));
                if(v != nil)
                    [array addObject:v];
            }
            return array;
        }
        case LAUNCH_DATA_DICTIONARY:
        {
            NSMutableDictionary *dict = [NSMutableDictionary new];
            launch_data_dict_iterate(data, dictIterator, (__bridge void *)dict);
            return dict;
        }
        case LAUNCH_DATA_FD:
            return [NSString stringWithFormat:@"<file descriptor %d>",
                launch_data_get_fd(data)];
        case LAUNCH_DATA_MACHPORT:
            return [NSString stringWithFormat:@"<mach port %d>",
                launch_data_get_machport(data)];
        case LAUNCH_DATA_ERRNO:
            errno = launch_data_get_errno(data);
            return nil;
        default:
            return nil;
    }
}

launch_data_t launchDataWithObject(NSObject *object) {
    if(object == nil)
        return NULL;
    if([object isKindOfClass:[NSString class]]) {
        const char *utf8 = [(NSString *)object UTF8String];
        return utf8 ? launch_data_new_string(utf8) : NULL;
    }
    if([object isKindOfClass:[NSNumber class]]) {
        if(CFGetTypeID((__bridge CFTypeRef)object) == CFBooleanGetTypeID())
            return launch_data_new_bool([(NSNumber *)object boolValue] ? true : false);
        const char *type = [(NSNumber *)object objCType];
        if(type != NULL && (type[0] == 'f' || type[0] == 'd'))
            return launch_data_new_real([(NSNumber *)object doubleValue]);
        if(type != NULL && type[0] == 'B')
            return launch_data_new_bool([(NSNumber *)object boolValue] ? true : false);
        return launch_data_new_integer([(NSNumber *)object longLongValue]);
    }
    if([object isKindOfClass:[NSData class]]) {
        NSData *d = (NSData *)object;
        return launch_data_new_opaque([d bytes], [d length]);
    }
    if([object isKindOfClass:[NSArray class]])
        return launchDataWithArray((NSArray *)object);
    if([object isKindOfClass:[NSDictionary class]])
        return launchDataWithDictionary((NSDictionary *)object);

    return NULL;
}

launch_data_t launchDataWithArray(NSArray *array) {
    if(array == nil)
        return NULL;
    launch_data_t l_array = launch_data_alloc(LAUNCH_DATA_ARRAY);
    size_t idx = 0;
    for(NSUInteger i = 0; i < [array count]; ++i) {
        launch_data_t elem = launchDataWithObject([array objectAtIndex:i]);
        if(elem != NULL)
            launch_data_array_set_index(l_array, elem, idx++);
    }

    return l_array;
}

launch_data_t launchDataWithDictionary(NSDictionary *dict) {
    if(dict == nil)
        return NULL;
    launch_data_t l_dict = launch_data_alloc(LAUNCH_DATA_DICTIONARY);
    NSEnumerator *keys = [dict keyEnumerator];
    NSString *key;
    while((key = [keys nextObject]) != nil) {
        if(![key isKindOfClass:[NSString class]])
            continue;
        const char *kutf8 = [key UTF8String];
        launch_data_t val = launchDataWithObject([dict objectForKey:key]);
        if(kutf8 != NULL && val != NULL)
            launch_data_dict_insert(l_dict, val, kutf8);
    }

    return l_dict;
}
