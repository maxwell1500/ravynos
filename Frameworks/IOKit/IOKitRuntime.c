/*
 * IOKit.framework runtime for ravynOS.
 *
 * The userland half of IOKit: the registry iteration, notification, power
 * management and HID APIs that third-party applications and drivers link
 * against.  There is no IOKit registry in the kernel yet, so these answer with
 * the honest "nothing is registered" result -- an empty iterator, a NULL
 * property, kIOReturnNotFound -- instead of returning uninitialised memory or
 * trapping on a NULL port.
 *
 * The shapes matter more than the data here: a caller doing
 *
 *     io_service_t service = IOServiceGetMatchingService(...);
 *     if (service) { ... }
 *
 * must get 0, and a caller doing
 *
 *     io_iterator_t it = 0;
 *     if (IOServiceGetMatchingServices(..., &it) == KERN_SUCCESS) {
 *         while ((service = IOIteratorNext(it))) { ... }
 *     }
 *
 * must get a valid, empty iterator it can release.  Both are implemented that
 * way on purpose.
 */

#include <CoreFoundation/CoreFoundation.h>
extern CFMutableDictionaryRef _CFDictionaryCreateMutableObjC(CFAllocatorRef, CFIndex);
#include <mach/mach.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* ------------------------------------------------------------------ */
/* Ports and iterators                                                 */
/* ------------------------------------------------------------------ */

CFTypeID IOMainPortGetTypeID(void);
CFTypeID IOMainPortGetTypeID(void) {
    /* Ports are plain mach ports on macOS too; there is no CF type. */
    return 0;
}

kern_return_t IOMasterPort(mach_port_t bootstrapPort, mach_port_t *masterPort) {
    (void)bootstrapPort;
    if (masterPort) *masterPort = MACH_PORT_NULL;
    return KERN_SUCCESS;
}

kern_return_t IOMainPort(mach_port_t bootstrapPort, mach_port_t *mainPort) {
    return IOMasterPort(bootstrapPort, mainPort);
}

mach_port_t IOMasterPortDefaultValue = MACH_PORT_NULL;
mach_port_t IOMainPortDefaultValue = MACH_PORT_NULL;
const mach_port_t kIOMasterPortDefault = MACH_PORT_NULL;
const mach_port_t kIOMainPortDefault = MACH_PORT_NULL;

/* An iterator carries a small array of io_object_t.  Today it is always
 * empty, but the type is a real object so IOObjectRelease and
 * IOIteratorNext have something to operate on. */
typedef struct IORavynIterator {
    uint32_t magic;
    CFIndex count;
    CFIndex index;
    io_object_t *objects;
} IORavynIterator;

#define RAVYN_ITERATOR_MAGIC 0x494F4954u   /* 'IOIT' */
#define RAVYN_OBJECT_MAGIC   0x494F424Au   /* 'IOBJ' */

typedef struct IORavynObject {
    uint32_t magic;
    uint32_t retainCount;
    io_object_t id;
    char className[64];
    char name[128];
    uint64_t entryID;
} IORavynObject;

static uint32_t g_next_entry_id = 1;

/* io_object_t and io_iterator_t are mach_port_t, a 32-bit name.  The real
 * objects are heap pointers, so handing the pointer out truncated the top
 * 32 bits and every later IOIteratorNext read that half-address as a
 * struct (measured: IOIteratorNext+0xc with rdi=0x07462e40).  Handles are
 * small integers into this table instead. */
#define RAVYN_MAX_HANDLES 512
static void *g_handles[RAVYN_MAX_HANDLES];

static uint32_t handle_register(void *pointer) {
    uint32_t i;
    for (i = 0; i < RAVYN_MAX_HANDLES; i++) {
        if (g_handles[i] == NULL) {
            g_handles[i] = pointer;
            return i + 1;
        }
    }
    return 0;
}

static void *handle_lookup(uint32_t handle) {
    if (handle == 0 || handle > RAVYN_MAX_HANDLES) return NULL;
    return g_handles[handle - 1];
}

static void handle_unregister(void *pointer) {
    uint32_t i;
    for (i = 0; i < RAVYN_MAX_HANDLES; i++) {
        if (g_handles[i] == pointer) {
            g_handles[i] = NULL;
            return;
        }
    }
}

static IORavynIterator *iterator_create(CFIndex capacity) {
    IORavynIterator *it = (IORavynIterator *)calloc(1, sizeof(IORavynIterator));
    if (!it) return NULL;
    it->magic = RAVYN_ITERATOR_MAGIC;
    it->objects = capacity ? (io_object_t *)calloc((size_t)capacity, sizeof(io_object_t)) : NULL;
    it->count = 0;
    it->index = 0;
    return it;
}

static IORavynObject *object_create(const char *className, const char *name) {
    IORavynObject *obj = (IORavynObject *)calloc(1, sizeof(IORavynObject));
    if (!obj) return NULL;
    obj->magic = RAVYN_OBJECT_MAGIC;
    obj->retainCount = 1;
    obj->id = handle_register(obj);
    if (obj->id == 0) {
        free(obj);
        return NULL;
    }
    obj->entryID = g_next_entry_id++;
    if (className) {
        strncpy(obj->className, className, sizeof(obj->className) - 1);
    }
    if (name) {
        strncpy(obj->name, name, sizeof(obj->name) - 1);
    }
    return obj;
}

static IORavynObject *object_for(io_object_t object) {
    IORavynObject *obj = (IORavynObject *)handle_lookup(object);
    if (obj == NULL || obj->magic != RAVYN_OBJECT_MAGIC) return NULL;
    return obj;
}

