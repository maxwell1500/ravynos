/* Copyright(c)2008 Dan Knapp

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files(the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */
#import <CoreData/NSManagedObjectContext.h>
#import <CoreData/NSManagedObjectModel.h>
#import <CoreData/NSFetchRequest.h>
#import <CoreData/NSManagedObject.h>
#import <CoreData/NSPersistentStore.h>
#import "NSManagedObject-Private.h"
#import "NSManagedObjectID-Private.h"
#import "NSEntityDescription-Private.h"
#import <CoreData/NSEntityDescription.h>
#import <CoreData/NSRelationshipDescription.h>
#import <CoreData/NSAtomicStore.h>
#import <CoreData/CoreDataErrors.h>
#import "NSPersistentStoreCoordinator-Private.h"
#import <Foundation/NSInvocation.h>
#import <Foundation/NSKeyValueObserving.h>
#import <Foundation/NSMethodSignature.h>
#import <Foundation/NSNull.h>
#import <Foundation/NSUndoManager.h>
#import <objc/runtime.h>

NSString *const NSManagedObjectContextWillSaveNotification = @"NSManagedObjectContextWillSaveNotification";
NSString *const NSManagedObjectContextDidSaveNotification = @"NSManagedObjectContextDidSaveNotification";

NSString *const NSInsertedObjectsKey = @"NSInsertedObjectsKey";
NSString *const NSUpdatedObjectsKey = @"NSUpdatedObjectsKey";
NSString *const NSDeletedObjectsKey = @"NSDeletedObjectsKey";
NSString *const NSRefreshedObjectsKey = @"NSRefreshedObjectsKey";
NSString *const NSInvalidatedObjectsKey = @"NSInvalidatedObjectsKey";
NSString *const NSInvalidatedAllObjectsKey = @"NSInvalidatedAllObjectsKey";

@interface NSAtomicStore (private)
- (void)_uniqueObjectID:(NSManagedObjectID *)objectID;
@end

@interface NSManagedObject (CoreDataInternal)
- (void)_setInserted:(BOOL)flag;
- (void)_setUpdated:(BOOL)flag;
- (void)_setDeleted:(BOOL)flag;
- (void)_setFault:(BOOL)flag;
- (void)_clearCommittedValues;
- (void)_revertChanges;
- (void)_didSaveResetState;
- (void)_detachFromContext;
@end

static char kEditorsSetKey;
static char kObservedKeysMapKey;

@implementation NSManagedObjectContext

- (id)init {
    if ((self = [super init]) == nil)
        return nil;

    _lock = [[NSLock alloc] init];
    _storeCoordinator = nil;
    _undoManager = [[NSUndoManager alloc] init];
    _registeredObjects = [[NSMutableSet alloc] init];
    _insertedObjects = [[NSMutableSet alloc] init];
    _updatedObjects = [[NSMutableSet alloc] init];
    _deletedObjects = [[NSMutableSet alloc] init];

    _objectIdToObject = NSCreateMapTable(NSObjectMapKeyCallBacks, NSObjectMapValueCallBacks, 0);
    _requestedProcessPendingChanges = NO;
    _hasChanges = NO;
    return self;
}

- (NSMutableSet *)_editorsSet {
    NSMutableSet *editors = objc_getAssociatedObject(self, &kEditorsSetKey);
    if (editors == nil) {
        editors = [NSMutableSet set];
        objc_setAssociatedObject(self, &kEditorsSetKey, editors, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return editors;
}

- (NSMapTable *)_observedKeysMap {
    NSMapTable *map = objc_getAssociatedObject(self, &kObservedKeysMapKey);
    if (map == nil) {
        map = [NSMapTable strongToStrongObjectsMapTable];
        objc_setAssociatedObject(self, &kObservedKeysMapKey, map, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return map;
}

- (void)_addObserversForObject:(NSManagedObject *)object {
    if (object == nil)
        return;
    NSMapTable *observedMap = [self _observedKeysMap];
    if ([observedMap objectForKey:object] != nil)
        return;

    NSEntityDescription *entity = [object entity];
    NSArray *properties = [[entity propertiesByName] allKeys];
    for (NSString *key in properties)
        [object addObserver:self forKeyPath:key options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld context:nil];

    [observedMap setObject:(properties ? properties : [NSArray array]) forKey:object];
}

- (void)_removeObserversForObject:(NSManagedObject *)object {
    if (object == nil)
        return;
    NSMapTable *observedMap = [self _observedKeysMap];
    NSArray *keys = [observedMap objectForKey:object];
    if (keys == nil)
        return;

    for (NSString *key in keys)
        [object removeObserver:self forKeyPath:key];

    [observedMap removeObjectForKey:object];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];

    NSSet *registeredSnapshot = [[_registeredObjects copy] autorelease];
    for (NSManagedObject *obj in registeredSnapshot) {
        [self _removeObserversForObject:obj];
        [obj _detachFromContext];
    }

    [_lock release];
    [_storeCoordinator release];
    [_undoManager release];
    [_mergePolicy release];
    [_registeredObjects release];
    [_insertedObjects release];
    [_updatedObjects release];
    [_deletedObjects release];
    [_objectIdToObject release];
    [super dealloc];
}

- (NSPersistentStoreCoordinator *)persistentStoreCoordinator {
    return _storeCoordinator;
}

- (NSUndoManager *)undoManager {
    return _undoManager;
}

- (BOOL)retainsRegisteredObjects {
    return _retainsRegisteredObjects;
}

- (BOOL)propagatesDeletesAtEndOfEvent {
    return _propagatesDeletesAtEndOfEvent;
}

- (NSTimeInterval)stalenessInterval {
    return _stalenessInterval;
}

- (id)mergePolicy {
    return _mergePolicy;
}

- (void)persistentStoresDidChange:(NSNotification *)note {
    NSArray *stores = [[note userInfo] objectForKey:NSRemovedPersistentStoresKey];

    for (NSPersistentStore *store in stores) {
        NSArray *allObjects = NSAllMapTableValues(_objectIdToObject);

        for (NSManagedObject *check in allObjects) {
            NSManagedObjectID *objectID = [check objectID];

            if ([objectID persistentStore] == store) {
                [self _removeObserversForObject:check];
                [_registeredObjects removeObject:check];
                [_insertedObjects removeObject:check];
                [_updatedObjects removeObject:check];
                [_deletedObjects removeObject:check];
                NSMapRemove(_objectIdToObject, objectID);
            }
        }
    }
    [self _updateHasChanges];
}

- (void)setPersistentStoreCoordinator:(NSPersistentStoreCoordinator *)value {
    if (_storeCoordinator != nil)
        [[NSNotificationCenter defaultCenter] removeObserver:self name:NSPersistentStoreCoordinatorStoresDidChangeNotification object:_storeCoordinator];

    value = [value retain];
    [_storeCoordinator release];
    _storeCoordinator = value;

    if (_storeCoordinator != nil)
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(persistentStoresDidChange:) name:NSPersistentStoreCoordinatorStoresDidChangeNotification object:_storeCoordinator];
}

- (void)setUndoManager:(NSUndoManager *)value {
    value = [value retain];
    [_undoManager release];
    _undoManager = value;
}

- (void)setRetainsRegisteredObjects:(BOOL)value {
    _retainsRegisteredObjects = value;
}

- (void)setPropagatesDeletesAtEndOfEvent:(BOOL)value {
    _propagatesDeletesAtEndOfEvent = value;
}

- (void)setStalenessInterval:(NSTimeInterval)value {
    _stalenessInterval = value;
}

- (void)setMergePolicy:(id)value {
    value = [value retain];
    [_mergePolicy release];
    _mergePolicy = value;
}

- (NSSet *)registeredObjects {
    return [NSSet setWithSet:_registeredObjects];
}

- (NSSet *)insertedObjects {
    return [NSSet setWithSet:_insertedObjects];
}

- (NSSet *)updatedObjects {
    return [NSSet setWithSet:_updatedObjects];
}

- (NSSet *)deletedObjects {
    return [NSSet setWithSet:_deletedObjects];
}

- (void)_setHasChanges:(BOOL)value {
    _hasChanges = value;
}

- (void)_updateHasChanges {
    _hasChanges = ([_insertedObjects count] > 0 || [_updatedObjects count] > 0 || [_deletedObjects count] > 0);
}

- (BOOL)hasChanges {
    return _hasChanges || [_insertedObjects count] > 0 || [_updatedObjects count] > 0 || [_deletedObjects count] > 0;
}

- (void)lock {
    [_lock lock];
}

- (void)unlock {
    [_lock unlock];
}

- (BOOL)tryLock {
    return [_lock tryLock];
}

- (void)_undoPropertyChange:(NSDictionary *)info {
    NSManagedObject *object = [info objectForKey:@"object"];
    NSString *key = [info objectForKey:@"key"];
    id oldValue = [info objectForKey:@"value"];
    if (oldValue == [NSNull null])
        oldValue = nil;
    [object setValue:oldValue forKey:key];
}

- (void)_undoInsertObject:(NSManagedObject *)object {
    if (object == nil)
        return;
    [_undoManager registerUndoWithTarget:self selector:@selector(_redoInsertObject:) object:object];
    [self _removeObserversForObject:object];
    [_insertedObjects removeObject:object];
    [_updatedObjects removeObject:object];
    [_deletedObjects removeObject:object];
    [_registeredObjects removeObject:object];
    NSMapRemove(_objectIdToObject, [object objectID]);
    [object _setInserted:NO];
    [self _updateHasChanges];
}

- (void)_redoInsertObject:(NSManagedObject *)object {
    if (object == nil)
        return;
    [self insertObject:object];
}

- (void)_undoDeleteObject:(NSDictionary *)info {
    NSManagedObject *object = [info objectForKey:@"object"];
    NSDictionary *values = [info objectForKey:@"values"];
    BOOL wasInserted = [[info objectForKey:@"wasInserted"] boolValue];

    [_deletedObjects removeObject:object];
    [object _setDeleted:NO];
    if (wasInserted) {
        [_insertedObjects addObject:object];
        [object _setInserted:YES];
    }
    [self _registerObject:object];
    for (NSString *key in [values allKeys]) {
        id val = [values objectForKey:key];
        [object setPrimitiveValue:(val == [NSNull null] ? nil : val) forKey:key];
    }
    if (_undoManager != nil && [_undoManager isUndoRegistrationEnabled])
        [_undoManager registerUndoWithTarget:self selector:@selector(deleteObject:) object:object];
    [self _updateHasChanges];
}

- (void)undo {
    if (_undoManager != nil && [_undoManager canUndo]) {
        [_undoManager undo];
        [self _updateHasChanges];
    }
}

- (void)redo {
    if (_undoManager != nil && [_undoManager canRedo]) {
        [_undoManager redo];
        [self _updateHasChanges];
    }
}

- (void)reset {
    NSSet *registeredSnapshot = [[_registeredObjects copy] autorelease];
    for (NSManagedObject *obj in registeredSnapshot) {
        [self _removeObserversForObject:obj];
        [obj _revertChanges];
        [obj _setInserted:NO];
        [obj _setFault:YES];
        [obj _detachFromContext];
    }

    [_registeredObjects removeAllObjects];
    [_insertedObjects removeAllObjects];
    [_updatedObjects removeAllObjects];
    [_deletedObjects removeAllObjects];
    NSResetMapTable(_objectIdToObject);
    [_undoManager removeAllActions];
    _hasChanges = NO;
}

- (void)rollback {
    NSSet *insertedSnapshot = [[_insertedObjects copy] autorelease];
    for (NSManagedObject *obj in insertedSnapshot) {
        [self _removeObserversForObject:obj];
        [obj _revertChanges];
        [obj _setInserted:NO];
        [_registeredObjects removeObject:obj];
        NSMapRemove(_objectIdToObject, [obj objectID]);
    }

    for (NSManagedObject *obj in _deletedObjects) {
        [obj _setDeleted:NO];
        [obj _revertChanges];
        [obj _clearCommittedValues];
    }

    for (NSManagedObject *obj in _updatedObjects) {
        [obj _revertChanges];
        [obj _clearCommittedValues];
    }

    [_insertedObjects removeAllObjects];
    [_updatedObjects removeAllObjects];
    [_deletedObjects removeAllObjects];
    [_undoManager removeAllActions];
    _hasChanges = NO;
}

- (NSAtomicStoreCacheNode *)_cacheNodeForObjectID:(NSManagedObjectID *)objectID {
    if (_storeCoordinator == nil || [[_storeCoordinator persistentStores] count] == 0)
        return nil;

    NSAtomicStore *store = (NSAtomicStore *)[_storeCoordinator _persistentStoreForObjectID:objectID];
    if ([store respondsToSelector:@selector(cacheNodeForObjectID:)])
        return [store cacheNodeForObjectID:objectID];
    return nil;
}

- (NSManagedObject *)objectRegisteredForID:(NSManagedObjectID *)objectID {
    if (objectID == nil)
        return nil;
    return NSMapGet(_objectIdToObject, objectID);
}

- (void)_registerObject:(NSManagedObject *)object {
    if (object == nil)
        return;
    [_registeredObjects addObject:object];
    NSMapInsert(_objectIdToObject, [object objectID], object);
    [self _addObserversForObject:object];
}

- (NSManagedObject *)objectWithID:(NSManagedObjectID *)objectID {
    if (objectID == nil)
        return nil;

    NSManagedObject *result = NSMapGet(_objectIdToObject, objectID);

    if (result == nil) {
        result = [[NSManagedObject alloc] initWithObjectID:objectID managedObjectContext:self];
        NSMapInsert(_objectIdToObject, objectID, result);
        [result release];
        [self _registerObject:result];
    }

    return result;
}

- (NSManagedObject *)existingObjectWithID:(NSManagedObjectID *)objectID error:(NSError **)error {
    if (objectID == nil) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain
                                         code:133000
                                     userInfo:[NSDictionary dictionaryWithObject:@"Object ID cannot be nil"
                                                                          forKey:NSLocalizedDescriptionKey]];
        }
        return nil;
    }

    NSManagedObject *registered = [self objectRegisteredForID:objectID];
    if (registered != nil) {
        if ([_deletedObjects containsObject:registered]) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:NSCocoaErrorDomain
                                             code:133000
                                         userInfo:[NSDictionary dictionaryWithObject:@"Object has been deleted"
                                                                              forKey:NSLocalizedDescriptionKey]];
            }
            return nil;
        }
        return registered;
    }

    if (![objectID isTemporaryID] && [self _cacheNodeForObjectID:objectID] != nil)
        return [self objectWithID:objectID];

    if (error != NULL) {
        *error = [NSError errorWithDomain:NSCocoaErrorDomain
                                     code:133000
                                 userInfo:[NSDictionary dictionaryWithObject:@"No object found for objectID"
                                                                      forKey:NSLocalizedDescriptionKey]];
    }
    return nil;
}