kern_return_t IOObjectRetain(io_object_t object) {
    IORavynObject *obj = object_for(object);
    if (!obj) return kIOReturnBadArgument;
    obj->retainCount++;
    return KERN_SUCCESS;
}

kern_return_t IOObjectRelease(io_object_t object) {
    void *pointer;
    if (object == 0) return KERN_SUCCESS;
    pointer = handle_lookup(object);
    if (pointer == NULL) return kIOReturnBadArgument;
    if (((IORavynObject *)pointer)->magic == RAVYN_OBJECT_MAGIC) {
        IORavynObject *obj = (IORavynObject *)pointer;
        if (obj->retainCount > 0) {
            obj->retainCount--;
        }
        if (obj->retainCount == 0) {
            obj->magic = 0;
            handle_unregister(obj);
            free(obj);
        }
        return KERN_SUCCESS;
    }
    if (((IORavynIterator *)pointer)->magic == RAVYN_ITERATOR_MAGIC) {
        IORavynIterator *it = (IORavynIterator *)pointer;
        it->magic = 0;
        handle_unregister(it);
        free(it->objects);
        free(it);
        return KERN_SUCCESS;
    }
    return kIOReturnBadArgument;
}

io_object_t IOIteratorNext(io_iterator_t iterator) {
    IORavynIterator *it = (IORavynIterator *)handle_lookup(iterator);
    if (it == NULL || it->magic != RAVYN_ITERATOR_MAGIC) return 0;
    if (it->index >= it->count) return 0;
    io_object_t result = it->objects[it->index++];
    if (result) IOObjectRetain(result);
    return result;
}

void IOIteratorReset(io_iterator_t iterator) {
    IORavynIterator *it = (IORavynIterator *)handle_lookup(iterator);
    if (it == NULL || it->magic != RAVYN_ITERATOR_MAGIC) return;
    it->index = 0;
}

boolean_t IOIteratorIsValid(io_iterator_t iterator) {
    IORavynIterator *it = (IORavynIterator *)handle_lookup(iterator);
    return (it != NULL && it->magic == RAVYN_ITERATOR_MAGIC) ? true : false;
}

kern_return_t IOIteratorRetain(io_iterator_t iterator) {
    (void)iterator;
    return KERN_SUCCESS;
}

kern_return_t IOServiceGetMatchingServices(mach_port_t masterPort, CFDictionaryRef matching,
                                           io_iterator_t *existing) {
    (void)masterPort;
    if (existing) *existing = 0;
    if (existing == NULL) return kIOReturnBadArgument;
    /* `matching` is consumed by this call on macOS; release it to keep the
     * caller's +1 balanced the way the API contract requires. */
    if (matching) CFRelease(matching);
    IORavynIterator *it = iterator_create(0);
    if (!it) return kIOReturnNoMemory;
    *existing = (io_iterator_t)handle_register(it);
    return KERN_SUCCESS;
}

io_service_t IOServiceGetMatchingService(mach_port_t masterPort, CFDictionaryRef matching) {
    (void)masterPort;
    if (matching) CFRelease(matching);
    return 0;
}

CFMutableDictionaryRef IOServiceMatching(const char *name) {
    if (name == NULL) return NULL;
    CFMutableDictionaryRef dict = CFDictionaryCreateMutable(kCFAllocatorDefault, 1,
                                                            &kCFTypeDictionaryKeyCallBacks,
                                                            &kCFTypeDictionaryValueCallBacks);
    if (!dict) return NULL;
    CFStringRef key = CFStringCreateWithCString(kCFAllocatorDefault, "IOProviderClass", kCFStringEncodingUTF8);
    CFStringRef value = CFStringCreateWithCString(kCFAllocatorDefault, name, kCFStringEncodingUTF8);
    if (key && value) {
        CFDictionarySetValue(dict, key, value);
    }
    if (key) CFRelease(key);
    if (value) CFRelease(value);
    return dict;
}

CFMutableDictionaryRef IOServiceNameMatching(const char *name) {
    if (name == NULL) return NULL;
    CFMutableDictionaryRef dict = CFDictionaryCreateMutable(kCFAllocatorDefault, 1,
                                                            &kCFTypeDictionaryKeyCallBacks,
                                                            &kCFTypeDictionaryValueCallBacks);
    if (!dict) return NULL;
    CFStringRef key = CFStringCreateWithCString(kCFAllocatorDefault, "IONameMatch", kCFStringEncodingUTF8);
    CFStringRef value = CFStringCreateWithCString(kCFAllocatorDefault, name, kCFStringEncodingUTF8);
    if (key && value) {
        CFDictionarySetValue(dict, key, value);
    }
    if (key) CFRelease(key);
    if (value) CFRelease(value);
    return dict;
}

CFMutableDictionaryRef IOBSDNameMatching(mach_port_t masterPort, uint32_t options, const char *bsdName) {
    (void)masterPort;
    (void)options;
    if (bsdName == NULL) return NULL;
    CFMutableDictionaryRef dict = CFDictionaryCreateMutable(kCFAllocatorDefault, 1,
                                                            &kCFTypeDictionaryKeyCallBacks,
                                                            &kCFTypeDictionaryValueCallBacks);
    if (!dict) return NULL;
    CFStringRef key = CFStringCreateWithCString(kCFAllocatorDefault, "IOBSDName", kCFStringEncodingUTF8);
    CFStringRef value = CFStringCreateWithCString(kCFAllocatorDefault, bsdName, kCFStringEncodingUTF8);
    if (key && value) {
        CFDictionarySetValue(dict, key, value);
    }
    if (key) CFRelease(key);
    if (value) CFRelease(value);
    return dict;
}