- (NSArray *)executeFetchRequest:(NSFetchRequest *)fetchRequest error:(NSError **)error {
    if (fetchRequest == nil)
        return [NSArray array];
    if (error != NULL)
        *error = nil;

    NSArray *affectedStores = [fetchRequest affectedStores];
    if (affectedStores == nil)
        affectedStores = [_storeCoordinator persistentStores];

    NSMutableSet *resultSet = [NSMutableSet set];

    for (NSManagedObject *check in _insertedObjects) {
        NSEntityDescription *entity = [check entity];

        if ([entity _isKindOfEntity:[fetchRequest entity]]) {
            if (![_deletedObjects containsObject:check]) {
                NSPersistentStore *objStore = [[check objectID] persistentStore];
                if (affectedStores == nil || objStore == nil || [affectedStores containsObject:objStore])
                    [resultSet addObject:check];
            }
        }
    }

    for (NSPersistentStore *store in affectedStores) {
        if (![store isKindOfClass:[NSAtomicStore class]])
            continue;
        NSSet *nodes = [(NSAtomicStore *)store cacheNodes];

        for (NSAtomicStoreCacheNode *node in nodes) {
            NSManagedObjectID *checkID = [node objectID];
            NSEntityDescription *entity = [checkID entity];

            if ([entity _isKindOfEntity:[fetchRequest entity]]) {
                NSManagedObject *check = [self objectWithID:checkID];

                if (![_deletedObjects containsObject:check])
                    [resultSet addObject:check];
            }
        }
    }

    NSMutableArray *result = [NSMutableArray arrayWithArray:[resultSet allObjects]];

    NSPredicate *p = [fetchRequest predicate];
    if (p != nil)
        [result filterUsingPredicate:p];

    NSArray *sortDescriptors = [fetchRequest sortDescriptors];
    if ([sortDescriptors count] > 0)
        [result sortUsingDescriptors:sortDescriptors];

    NSUInteger offset = [fetchRequest fetchOffset];
    if (offset > 0) {
        if (offset >= [result count])
            [result removeAllObjects];
        else
            [result removeObjectsInRange:NSMakeRange(0, offset)];
    }

    NSUInteger limit = [fetchRequest fetchLimit];
    if (limit > 0 && [result count] > limit)
        [result removeObjectsInRange:NSMakeRange(limit, [result count] - limit)];

    NSFetchRequestResultType resultType = [fetchRequest resultType];
    if (resultType == NSManagedObjectIDResultType) {
        NSMutableArray *idResults = [NSMutableArray arrayWithCapacity:[result count]];
        for (NSManagedObject *obj in result)
            [idResults addObject:[obj objectID]];
        return idResults;
    } else if (resultType == NSDictionaryResultType) {
        NSArray *propsToFetch = [fetchRequest propertiesToFetch];
        NSMutableArray *dictResults = [NSMutableArray arrayWithCapacity:[result count]];
        for (NSManagedObject *obj in result) {
            NSArray *keys = propsToFetch ? propsToFetch : [[[obj entity] attributesByName] allKeys];
            NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithCapacity:[keys count]];
            for (id keyDesc in keys) {
                NSString *key = [keyDesc isKindOfClass:[NSString class]] ? keyDesc : [keyDesc name];
                id val = [obj valueForKey:key];
                if (val != nil)
                    [dict setObject:val forKey:key];
            }
            [dictResults addObject:dict];
        }
        return dictResults;
    }

    return result;
}

- (NSUInteger)countForFetchRequest:(NSFetchRequest *)request error:(NSError **)error {
    NSArray *results = [self executeFetchRequest:request error:error];
    return results ? [results count] : NSNotFound;
}

- (void)insertObject:(NSManagedObject *)object {
    if (object == nil)
        return;

    if (_storeCoordinator != nil && [[_storeCoordinator persistentStores] count] > 0) {
        NSPersistentStore *store = [_storeCoordinator _persistentStoreForObject:object];
        if (store != nil) {
            [[object objectID] setStoreIdentifier:[store identifier]];
            [[object objectID] setPersistentStore:store];
        }
    }

    [object _setInserted:YES];
    [object _setDeleted:NO];
    [object _setFault:NO];

    [_insertedObjects addObject:object];
    [_deletedObjects removeObject:object];
    [self _registerObject:object];
    _hasChanges = YES;

    if (_undoManager != nil && [_undoManager isUndoRegistrationEnabled])
        [_undoManager registerUndoWithTarget:self selector:@selector(_undoInsertObject:) object:object];
}

- (void)deleteObject:(NSManagedObject *)object {
    if (object == nil || [_deletedObjects containsObject:object])
        return;

    NSDictionary *snapshot = [NSDictionary dictionaryWithDictionary:[object changedValues]];
    BOOL wasInserted = [_insertedObjects containsObject:object];

    if (_undoManager != nil && [_undoManager isUndoRegistrationEnabled]) {
        NSDictionary *undoInfo = [NSDictionary dictionaryWithObjectsAndKeys:
            object, @"object",
            snapshot, @"values",
            [NSNumber numberWithBool:wasInserted], @"wasInserted",
            nil];
        [_undoManager registerUndoWithTarget:self selector:@selector(_undoDeleteObject:) object:undoInfo];
    }

    NSArray *properties = [[object entity] properties];
    for (NSPropertyDescription *property in properties) {
        if ([property isKindOfClass:[NSRelationshipDescription class]]) {
            NSRelationshipDescription *rel = (NSRelationshipDescription *)property;
            if ([rel deleteRule] == NSCascadeDeleteRule) {
                id relVal = [object valueForKey:[rel name]];
                if ([rel isToMany]) {
                    for (NSManagedObject *child in [[relVal copy] autorelease])
                        [self deleteObject:child];
                } else if (relVal != nil) {
                    [self deleteObject:relVal];
                }
            }
        }
        [object setValue:nil forKey:[property name]];
    }

    [object _setDeleted:YES];
    [_deletedObjects addObject:object];
    _hasChanges = YES;
}