CFMutableDictionaryRef IORegistryEntryIDMatching(uint64_t entryID) {
    CFMutableDictionaryRef dict = CFDictionaryCreateMutable(kCFAllocatorDefault, 1,
                                                            &kCFTypeDictionaryKeyCallBacks,
                                                            &kCFTypeDictionaryValueCallBacks);
    if (!dict) return NULL;
    CFStringRef key = CFStringCreateWithCString(kCFAllocatorDefault, "IORegistryEntryID", kCFStringEncodingUTF8);
    CFNumberRef value = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &entryID);
    if (key && value) {
        CFDictionarySetValue(dict, key, value);
    }
    if (key) CFRelease(key);
    if (value) CFRelease(value);
    return dict;
}

CFMutableDictionaryRef IORegistryEntryMatching(uint64_t entryID) {
    return IORegistryEntryIDMatching(entryID);
}

io_registry_entry_t IORegistryGetRootEntry(mach_port_t masterPort) {
    (void)masterPort;
    IORavynObject *root = object_create("IORegistryEntry", "Root");
    return root ? (io_registry_entry_t)root->id : 0;
}

kern_return_t IORegistryEntryGetChildIterator(io_registry_entry_t entry, const io_name_t plane,
                                              io_iterator_t *iterator) {
    (void)entry;
    (void)plane;
    if (iterator == NULL) return kIOReturnBadArgument;
    IORavynIterator *it = iterator_create(0);
    if (!it) return kIOReturnNoMemory;
    *iterator = (io_iterator_t)handle_register(it);
    return KERN_SUCCESS;
}

kern_return_t IORegistryEntryGetChildEntry(io_registry_entry_t entry, const io_name_t plane,
                                           io_registry_entry_t *child) {
    (void)entry;
    (void)plane;
    if (child) *child = 0;
    return kIOReturnNoDevice;
}

kern_return_t IORegistryEntryGetParentIterator(io_registry_entry_t entry, const io_name_t plane,
                                               io_iterator_t *iterator) {
    return IORegistryEntryGetChildIterator(entry, plane, iterator);
}

kern_return_t IORegistryEntryGetParentEntry(io_registry_entry_t entry, const io_name_t plane,
                                            io_registry_entry_t *parent) {
    (void)entry;
    (void)plane;
    if (parent) *parent = 0;
    return kIOReturnNoDevice;
}

kern_return_t IORegistryEntryCreateCFProperties(io_registry_entry_t entry,
                                                CFMutableDictionaryRef *properties,
                                                CFAllocatorRef allocator, IOOptionBits options) {
    (void)entry;
    (void)options;
    if (properties == NULL) return kIOReturnBadArgument;
    *properties = _CFDictionaryCreateMutableObjC(
        allocator ? allocator : kCFAllocatorDefault, 0);
    return *properties ? KERN_SUCCESS : kIOReturnNoMemory;
}

CFTypeRef IORegistryEntryCreateCFProperty(io_registry_entry_t entry, CFStringRef key,
                                          CFAllocatorRef allocator, IOOptionBits options) {
    (void)entry;
    (void)key;
    (void)allocator;
    (void)options;
    /* No property exists, which is exactly what a missing registry entry
     * answers.  Callers all handle nil from this call. */
    return NULL;
}

CFTypeRef IORegistryEntrySearchCFProperty(io_registry_entry_t entry, const io_name_t plane,
                                          CFStringRef key, CFAllocatorRef allocator,
                                          IOOptionBits options) {
    (void)entry;
    (void)plane;
    (void)key;
    (void)allocator;
    (void)options;
    return NULL;
}

kern_return_t IORegistryEntrySetCFProperty(io_registry_entry_t entry, CFStringRef key, CFTypeRef value) {
    (void)entry;
    (void)key;
    (void)value;
    return kIOReturnUnsupported;
}

kern_return_t IORegistryEntrySetCFProperties(io_registry_entry_t entry, CFTypeRef properties) {
    (void)entry;
    (void)properties;
    return kIOReturnUnsupported;
}

kern_return_t IORegistryEntryGetProperty(io_registry_entry_t entry, const io_name_t propertyName,
                                         io_struct_inband_t buffer, uint32_t *size) {
    (void)entry;
    (void)propertyName;
    (void)buffer;
    if (size) *size = 0;
    return kIOReturnNotFound;
}

kern_return_t IORegistryEntryGetName(io_registry_entry_t entry, io_name_t name) {
    if (name == NULL) return kIOReturnBadArgument;
    IORavynObject *obj = object_for(entry);
    if (!obj) {
        name[0] = '\0';
        return kIOReturnBadArgument;
    }
    strncpy(name, obj->name, sizeof(io_name_t) - 1);
    return KERN_SUCCESS;
}

kern_return_t IORegistryEntryGetNameInPlane(io_registry_entry_t entry, const io_name_t plane, io_name_t name) {
    (void)plane;
    return IORegistryEntryGetName(entry, name);
}

kern_return_t IORegistryEntryGetLocationInPlane(io_registry_entry_t entry, const io_name_t plane, io_name_t location) {
    (void)entry;
    (void)plane;
    if (location) location[0] = '\0';
    return kIOReturnNotFound;
}

kern_return_t IORegistryEntryGetPath(io_registry_entry_t entry, const io_name_t plane, io_string_t path) {
    (void)entry;
    (void)plane;
    if (path == NULL) return kIOReturnBadArgument;
    strncpy(path, "IOService:/", sizeof(io_string_t) - 1);
    return KERN_SUCCESS;
}