- (void)assignObject:(id)object toPersistentStore:(NSPersistentStore *)store {
    [object retain];

    NSMapRemove(_objectIdToObject, [object objectID]);

    [[object objectID] setStoreIdentifier:[store identifier]];
    [[object objectID] setPersistentStore:store];

    NSMapInsert(_objectIdToObject, [object objectID], object);
    [object release];
}

- (void)detectConflictsForObject:(NSManagedObject *)object {
    (void)object;
}

- (void)refreshObject:(NSManagedObject *)object mergeChanges:(BOOL)flag {
    if (object == nil || [object managedObjectContext] != self)
        return;

    if (flag) {
        [object _clearCommittedValues];
        [object _setFault:NO];
    } else {
        [object willTurnIntoFault];
        [object _revertChanges];
        [object _clearCommittedValues];
        [object _setFault:YES];
        [_updatedObjects removeObject:object];
        [_deletedObjects removeObject:object];
        [object didTurnIntoFault];
        [self _updateHasChanges];
    }
}

- (void)_requestProcessPendingChanges {
    if (!_requestedProcessPendingChanges) {
        NSRunLoop *runLoop = [NSRunLoop mainRunLoop];
        [runLoop performSelector:@selector(_processPendingChangesForRequest)
                          target:self
                        argument:nil
                           order:0
                           modes:[NSArray arrayWithObject:NSRunLoopCommonModes]];
        _requestedProcessPendingChanges = YES;
    }
}

- (void)_processPendingChanges {
    _requestedProcessPendingChanges = NO;
}

- (void)processPendingChanges {
    if (_requestedProcessPendingChanges)
        [[NSRunLoop mainRunLoop] cancelPerformSelector:@selector(_processPendingChangesForRequest) target:self argument:nil];

    [self _processPendingChanges];
}

- (void)_processPendingChangesForRequest {
    [self _processPendingChanges];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    (void)context;
    if (NSMapGet(_objectIdToObject, [object objectID]) == object) {
        if (![_insertedObjects containsObject:object] && ![_deletedObjects containsObject:object]) {
            [_updatedObjects addObject:object];
            [object _setUpdated:YES];
        }
        _hasChanges = YES;

        if (_undoManager != nil && [_undoManager isUndoRegistrationEnabled]) {
            id oldVal = [change objectForKey:NSKeyValueChangeOldKey];
            if (oldVal != nil) {
                NSDictionary *info = [NSDictionary dictionaryWithObjectsAndKeys:
                    object, @"object",
                    keyPath, @"key",
                    oldVal, @"value",
                    nil];
                [_undoManager registerUndoWithTarget:self selector:@selector(_undoPropertyChange:) object:info];
            }
        }
    }
}

- (BOOL)obtainPermanentIDsForObjects:(NSArray *)objects error:(NSError **)error {
    if (error != NULL)
        *error = nil;

    for (NSManagedObject *check in objects) {
        NSManagedObjectID *checkID = [check objectID];

        if ([checkID isTemporaryID]) {
            NSAtomicStore *store = (NSAtomicStore *)[checkID persistentStore];

            NSMapRemove(_objectIdToObject, checkID);

            if (store == nil && _storeCoordinator != nil && [[_storeCoordinator persistentStores] count] > 0) {
                NSString *storeIdentifier = [checkID storeIdentifier];
                if (storeIdentifier != nil)
                    store = (NSAtomicStore *)[_storeCoordinator _persistentStoreWithIdentifier:storeIdentifier];
                else {
                    store = (NSAtomicStore *)[_storeCoordinator _persistentStoreForObject:check];
                    [checkID setStoreIdentifier:[store identifier]];
                }
                [checkID setPersistentStore:store];
            }

            if (store == nil) {
                if (error != NULL) {
                    *error = [NSError errorWithDomain:NSCocoaErrorDomain
                                                 code:NSPersistentStoreIncompleteSaveError
                                             userInfo:[NSDictionary dictionaryWithObject:@"No persistent store available for object"
                                                                                  forKey:NSLocalizedDescriptionKey]];
                }
                return NO;
            }

            id referenceObject = [store newReferenceObjectForManagedObject:check];
            [checkID setReferenceObject:referenceObject];
            [store _uniqueObjectID:checkID];

            NSMapInsert(_objectIdToObject, checkID, check);
        }
    }

    return YES;
}