kern_return_t IORegistryEntryGetRegistryEntryID(io_registry_entry_t entry, uint64_t *entryID) {
    if (entryID == NULL) return kIOReturnBadArgument;
    IORavynObject *obj = object_for(entry);
    if (!obj) {
        *entryID = 0;
        return kIOReturnBadArgument;
    }
    *entryID = obj->entryID;
    return KERN_SUCCESS;
}

kern_return_t IORegistryEntryGetChildCount(io_registry_entry_t entry, uint32_t *count) {
    (void)entry;
    if (count) *count = 0;
    return KERN_SUCCESS;
}

kern_return_t IORegistryCreateEnumerator(mach_port_t masterPort, io_iterator_t *iterator) {
    (void)masterPort;
    if (iterator == NULL) return kIOReturnBadArgument;
    IORavynIterator *it = iterator_create(0);
    if (!it) return kIOReturnNoMemory;
    *iterator = (io_iterator_t)handle_register(it);
    return KERN_SUCCESS;
}

kern_return_t IORegistryEnumeratorNextEntry(io_iterator_t iterator, io_registry_entry_t *entry) {
    (void)iterator;
    if (entry) *entry = 0;
    return kIOReturnNotFound;
}

kern_return_t IORegistryEnumeratorNextSibling(io_iterator_t iterator, io_registry_entry_t *entry) {
    return IORegistryEnumeratorNextEntry(iterator, entry);
}

kern_return_t IORegistryEntryGetParentEntryWithProperties(io_registry_entry_t entry, const io_name_t plane,
                                                         io_registry_entry_t *parent) {
    return IORegistryEntryGetParentEntry(entry, plane, parent);
}

boolean_t IOObjectConformsTo(io_object_t object, const io_name_t className) {
    IORavynObject *obj = object_for(object);
    if (!obj || className == NULL) return false;
    return strcmp(obj->className, className) == 0 ? true : false;
}

CFStringRef IOObjectCopyClass(io_object_t object) {
    IORavynObject *obj = object_for(object);
    if (!obj) return NULL;
    return CFStringCreateWithCString(kCFAllocatorDefault, obj->className, kCFStringEncodingUTF8);
}

CFStringRef IOObjectCopySuperclassForClass(CFStringRef className) {
    (void)className;
    return CFStringCreateWithCString(kCFAllocatorDefault, "IORegistryEntry", kCFStringEncodingUTF8);
}

CFStringRef IOObjectCopyBundleIdentifierForClass(CFStringRef className) {
    (void)className;
    return NULL;
}

kern_return_t IOObjectGetClass(io_object_t object, io_name_t className) {
    IORavynObject *obj = object_for(object);
    if (className == NULL) return kIOReturnBadArgument;
    if (!obj) {
        className[0] = '\0';
        return kIOReturnBadArgument;
    }
    strncpy(className, obj->className, sizeof(io_name_t) - 1);
    return KERN_SUCCESS;
}

uint32_t IOObjectGetKernelRetainCount(io_object_t object) {
    IORavynObject *obj = object_for(object);
    return obj ? obj->retainCount : 0;
}

uint32_t IOObjectGetUserRetainCount(io_object_t object) {
    return IOObjectGetKernelRetainCount(object);
}

uint32_t IOObjectGetRetainCount(io_object_t object) {
    return IOObjectGetKernelRetainCount(object);
}

boolean_t IOObjectIsEqualTo(io_object_t object, io_object_t anObject) {
    return (object == anObject) ? true : false;
}

/* ------------------------------------------------------------------ */
/* Opening a service                                                   */
/* ------------------------------------------------------------------ */

kern_return_t IOServiceOpen(io_service_t service, task_port_t owningTask, uint32_t type, io_connect_t *connect) {
    (void)service;
    (void)owningTask;
    (void)type;
    if (connect) *connect = MACH_PORT_NULL;
    return kIOReturnNotPermitted;
}

kern_return_t IOServiceClose(io_connect_t connect) {
    (void)connect;
    return KERN_SUCCESS;
}

kern_return_t IOServiceRequestProbe(io_service_t service, uint32_t options) {
    (void)service;
    (void)options;
    return kIOReturnUnsupported;
}

kern_return_t IOServiceAuthorize(io_service_t service, uint32_t options) {
    (void)service;
    (void)options;
    return kIOReturnUnsupported;
}

kern_return_t IOServiceWaitQuiet(io_service_t service, mach_timespec_t *waitTime) {
    (void)service;
    (void)waitTime;
    return KERN_SUCCESS;
}

kern_return_t IOConnectCallMethod(mach_port_t connection, uint32_t selector,
                                  const uint64_t *input, uint32_t inputCnt,
                                  const void *inputStruct, size_t inputStructCnt,
                                  uint64_t *output, uint32_t *outputCnt,
                                  void *outputStruct, size_t *outputStructCnt) {
    (void)connection; (void)selector; (void)input; (void)inputCnt;
    (void)inputStruct; (void)inputStructCnt; (void)output; (void)outputCnt;
    (void)outputStruct; (void)outputStructCnt;
    return kIOReturnUnsupported;
}

kern_return_t IOConnectCallScalarMethod(mach_port_t connection, uint32_t selector,
                                        const uint64_t *input, uint32_t inputCnt,
                                        uint64_t *output, uint32_t *outputCnt) {
    return IOConnectCallMethod(connection, selector, input, inputCnt, NULL, 0,
                               output, outputCnt, NULL, NULL);
}

kern_return_t IOConnectCallStructMethod(mach_port_t connection, uint32_t selector,
                                        const void *inputStruct, size_t inputStructCnt,
                                        void *outputStruct, size_t *outputStructCnt) {
    return IOConnectCallMethod(connection, selector, NULL, 0, inputStruct, inputStructCnt,
                               NULL, NULL, outputStruct, outputStructCnt);
}

kern_return_t IOConnectCallAsyncMethod(mach_port_t connection, uint32_t selector,
                                       mach_port_t wake_port, uint64_t *reference,
                                       uint32_t referenceCnt, const uint64_t *input,
                                       uint32_t inputCnt, const void *inputStruct,
                                       size_t inputStructCnt, uint64_t *output,
                                       uint32_t *outputCnt, void *outputStruct,
                                       size_t *outputStructCnt) {
    (void)connection; (void)selector; (void)wake_port; (void)reference;
    (void)referenceCnt; (void)input; (void)inputCnt; (void)inputStruct;
    (void)inputStructCnt; (void)output; (void)outputCnt; (void)outputStruct;
    (void)outputStructCnt;
    return kIOReturnUnsupported;
}

kern_return_t IOConnectSetNotificationPort(io_connect_t connect, uint32_t type,
                                           mach_port_t port, uintptr_t reference) {
    (void)connect; (void)type; (void)port; (void)reference;
    return kIOReturnUnsupported;
}

kern_return_t IOConnectMapMemory(io_connect_t connect, uint32_t memoryType, task_port_t intoTask,
                                 mach_vm_address_t *atAddress, mach_vm_size_t *ofSize, IOOptionBits options) {
    (void)connect; (void)memoryType; (void)intoTask; (void)atAddress; (void)ofSize; (void)options;
    return kIOReturnUnsupported;
}

kern_return_t IOConnectUnmapMemory(io_connect_t connect, uint32_t memoryType, task_port_t fromTask,
                                   mach_vm_address_t atAddress) {
    (void)connect; (void)memoryType; (void)fromTask; (void)atAddress;
    return kIOReturnUnsupported;
}

/* ------------------------------------------------------------------ */
/* Notifications                                                       */
/* ------------------------------------------------------------------ */

typedef struct IORavynNotificationPort {
    CFRunLoopSourceRef runLoopSource;
    void *dispatchQueue;
    uint32_t refcon;
} IORavynNotificationPort;

IONotificationPortRef IONotificationPortCreate(mach_port_t masterPort) {
    (void)masterPort;
    IORavynNotificationPort *port = (IORavynNotificationPort *)calloc(1, sizeof(IORavynNotificationPort));
    return (IONotificationPortRef)port;
}

void IONotificationPortDestroy(IONotificationPortRef notify) {
    if (!notify) return;
    IORavynNotificationPort *port = (IORavynNotificationPort *)notify;
    if (port->runLoopSource) CFRelease(port->runLoopSource);
    free(port);
}

mach_port_t IONotificationPortGetMachPort(IONotificationPortRef notify) {
    (void)notify;
    return MACH_PORT_NULL;
}

CFRunLoopSourceRef IONotificationPortGetRunLoopSource(IONotificationPortRef notify) {
    if (!notify) return NULL;
    IORavynNotificationPort *port = (IORavynNotificationPort *)notify;
    if (port->runLoopSource == NULL) {
        CFRunLoopSourceContext context;
        memset(&context, 0, sizeof(context));
        port->runLoopSource = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context);
    }
    return port->runLoopSource;
}

void IONotificationPortSetDispatchQueue(IONotificationPortRef notify, dispatch_queue_t queue) {
    if (!notify) return;
    ((IORavynNotificationPort *)notify)->dispatchQueue = queue;
}

kern_return_t IOServiceAddMatchingNotification(IONotificationPortRef notifyPort, const io_name_t notificationType,
                                               CFDictionaryRef matching, IOServiceMatchingCallback callback,
                                               void *refCon, io_iterator_t *notification) {
    (void)notifyPort;
    (void)notificationType;
    (void)callback;
    (void)refCon;
    if (matching) CFRelease(matching);
    if (notification == NULL) return kIOReturnBadArgument;
    /* An empty iterator, delivered armed-and-drained the way the API requires:
     * the caller then calls IOIteratorNext until it returns 0, which it does
     * immediately. */
    IORavynIterator *it = iterator_create(0);
    if (!it) return kIOReturnNoMemory;
    *notification = (io_iterator_t)handle_register(it);
    return KERN_SUCCESS;
}

kern_return_t IOServiceAddInterestNotification(IONotificationPortRef notifyPort, io_service_t service,
                                               const io_name_t interestType, IOServiceInterestCallback callback,
                                               void *refCon, io_object_t *notification) {
    (void)notifyPort;
    (void)service;
    (void)interestType;
    (void)callback;
    (void)refCon;
    if (notification) *notification = 0;
    return kIOReturnUnsupported;
}

kern_return_t IODataQueueAllocateNotificationPort(mach_port_t *port) {
    if (port) *port = MACH_PORT_NULL;
    return kIOReturnUnsupported;
}

/* ------------------------------------------------------------------ */
/* Power management                                                    */
/* ------------------------------------------------------------------ */

typedef struct IORavynAssertion {
    IOPMAssertionID id;
    CFStringRef name;
    CFStringRef details;
} IORavynAssertion;

static IOPMAssertionID g_next_assertion_id = 1;

IOReturn IOPMAssertionCreateWithName(CFStringRef assertionType, IOPMAssertionLevel assertionLevel,
                                     CFStringRef assertionName, IOPMAssertionID *assertionID) {
    (void)assertionType;
    (void)assertionLevel;
    if (assertionID == NULL) return kIOReturnBadArgument;
    *assertionID = g_next_assertion_id++;
    if (assertionName) {
        /* Not retained: assertions here are bookkeeping only, and retaining a
         * caller's string would leak it for the lifetime of the process. */
    }
    return kIOReturnSuccess;
}