- (BOOL)save:(NSError **)errorp {
    for (NSManagedObject *deleted in _deletedObjects) {
        if (![deleted validateForDelete:errorp])
            return NO;
    }
    for (NSManagedObject *inserted in _insertedObjects) {
        if (![_deletedObjects containsObject:inserted] && ![inserted validateForInsert:errorp])
            return NO;
    }
    for (NSManagedObject *updated in _updatedObjects) {
        if (![_deletedObjects containsObject:updated] && ![_insertedObjects containsObject:updated] &&
            ![updated validateForUpdate:errorp])
            return NO;
    }

    NSMutableArray *errors = [NSMutableArray array];
    NSMutableArray *errorStores = [NSMutableArray array];
    NSError *idError = nil;
    NSMutableSet *affectedStores = [NSMutableSet set];

    NSSet *savedInserted = [NSSet setWithSet:_insertedObjects];
    NSSet *savedUpdated = [NSSet setWithSet:_updatedObjects];
    NSSet *savedDeleted = [NSSet setWithSet:_deletedObjects];

    [[NSNotificationCenter defaultCenter] postNotificationName:NSManagedObjectContextWillSaveNotification object:self];

    for (NSManagedObject *obj in savedDeleted)
        [obj willSave];
    for (NSManagedObject *obj in savedInserted) {
        if (![savedDeleted containsObject:obj])
            [obj willSave];
    }
    for (NSManagedObject *obj in savedUpdated) {
        if (![savedDeleted containsObject:obj] && ![savedInserted containsObject:obj])
            [obj willSave];
    }

    for (NSManagedObject *deleted in savedDeleted) {
        if (_storeCoordinator != nil && [[_storeCoordinator persistentStores] count] > 0) {
            NSAtomicStore *store = (NSAtomicStore *)[_storeCoordinator _persistentStoreForObject:deleted];
            if ([store isKindOfClass:[NSAtomicStore class]]) {
                NSAtomicStoreCacheNode *node = [store cacheNodeForObjectID:[deleted objectID]];
                if (node != nil)
                    [store willRemoveCacheNodes:[NSSet setWithObject:node]];
            }
            if (store != nil)
                [affectedStores addObject:store];
        }

        [self _removeObserversForObject:deleted];
        NSMapRemove(_objectIdToObject, [deleted objectID]);
        [_registeredObjects removeObject:deleted];
        [_insertedObjects removeObject:deleted];
        [_updatedObjects removeObject:deleted];
        [deleted _didSaveResetState];
    }
    [_deletedObjects removeAllObjects];

    if ([_insertedObjects count] > 0 && ![self obtainPermanentIDsForObjects:[_insertedObjects allObjects] error:&idError]) {
        NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
        [userInfo setObject:@"obtainPermanentIDsForObjects failed" forKey:NSLocalizedDescriptionKey];
        if (idError != nil)
            [userInfo setObject:idError forKey:NSUnderlyingErrorKey];

        if (errorp != NULL)
            *errorp = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreIncompleteSaveError userInfo:userInfo];

        return NO;
    }

    for (NSManagedObject *inserted in [[_insertedObjects copy] autorelease]) {
        NSAtomicStore *store = (NSAtomicStore *)[_storeCoordinator _persistentStoreForObject:inserted];
        if ([store isKindOfClass:[NSAtomicStore class]]) {
            NSAtomicStoreCacheNode *node = [store newCacheNodeForManagedObject:inserted];
            if (node != nil) {
                [store addCacheNodes:[NSSet setWithObject:node]];
                [node release];
            }
        }
        if (store != nil)
            [affectedStores addObject:store];
        [inserted _didSaveResetState];
    }
    [_insertedObjects removeAllObjects];

    for (NSManagedObject *updated in [[_updatedObjects copy] autorelease]) {
        if ([savedInserted containsObject:updated]) {
            [_updatedObjects removeObject:updated];
            continue;
        }
        NSAtomicStore *store = (NSAtomicStore *)[_storeCoordinator _persistentStoreForObject:updated];
        if ([store isKindOfClass:[NSAtomicStore class]]) {
            NSAtomicStoreCacheNode *node = [store cacheNodeForObjectID:[updated objectID]];
            if (node != nil)
                [store updateCacheNode:node fromManagedObject:updated];
        }
        if (store != nil)
            [affectedStores addObject:store];
        [updated _didSaveResetState];
    }
    [_updatedObjects removeAllObjects];

    for (NSPersistentStore *store in affectedStores) {
        NSError *saveError = nil;

        if ([store isKindOfClass:[NSAtomicStore class]]) {
            NSAtomicStore *atomicStore = (NSAtomicStore *)store;

            if (![atomicStore save:&saveError]) {
                [errorStores addObject:atomicStore];
                if (saveError != nil)
                    [errors addObject:saveError];
            }
        }
    }

    _hasChanges = NO;

    NSDictionary *noteInfo = [NSDictionary dictionaryWithObjectsAndKeys:
        savedInserted, NSInsertedObjectsKey,
        savedUpdated, NSUpdatedObjectsKey,
        savedDeleted, NSDeletedObjectsKey,
        nil];
    [[NSNotificationCenter defaultCenter] postNotificationName:NSManagedObjectContextDidSaveNotification
                                                        object:self
                                                      userInfo:noteInfo];

    if ([errors count] == 0)
        return YES;

    NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
    [userInfo setObject:@"Unable to save managed object context" forKey:NSLocalizedDescriptionKey];
    [userInfo setObject:errorStores forKey:NSAffectedStoresErrorKey];
    [userInfo setObject:errors forKey:NSDetailedErrorsKey];

    if (errorp != NULL)
        *errorp = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreIncompleteSaveError userInfo:userInfo];

    return NO;
}