IOReturn IOPMAssertionCreateWithDescription(CFStringRef assertionType, CFStringRef name,
                                            CFStringRef details, CFStringRef humanReadableReason,
                                            CFStringRef localizationBundlePath, CFTimeInterval timeout,
                                            CFStringRef timeoutAction, IOPMAssertionID *assertionID) {
    (void)assertionType; (void)name; (void)details; (void)humanReadableReason;
    (void)localizationBundlePath; (void)timeout; (void)timeoutAction;
    if (assertionID) *assertionID = g_next_assertion_id++;
    return kIOReturnSuccess;
}

IOReturn IOPMAssertionCreateWithProperties(CFDictionaryRef properties, IOPMAssertionID *assertionID) {
    (void)properties;
    if (assertionID) *assertionID = g_next_assertion_id++;
    return kIOReturnSuccess;
}

IOReturn IOPMAssertionRelease(IOPMAssertionID assertionID) {
    (void)assertionID;
    return kIOReturnSuccess;
}

IOReturn IOPMAssertionDeclareUserActivity(CFStringRef assertionName, IOPMUserActiveType userType,
                                         IOPMAssertionID *assertionID) {
    (void)assertionName;
    (void)userType;
    if (assertionID) *assertionID = g_next_assertion_id++;
    return kIOReturnSuccess;
}

IOReturn IOPMAssertionSetProperty(IOPMAssertionID assertionID, CFStringRef property, CFTypeRef value) {
    (void)assertionID;
    (void)property;
    (void)value;
    return kIOReturnUnsupported;
}

CFDictionaryRef IOPMAssertionCopyProperties(IOPMAssertionID assertionID) {
    (void)assertionID;
    return CFDictionaryCreate(kCFAllocatorDefault, NULL, NULL, 0,
                              &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
}

IOReturn IOPMCopyAssertionsStatus(CFDictionaryRef *assertionsStatus) {
    if (assertionsStatus == NULL) return kIOReturnBadArgument;
    *assertionsStatus = CFDictionaryCreate(kCFAllocatorDefault, NULL, NULL, 0,
                                           &kCFTypeDictionaryKeyCallBacks,
                                           &kCFTypeDictionaryValueCallBacks);
    return kIOReturnSuccess;
}

IOReturn IOPMCopyAssertionsByProcess(CFDictionaryRef *assertionsByProcess) {
    return IOPMCopyAssertionsStatus(assertionsByProcess);
}

IOReturn IOPMCopyAssertionsByType(CFDictionaryRef *assertionsByType) {
    return IOPMCopyAssertionsStatus(assertionsByType);
}

CFStringRef IOPMAssertionCopyName(IOPMAssertionID assertionID) {
    (void)assertionID;
    return NULL;
}

/* The tree's IOPMLib.h declares no power-source (IOPS*) API and IOHIDLib.h
 * declares no IOHIDManager API, so there is nothing to implement here.  A
 * caller that needs them fails at link time with a named symbol rather than
 * running against a stub whose signature disagrees with its own header. */

/* ------------------------------------------------------------------ */
/* System power                                                        */
/* ------------------------------------------------------------------ */

/*
 * System power notification registration.  Provide a real IONotificationPortRef
 * and tracked root-domain/notifier handles so callers (such as Firefox's power
 * observer) can register, attach the runloop source, and cleanly deregister
 * without spurious failure warnings.
 */
io_connect_t IORegisterForSystemPower(void *refcon,
                                      IONotificationPortRef *thePortRef,
                                      IOServiceInterestCallback callback,
                                      io_object_t *notifier) {
    IORavynObject *rootObj;
    IORavynObject *notifierObj;
    io_connect_t rootHandle;
    io_object_t notifierHandle;
    IONotificationPortRef port;

    (void)refcon;
    (void)callback;
    if (thePortRef != NULL) *thePortRef = NULL;
    if (notifier != NULL) *notifier = IO_OBJECT_NULL;

    port = IONotificationPortCreate(kIOMasterPortDefault);
    if (port == NULL)
        return IO_OBJECT_NULL;

    rootObj = (IORavynObject *)calloc(1, sizeof(IORavynObject));
    notifierObj = (IORavynObject *)calloc(1, sizeof(IORavynObject));
    if (rootObj == NULL || notifierObj == NULL) {
        free(rootObj);
        free(notifierObj);
        IONotificationPortDestroy(port);
        return IO_OBJECT_NULL;
    }

    rootObj->magic = RAVYN_OBJECT_MAGIC;
    rootObj->retainCount = 1;
    strlcpy(rootObj->className, "IOPMrootDomain", sizeof(rootObj->className));
    strlcpy(rootObj->name, "IOPMrootDomain", sizeof(rootObj->name));
    rootObj->entryID = g_next_entry_id++;
    rootHandle = (io_connect_t)handle_register(rootObj);
    rootObj->id = rootHandle;

    notifierObj->magic = RAVYN_OBJECT_MAGIC;
    notifierObj->retainCount = 1;
    strlcpy(notifierObj->className, "IOPMSystemPowerNotifier", sizeof(notifierObj->className));
    strlcpy(notifierObj->name, "IOPMSystemPowerNotifier", sizeof(notifierObj->name));
    notifierObj->entryID = g_next_entry_id++;
    notifierHandle = (io_object_t)handle_register(notifierObj);
    notifierObj->id = notifierHandle;

    if (rootHandle == IO_OBJECT_NULL || notifierHandle == IO_OBJECT_NULL) {
        if (rootHandle != IO_OBJECT_NULL) handle_unregister(rootObj);
        if (notifierHandle != IO_OBJECT_NULL) handle_unregister(notifierObj);
        free(rootObj);
        free(notifierObj);
        IONotificationPortDestroy(port);
        return IO_OBJECT_NULL;
    }

    if (thePortRef != NULL) *thePortRef = port;
    else IONotificationPortDestroy(port);
    if (notifier != NULL) *notifier = notifierHandle;
    return rootHandle;
}

IOReturn IODeregisterForSystemPower(io_object_t *notifier) {
    if (notifier != NULL && *notifier != IO_OBJECT_NULL) {
        IOObjectRelease(*notifier);
        *notifier = IO_OBJECT_NULL;
    }
    return kIOReturnSuccess;
}

IOReturn IOAllowPowerChange(io_connect_t kernelPort, long notificationID) {
    (void)kernelPort;
    (void)notificationID;
    return kIOReturnSuccess;
}

IOReturn IOCancelPowerChange(io_connect_t kernelPort, long notificationID) {
    return IOAllowPowerChange(kernelPort, notificationID);
}

#define kIOPSPowerSourcesKey CFSTR("Power Source Information")
#define kIOPSPowerSourceStateKey CFSTR("Power Source State")
#define kIOPSBatteryPowerValue CFSTR("Battery Power")
#define kIOPSACPowerValue CFSTR("AC Power")

/* No battery or UPS is enumerated, so the snapshot is an empty dictionary
 * holding an empty source list; the description lookup then returns NULL,
 * which callers treat as "no such source". */
CFTypeRef IOPSCopyPowerSourcesInfo(void) {
    CFMutableDictionaryRef info = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFMutableArrayRef sources = CFArrayCreateMutable(kCFAllocatorDefault, 0,
        &kCFTypeArrayCallBacks);
    if (sources != NULL) {
        CFDictionarySetValue(info, kIOPSPowerSourcesKey, sources);
        CFRelease(sources);
    }
    return info;
}

CFArrayRef IOPSCopyPowerSourcesList(CFTypeRef blob) {
    if (blob == NULL) return CFArrayCreate(kCFAllocatorDefault, NULL, 0, &kCFTypeArrayCallBacks);
    CFTypeRef sources = CFDictionaryGetValue((CFDictionaryRef)blob, kIOPSPowerSourcesKey);
    if (sources != NULL && CFGetTypeID(sources) == CFArrayGetTypeID())
        return CFRetain(sources);
    return CFArrayCreate(kCFAllocatorDefault, NULL, 0, &kCFTypeArrayCallBacks);
}

CFDictionaryRef IOPSGetPowerSourceDescription(CFTypeRef blob, CFTypeRef ps) {
    (void)blob;
    (void)ps;
    return NULL;
}

typedef void (*IOPowerSourceCallbackType)(void *context);

CFRunLoopSourceRef IOPSNotificationCreateRunLoopSource(IOPowerSourceCallbackType callback,
                                                       void *context) {
    (void)callback;
    (void)context;
    return NULL;
}

/* The registry exists only as the userland object table above, which is
 * empty, so every request for children yields a valid empty iterator. */
kern_return_t IORegistryEntryCreateIterator(io_registry_entry_t entry,
                                            const io_name_t plane,
                                            IOOptionBits options,
                                            io_iterator_t *iterator) {
    IORavynIterator *it;
    (void)entry;
    (void)plane;
    (void)options;
    if (iterator == NULL) return kIOReturnBadArgument;
    *iterator = 0;
    it = iterator_create(0);
    if (!it) return kIOReturnNoMemory;
    *iterator = (io_iterator_t)handle_register(it);
    return KERN_SUCCESS;
}

/* ------------------------------------------------------------------ */
/* HID                                                                 */
/* ------------------------------------------------------------------ */

/*
 * There is no HID event system reachable from userland yet, so creating a
 * manager fails the way it does on a machine with no IOHIDSystem: NULL.
 * Every operation below is then a no-op on that NULL handle.  Gecko treats
 * a nil manager as "gamepads and raw HID unavailable" and carries on; the
 * alternative (a fake manager with no devices) would make it wait for
 * matching callbacks that can never arrive.
 */
/* The SDK's IOKit headers do not carry the complete HID include graph
 * (IOHIDKeys.h asks for IOKit/hidsystem/IOHIDParameter.h, which the SDK
 * does not ship), so the manager types are declared here with Apple's
 * ABI: opaque reference and callback signatures. */
typedef struct __IOHIDManager *IOHIDManagerRef;
typedef struct __IOHIDDevice *IOHIDDeviceRef;
typedef struct __IOHIDValue *IOHIDValueRef;
typedef uint32_t IOHIDReportType;
typedef void (*IOHIDDeviceCallback)(void *context, IOReturn result, void *sender, IOHIDDeviceRef device);
typedef void (*IOHIDReportCallback)(void *context, IOReturn result, void *sender,
    IOHIDReportType type, uint32_t reportID, uint8_t *report, CFIndex reportLength);
typedef void (*IOHIDValueCallback)(void *context, IOReturn result, void *sender, IOHIDValueRef value);

IOHIDManagerRef IOHIDManagerCreate(CFAllocatorRef allocator, IOOptionBits options) {
    static int logged;
    (void)allocator;
    (void)options;
    if (!logged) {
        static const char message[] =
            "[compat] IOKit: IOHIDManagerCreate: no HID event system\n";
        logged = 1;
        write(2, message, sizeof(message) - 1);
    }
    return NULL;
}

IOReturn IOHIDManagerOpen(IOHIDManagerRef manager, IOOptionBits options) {
    (void)manager;
    (void)options;
    return kIOReturnNotReady;
}

IOReturn IOHIDManagerClose(IOHIDManagerRef manager, IOOptionBits options) {
    (void)manager;
    (void)options;
    return kIOReturnSuccess;
}

CFTypeRef IOHIDManagerGetProperty(IOHIDManagerRef manager, CFStringRef key) {
    (void)manager;
    (void)key;
    return NULL;
}

void IOHIDManagerScheduleWithRunLoop(IOHIDManagerRef manager, CFRunLoopRef runLoop,
                                     CFStringRef runLoopMode) {
    (void)manager;
    (void)runLoop;
    (void)runLoopMode;
}

void IOHIDManagerUnscheduleFromRunLoop(IOHIDManagerRef manager, CFRunLoopRef runLoop,
                                       CFStringRef runLoopMode) {
    (void)manager;
    (void)runLoop;
    (void)runLoopMode;
}

void IOHIDManagerSetDeviceMatching(IOHIDManagerRef manager, CFDictionaryRef matching) {
    (void)manager;
    if (matching != NULL) CFRelease(matching);
}

void IOHIDManagerSetDeviceMatchingMultiple(IOHIDManagerRef manager, CFArrayRef multiple) {
    (void)manager;
    if (multiple != NULL) CFRelease(multiple);
}

void IOHIDManagerSetInputValueMatching(IOHIDManagerRef manager, CFDictionaryRef matching) {
    (void)manager;
    if (matching != NULL) CFRelease(matching);
}

void IOHIDManagerSetInputValueMatchingMultiple(IOHIDManagerRef manager, CFArrayRef multiple) {
    (void)manager;
    if (multiple != NULL) CFRelease(multiple);
}

CFSetRef IOHIDManagerCopyDevices(IOHIDManagerRef manager) {
    (void)manager;
    return CFSetCreate(kCFAllocatorDefault, NULL, 0, &kCFTypeSetCallBacks);
}

void IOHIDManagerRegisterDeviceMatchingCallback(IOHIDManagerRef manager,
                                                IOHIDDeviceCallback callback,
                                                void *context) {
    (void)manager; (void)callback; (void)context;
}

void IOHIDManagerRegisterDeviceRemovalCallback(IOHIDManagerRef manager,
                                               IOHIDDeviceCallback callback,
                                               void *context) {
    (void)manager; (void)callback; (void)context;
}

void IOHIDManagerRegisterInputReportCallback(IOHIDManagerRef manager,
                                             IOHIDReportCallback callback,
                                             void *context) {
    (void)manager; (void)callback; (void)context;
}

void IOHIDManagerRegisterInputValueCallback(IOHIDManagerRef manager,
                                            IOHIDValueCallback callback,
                                            void *context) {
    (void)manager; (void)callback; (void)context;
}

/* ------------------------------------------------------------------ */
/* IOHID device/element/value accessors                                */
/* ------------------------------------------------------------------ */
/* The manager is NULL here, so these accessors are reached only when a
 * caller hands in an object it obtained elsewhere.  They still must exist:
 * Gecko records them against IOKit at link time, and a missing symbol is a
 * dyld failure at process start, not a runtime "HID unavailable". */
typedef struct __IOHIDElement *IOHIDElementRef;
typedef uint32_t IOHIDElementType;

CFArrayRef IOHIDDeviceCopyMatchingElements(IOHIDDeviceRef device,
                                           CFDictionaryRef matching,
                                           IOOptionBits options) {
    (void)device; (void)options;
    if (matching != NULL) CFRelease(matching);
    return CFArrayCreate(kCFAllocatorDefault, NULL, 0, &kCFTypeArrayCallBacks);
}

CFTypeRef IOHIDDeviceGetProperty(IOHIDDeviceRef device, CFStringRef key) {
    (void)device; (void)key;
    return NULL;
}

void IOHIDDeviceRegisterInputReportCallback(IOHIDDeviceRef device,
                                            uint8_t *report,
                                            CFIndex reportLength,
                                            IOHIDReportCallback callback,
                                            void *context) {
    (void)device; (void)report; (void)reportLength; (void)callback; (void)context;
}

IOReturn IOHIDDeviceSetReport(IOHIDDeviceRef device, IOHIDReportType type,
                              CFIndex reportID, const uint8_t *report,
                              CFIndex reportLength) {
    (void)device; (void)type; (void)reportID; (void)report; (void)reportLength;
    return kIOReturnNotReady;
}

IOHIDDeviceRef IOHIDElementGetDevice(IOHIDElementRef element) {
    (void)element;
    return NULL;
}

CFIndex IOHIDElementGetLogicalMax(IOHIDElementRef element) {
    (void)element;
    return 0;
}

CFIndex IOHIDElementGetLogicalMin(IOHIDElementRef element) {
    (void)element;
    return 0;
}

IOHIDElementType IOHIDElementGetType(IOHIDElementRef element) {
    (void)element;
    return 0;
}

uint32_t IOHIDElementGetUsage(IOHIDElementRef element) {
    (void)element;
    return 0;
}

uint32_t IOHIDElementGetUsagePage(IOHIDElementRef element) {
    (void)element;
    return 0;
}

IOHIDElementRef IOHIDValueGetElement(IOHIDValueRef value) {
    (void)value;
    return NULL;
}

CFIndex IOHIDValueGetIntegerValue(IOHIDValueRef value) {
    (void)value;
    return 0;
}

CFIndex IOHIDValueGetLength(IOHIDValueRef value) {
    (void)value;
    return 0;
}