- (void)mergeChangesFromContextDidSaveNotification:(NSNotification *)notification {
    NSDictionary *userInfo = [notification userInfo];
    if (userInfo == nil)
        return;

    NSSet *deleted = [userInfo objectForKey:NSDeletedObjectsKey];
    for (NSManagedObject *obj in deleted) {
        NSManagedObject *local = [self objectRegisteredForID:[obj objectID]];
        if (local != nil) {
            [self _removeObserversForObject:local];
            NSMapRemove(_objectIdToObject, [local objectID]);
            [_registeredObjects removeObject:local];
            [_insertedObjects removeObject:local];
            [_updatedObjects removeObject:local];
            [_deletedObjects removeObject:local];
        }
    }

    NSSet *updated = [userInfo objectForKey:NSUpdatedObjectsKey];
    for (NSManagedObject *obj in updated) {
        NSManagedObject *local = [self objectRegisteredForID:[obj objectID]];
        if (local != nil)
            [self refreshObject:local mergeChanges:YES];
    }

    NSSet *refreshed = [userInfo objectForKey:NSRefreshedObjectsKey];
    for (NSManagedObject *obj in refreshed) {
        NSManagedObject *local = [self objectRegisteredForID:[obj objectID]];
        if (local != nil)
            [self refreshObject:local mergeChanges:YES];
    }

    NSSet *inserted = [userInfo objectForKey:NSInsertedObjectsKey];
    for (NSManagedObject *obj in inserted) {
        NSManagedObjectID *objID = [obj objectID];
        if (![objID isTemporaryID] && [self objectRegisteredForID:objID] == nil)
            [self objectWithID:objID];
    }

    [self _updateHasChanges];
}

- (BOOL)commitEditing {
    NSSet *editors = [NSSet setWithSet:[self _editorsSet]];
    for (id editor in editors) {
        if ([editor respondsToSelector:@selector(commitEditing)]) {
            if (![editor commitEditing])
                return NO;
        }
    }
    return YES;
}

- (void)commitEditingWithDelegate:(id)delegate didCommitSelector:(SEL)didCommitSelector contextInfo:(void *)contextInfo {
    BOOL committed = [self commitEditing];
    if (delegate != nil && didCommitSelector != NULL && [delegate respondsToSelector:didCommitSelector]) {
        NSMethodSignature *sig = [delegate methodSignatureForSelector:didCommitSelector];
        if (sig != nil) {
            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
            [inv setTarget:delegate];
            [inv setSelector:didCommitSelector];
            [inv setArgument:&self atIndex:2];
            [inv setArgument:&committed atIndex:3];
            [inv setArgument:&contextInfo atIndex:4];
            [inv invoke];
        }
    }
}

- (void)discardEditing {
    NSSet *editors = [NSSet setWithSet:[self _editorsSet]];
    for (id editor in editors) {
        if ([editor respondsToSelector:@selector(discardEditing)])
            [editor discardEditing];
    }
    [[self _editorsSet] removeAllObjects];
}

- (void)objectDidBeginEditing:(id)editor {
    if (editor != nil)
        [[self _editorsSet] addObject:editor];
}

- (void)objectDidEndEditing:(id)editor {
    if (editor != nil)
        [[self _editorsSet] removeObject:editor];
}

@end
