/*
 * CoreMIDI -- ravynOS implementation of the CoreMIDI C API.
 *
 * Implements CFRuntime-backed MIDI clients, input/output ports, virtual
 * sources/destinations, object integer/string properties, and packet delivery
 * using exact CoreMIDI C ABI types (MIDIObjectRef = UInt32).
 */
#include "CoreFoundation.h"
#include "CFRuntime.h"
#include <MacTypes.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define MIDI_EXPORT __attribute__((visibility("default")))

/* CoreMIDI status codes */
enum {
	kMIDIInvalidClient = -10830,
	kMIDIInvalidPort = -10831,
	kMIDIWrongEndpointType = -10832,
	kMIDINoConnection = -10833,
	kMIDIUnknownEndpoint = -10834,
	kMIDIUnknownProperty = -10835,
	kMIDIWrongPropertyType = -10836,
	kMIDIObjectNotFound = -10842,
	kMIDIParamErr = -50
};

/* CoreMIDI notification IDs */
typedef SInt32 MIDINotificationMessageID;
enum {
	kMIDIMsgSetupChanged = 1,
	kMIDIMsgObjectAdded = 2,
	kMIDIMsgObjectRemoved = 3,
	kMIDIMsgPropertyChanged = 4
};

typedef SInt32 MIDIObjectType;
enum {
	kMIDIObjectType_Other = -1,
	kMIDIObjectType_Device = 0,
	kMIDIObjectType_Entity = 1,
	kMIDIObjectType_Source = 2,
	kMIDIObjectType_Destination = 3
};

typedef UInt32 MIDIObjectRef;
typedef MIDIObjectRef MIDIClientRef;
typedef MIDIObjectRef MIDIPortRef;
typedef MIDIObjectRef MIDIEndpointRef;
typedef UInt64 MIDITimeStamp;

typedef struct MIDIPacket {
	MIDITimeStamp timeStamp;
	UInt16 length;
	Byte data[256];
} MIDIPacket;

typedef struct MIDIPacketList {
	UInt32 numPackets;
	MIDIPacket packet[1];
} MIDIPacketList;

typedef struct MIDINotification {
	MIDINotificationMessageID messageID;
	UInt32 messageSize;
} MIDINotification;

typedef struct MIDIObjectAddRemoveNotification {
	MIDINotificationMessageID messageID;
	UInt32 messageSize;
	MIDIObjectRef parent;
	MIDIObjectType parentType;
	MIDIObjectRef child;
	MIDIObjectType childType;
} MIDIObjectAddRemoveNotification;

typedef struct MIDIObjectPropertyChangeNotification {
	MIDINotificationMessageID messageID;
	UInt32 messageSize;
	MIDIObjectRef object;
	MIDIObjectType objectType;
	CFStringRef propertyName;
} MIDIObjectPropertyChangeNotification;

typedef void (*MIDINotifyProc)(const MIDINotification *message, void *refCon);
typedef void (*MIDIReadProc)(const MIDIPacketList *pktlist, void *readProcRefCon, void *srcConnRefCon);

/* Exported property key constants (initialized at load time; no -fconstant-cfstrings). */
CFStringRef kMIDIPropertyAdvanceScheduleTimeMuSec MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyCanRoute MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyConnectionUniqueID MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyDeviceID MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyDisplayName MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyDriverDeviceEditorApp MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyDriverOwner MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyDriverVersion MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyIsBroadcast MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyIsDrumMachine MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyIsEffectUnit MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyIsEmbeddedEntity MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyIsMixer MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyIsSampler MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyManufacturer MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyMaxReceiveChannels MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyMaxSysExSpeed MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyMaxTransmitChannels MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyModel MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyName MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyOffline MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyPanDisruptsStereo MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyPrivate MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyReceiveChannels MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyReceivesBankSelectLSB MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyReceivesBankSelectMSB MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyReceivesClock MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyReceivesMTC MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyReceivesNotes MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyReceivesProgramChanges MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertySingleRealtimeEntity MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertySupportsGeneralMIDI MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertySupportsMMC MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertySupportsShowControl MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyTransmitChannels MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyTransmitsBankSelectLSB MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyTransmitsBankSelectMSB MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyTransmitsClock MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyTransmitsMTC MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyTransmitsNotes MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyTransmitsProgramChanges MIDI_EXPORT = NULL;
CFStringRef kMIDIPropertyUniqueID MIDI_EXPORT = NULL;

static void
midi_init_property_keys_impl(void)
{
	struct {
		CFStringRef *slot;
		const char *text;
	} table[] = {
		{ &kMIDIPropertyAdvanceScheduleTimeMuSec, "advanceScheduleTimeMuSec" },
		{ &kMIDIPropertyCanRoute, "canRoute" },
		{ &kMIDIPropertyConnectionUniqueID, "connectionUniqueID" },
		{ &kMIDIPropertyDeviceID, "deviceID" },
		{ &kMIDIPropertyDisplayName, "displayName" },
		{ &kMIDIPropertyDriverDeviceEditorApp, "driverDeviceEditorApp" },
		{ &kMIDIPropertyDriverOwner, "driverOwner" },
		{ &kMIDIPropertyDriverVersion, "driverVersion" },
		{ &kMIDIPropertyIsBroadcast, "isBroadcast" },
		{ &kMIDIPropertyIsDrumMachine, "isDrumMachine" },
		{ &kMIDIPropertyIsEffectUnit, "isEffectUnit" },
		{ &kMIDIPropertyIsEmbeddedEntity, "isEmbeddedEntity" },
		{ &kMIDIPropertyIsMixer, "isMixer" },
		{ &kMIDIPropertyIsSampler, "isSampler" },
		{ &kMIDIPropertyManufacturer, "manufacturer" },
		{ &kMIDIPropertyMaxReceiveChannels, "maxReceiveChannels" },
		{ &kMIDIPropertyMaxSysExSpeed, "maxSysExSpeed" },
		{ &kMIDIPropertyMaxTransmitChannels, "maxTransmitChannels" },
		{ &kMIDIPropertyModel, "model" },
		{ &kMIDIPropertyName, "name" },
		{ &kMIDIPropertyOffline, "offline" },
		{ &kMIDIPropertyPanDisruptsStereo, "panDisruptsStereo" },
		{ &kMIDIPropertyPrivate, "private" },
		{ &kMIDIPropertyReceiveChannels, "receiveChannels" },
		{ &kMIDIPropertyReceivesBankSelectLSB, "receivesBankSelectLSB" },
		{ &kMIDIPropertyReceivesBankSelectMSB, "receivesBankSelectMSB" },
		{ &kMIDIPropertyReceivesClock, "receivesClock" },
		{ &kMIDIPropertyReceivesMTC, "receivesMTC" },
		{ &kMIDIPropertyReceivesNotes, "receivesNotes" },
		{ &kMIDIPropertyReceivesProgramChanges, "receivesProgramChanges" },
		{ &kMIDIPropertySingleRealtimeEntity, "singleRealtimeEntity" },
		{ &kMIDIPropertySupportsGeneralMIDI, "supportsGeneralMIDI" },
		{ &kMIDIPropertySupportsMMC, "supportsMMC" },
		{ &kMIDIPropertySupportsShowControl, "supportsShowControl" },
		{ &kMIDIPropertyTransmitChannels, "transmitChannels" },
		{ &kMIDIPropertyTransmitsBankSelectLSB, "transmitsBankSelectLSB" },
		{ &kMIDIPropertyTransmitsBankSelectMSB, "transmitsBankSelectMSB" },
		{ &kMIDIPropertyTransmitsClock, "transmitsClock" },
		{ &kMIDIPropertyTransmitsMTC, "transmitsMTC" },
		{ &kMIDIPropertyTransmitsNotes, "transmitsNotes" },
		{ &kMIDIPropertyTransmitsProgramChanges, "transmitsProgramChanges" },
		{ &kMIDIPropertyUniqueID, "uniqueID" },
	};

	for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
		if (*table[i].slot == NULL) {
			*table[i].slot = CFStringCreateWithCString(kCFAllocatorDefault,
			    table[i].text, kCFStringEncodingUTF8);
		}
	}
}

static void
midi_ensure_property_keys(void)
{
	static pthread_once_t once = PTHREAD_ONCE_INIT;
	pthread_once(&once, midi_init_property_keys_impl);
}

__attribute__((constructor))
static void
midi_ctor(void)
{
	midi_ensure_property_keys();
}

/* ------------------------------------------------------------------ */
/* CFRuntime object types                                             */
/* ------------------------------------------------------------------ */

enum {
	MIDI_KIND_CLIENT = 1,
	MIDI_KIND_PORT = 2,
	MIDI_KIND_ENDPOINT = 3
};

typedef struct {
	MIDIObjectRef sourceHandle;
	void *connRefCon;
} MIDIConnectionEntry;

typedef struct {
	CFRuntimeBase base;
	int kind;
	MIDIObjectRef handle;
	CFMutableDictionaryRef properties;
} MIDIObjectBase;

typedef struct {
	MIDIObjectBase obj;
	MIDINotifyProc notifyProc;
	void *notifyRefCon;
	MIDIObjectRef *ownedHandles;
	size_t ownedCount;
	size_t ownedCapacity;
} MIDIClientObject;

typedef struct {
	MIDIObjectBase obj;
	MIDIObjectRef clientHandle;
	Boolean isInput;
	MIDIReadProc readProc;
	void *refCon;
	MIDIConnectionEntry *connections;
	size_t connCount;
	size_t connCapacity;
} MIDIPortObject;

typedef struct {
	MIDIObjectBase obj;
	MIDIObjectRef clientHandle;
	Boolean isSource;
	MIDIReadProc readProc;
	void *refCon;
} MIDIEndpointObject;

static void
midi_obj_finalize_base(MIDIObjectBase *obj)
{
	if (obj->properties != NULL) {
		CFRelease(obj->properties);
		obj->properties = NULL;
	}
}

static void
midi_client_finalize(CFTypeRef cf)
{
	MIDIClientObject *client = (MIDIClientObject *)cf;
	free(client->ownedHandles);
	client->ownedHandles = NULL;
	midi_obj_finalize_base(&client->obj);
}

static void
midi_port_finalize(CFTypeRef cf)
{
	MIDIPortObject *port = (MIDIPortObject *)cf;
	free(port->connections);
	port->connections = NULL;
	midi_obj_finalize_base(&port->obj);
}

static void
midi_endpoint_finalize(CFTypeRef cf)
{
	MIDIEndpointObject *ep = (MIDIEndpointObject *)cf;
	midi_obj_finalize_base(&ep->obj);
}

static CFStringRef
midi_client_copy_desc(CFTypeRef cf)
{
	(void)cf;
	return CFStringCreateWithCString(kCFAllocatorDefault, "MIDIClient", kCFStringEncodingUTF8);
}

static CFStringRef
midi_port_copy_desc(CFTypeRef cf)
{
	(void)cf;
	return CFStringCreateWithCString(kCFAllocatorDefault, "MIDIPort", kCFStringEncodingUTF8);
}

static CFStringRef
midi_endpoint_copy_desc(CFTypeRef cf)
{
	(void)cf;
	return CFStringCreateWithCString(kCFAllocatorDefault, "MIDIEndpoint", kCFStringEncodingUTF8);
}

static CFRuntimeClass MIDIClientClass = {
	.version = 0,
	.className = "MIDIClient",
	.finalize = midi_client_finalize,
	.copyDebugDesc = midi_client_copy_desc
};

static CFRuntimeClass MIDIPortClass = {
	.version = 0,
	.className = "MIDIPort",
	.finalize = midi_port_finalize,
	.copyDebugDesc = midi_port_copy_desc
};

static CFRuntimeClass MIDIEndpointClass = {
	.version = 0,
	.className = "MIDIEndpoint",
	.finalize = midi_endpoint_finalize,
	.copyDebugDesc = midi_endpoint_copy_desc
};

static CFTypeID gClientTypeID = _kCFRuntimeNotATypeID;
static CFTypeID gPortTypeID = _kCFRuntimeNotATypeID;
static CFTypeID gEndpointTypeID = _kCFRuntimeNotATypeID;

static void
midi_register_cf_classes_impl(void)
{
	gClientTypeID = _CFRuntimeRegisterClass(&MIDIClientClass);
	gPortTypeID = _CFRuntimeRegisterClass(&MIDIPortClass);
	gEndpointTypeID = _CFRuntimeRegisterClass(&MIDIEndpointClass);
}

static void
midi_ensure_classes(void)
{
	static pthread_once_t once = PTHREAD_ONCE_INIT;
	midi_ensure_property_keys();
	pthread_once(&once, midi_register_cf_classes_impl);
}

/* ------------------------------------------------------------------ */
/* Handle registry and virtual endpoint tables                        */
/* ------------------------------------------------------------------ */

typedef struct {
	MIDIObjectRef handle;
	MIDIObjectBase *object;
} MIDIRegistrySlot;

static pthread_mutex_t gMidiLock = PTHREAD_MUTEX_INITIALIZER;
static MIDIRegistrySlot *gRegistry = NULL;
static size_t gRegistryCount = 0;
static size_t gRegistryCap = 0;
static MIDIObjectRef gNextHandle = 1;
static SInt32 gNextUniqueID = 1000;

static MIDIObjectRef *gSources = NULL;
static size_t gSourceCount = 0;
static size_t gSourceCap = 0;

static MIDIObjectRef *gDestinations = NULL;
static size_t gDestinationCount = 0;
static size_t gDestinationCap = 0;

static Boolean
midi_append_handle(MIDIObjectRef **arr, size_t *count, size_t *cap, MIDIObjectRef h)
{
	if (*count == *cap) {
		size_t newCap = (*cap == 0) ? 8 : (*cap * 2);
		MIDIObjectRef *newArr = realloc(*arr, newCap * sizeof(MIDIObjectRef));
		if (newArr == NULL)
			return false;
		*arr = newArr;
		*cap = newCap;
	}
	(*arr)[(*count)++] = h;
	return true;
}

static void
midi_remove_handle(MIDIObjectRef *arr, size_t *count, MIDIObjectRef h)
{
	for (size_t i = 0; i < *count; i++) {
		if (arr[i] == h) {
			arr[i] = arr[*count - 1];
			(*count)--;
			return;
		}
	}
}

static MIDIObjectRef
midi_registry_insert_locked(MIDIObjectBase *obj)
{
	if (gRegistryCount == gRegistryCap) {
		size_t newCap = (gRegistryCap == 0) ? 16 : (gRegistryCap * 2);
		MIDIRegistrySlot *newReg = realloc(gRegistry, newCap * sizeof(MIDIRegistrySlot));
		if (newReg == NULL)
			return 0;
		gRegistry = newReg;
		gRegistryCap = newCap;
	}
	MIDIObjectRef h = gNextHandle++;
	if (h == 0)
		h = gNextHandle++;
	obj->handle = h;
	gRegistry[gRegistryCount].handle = h;
	gRegistry[gRegistryCount].object = obj;
	gRegistryCount++;
	CFRetain((CFTypeRef)obj);
	return h;
}

static MIDIObjectBase *
midi_registry_lookup_locked(MIDIObjectRef handle)
{
	if (handle == 0)
		return NULL;
	for (size_t i = 0; i < gRegistryCount; i++) {
		if (gRegistry[i].handle == handle)
			return gRegistry[i].object;
	}
	return NULL;
}

static MIDIObjectBase *
midi_registry_remove_locked(MIDIObjectRef handle)
{
	if (handle == 0)
		return NULL;
	for (size_t i = 0; i < gRegistryCount; i++) {
		if (gRegistry[i].handle == handle) {
			MIDIObjectBase *obj = gRegistry[i].object;
			gRegistry[i] = gRegistry[gRegistryCount - 1];
			gRegistryCount--;
			return obj;
		}
	}
	return NULL;
}

static void
midi_init_base_properties(MIDIObjectBase *obj, CFStringRef name)
{
	obj->properties = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
	    &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	if (obj->properties == NULL)
		return;
	if (name != NULL) {
		CFStringRef copy = CFStringCreateCopy(kCFAllocatorDefault, name);
		if (copy != NULL) {
			CFDictionarySetValue(obj->properties, kMIDIPropertyName, copy);
			CFRelease(copy);
		}
	}
	SInt32 uid = gNextUniqueID++;
	CFNumberRef uidNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &uid);
	if (uidNum != NULL) {
		CFDictionarySetValue(obj->properties, kMIDIPropertyUniqueID, uidNum);
		CFRelease(uidNum);
	}
	SInt32 offline = 0;
	CFNumberRef offNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &offline);
	if (offNum != NULL) {
		CFDictionarySetValue(obj->properties, kMIDIPropertyOffline, offNum);
		CFRelease(offNum);
	}
}

static MIDIObjectType
midi_object_type_for_base(const MIDIObjectBase *obj)
{
	if (obj->kind == MIDI_KIND_ENDPOINT) {
		const MIDIEndpointObject *ep = (const MIDIEndpointObject *)obj;
		return ep->isSource ? kMIDIObjectType_Source : kMIDIObjectType_Destination;
	}
	return kMIDIObjectType_Other;
}

typedef struct {
	MIDINotifyProc proc;
	void *refCon;
} MIDINotifyTarget;

static void
midi_broadcast_notification_locked(const MIDINotification *note,
    MIDINotifyTarget **outTargets, size_t *outCount)
{
	(void)note;
	size_t cap = 0;
	*outTargets = NULL;
	*outCount = 0;

	for (size_t i = 0; i < gRegistryCount; i++) {
		MIDIObjectBase *obj = gRegistry[i].object;
		if (obj->kind == MIDI_KIND_CLIENT) {
			MIDIClientObject *c = (MIDIClientObject *)obj;
			if (c->notifyProc != NULL) {
				if (*outCount == cap) {
					size_t newCap = (cap == 0) ? 8 : (cap * 2);
					MIDINotifyTarget *tmp = realloc(*outTargets, newCap * sizeof(MIDINotifyTarget));
					if (tmp == NULL)
						break;
					*outTargets = tmp;
					cap = newCap;
				}
				(*outTargets)[*outCount].proc = c->notifyProc;
				(*outTargets)[*outCount].refCon = c->notifyRefCon;
				(*outCount)++;
			}
		}
	}
}

static void
midi_dispatch_notifications(const MIDINotification *note,
    MIDINotifyTarget *targets, size_t count)
{
	for (size_t i = 0; i < count; i++) {
		if (targets[i].proc != NULL)
			targets[i].proc(note, targets[i].refCon);
	}
	free(targets);
}

static void
midi_disconnect_endpoint_from_all_ports_locked(MIDIEndpointRef endpt)
{
	for (size_t i = 0; i < gRegistryCount; i++) {
		MIDIObjectBase *obj = gRegistry[i].object;
		if (obj->kind == MIDI_KIND_PORT) {
			MIDIPortObject *port = (MIDIPortObject *)obj;
			for (size_t j = 0; j < port->connCount; ) {
				if (port->connections[j].sourceHandle == endpt) {
					port->connections[j] = port->connections[port->connCount - 1];
					port->connCount--;
				} else {
					j++;
				}
			}
		}
	}
}

static void
midi_dispose_handle_locked(MIDIObjectRef handle, MIDIObjectBase **toRelease, size_t *relCount)
{
	MIDIObjectBase *obj = midi_registry_remove_locked(handle);
	if (obj == NULL)
		return;
	if (obj->kind == MIDI_KIND_ENDPOINT) {
		MIDIEndpointObject *ep = (MIDIEndpointObject *)obj;
		if (ep->isSource)
			midi_remove_handle(gSources, &gSourceCount, handle);
		else
			midi_remove_handle(gDestinations, &gDestinationCount, handle);
		midi_disconnect_endpoint_from_all_ports_locked(handle);
	}
	toRelease[(*relCount)++] = obj;
}

/* ------------------------------------------------------------------ */
/* Public CoreMIDI API                                                */
/* ------------------------------------------------------------------ */

OSStatus MIDI_EXPORT
MIDIClientCreate(CFStringRef name, MIDINotifyProc notifyProc, void *notifyRefCon,
    MIDIClientRef *outClient)
{
	midi_ensure_classes();
	if (outClient == NULL)
		return kMIDIParamErr;
	*outClient = 0;

	MIDIClientObject *client = (MIDIClientObject *)_CFRuntimeCreateInstance(
	    kCFAllocatorDefault, gClientTypeID,
	    sizeof(MIDIClientObject) - sizeof(CFRuntimeBase), NULL);
	if (client == NULL)
		return kMIDIParamErr;

	memset((uint8_t *)client + sizeof(CFRuntimeBase), 0,
	    sizeof(MIDIClientObject) - sizeof(CFRuntimeBase));
	client->obj.kind = MIDI_KIND_CLIENT;
	client->notifyProc = notifyProc;
	client->notifyRefCon = notifyRefCon;

	pthread_mutex_lock(&gMidiLock);
	midi_init_base_properties(&client->obj, name);
	MIDIObjectRef handle = midi_registry_insert_locked(&client->obj);
	pthread_mutex_unlock(&gMidiLock);

	CFRelease((CFTypeRef)client);
	if (handle == 0)
		return kMIDIParamErr;

	*outClient = handle;
	return 0;
}

OSStatus MIDI_EXPORT
MIDIClientDispose(MIDIClientRef client)
{
	midi_ensure_classes();
	if (client == 0)
		return kMIDIInvalidClient;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *base = midi_registry_lookup_locked(client);
	if (base == NULL || base->kind != MIDI_KIND_CLIENT) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIInvalidClient;
	}

	MIDIClientObject *clientObj = (MIDIClientObject *)base;
	size_t maxRel = clientObj->ownedCount + 1;
	MIDIObjectBase **toRelease = calloc(maxRel, sizeof(MIDIObjectBase *));
	size_t relCount = 0;

	if (toRelease != NULL) {
		for (size_t i = 0; i < clientObj->ownedCount; i++) {
			midi_dispose_handle_locked(clientObj->ownedHandles[i], toRelease, &relCount);
		}
		midi_dispose_handle_locked(client, toRelease, &relCount);
	}
	pthread_mutex_unlock(&gMidiLock);

	if (toRelease != NULL) {
		for (size_t i = 0; i < relCount; i++)
			CFRelease((CFTypeRef)toRelease[i]);
		free(toRelease);
	}
	return 0;
}

static OSStatus
midi_port_create_common(MIDIClientRef client, CFStringRef portName, Boolean isInput,
    MIDIReadProc readProc, void *refCon, MIDIPortRef *outPort)
{
	midi_ensure_classes();
	if (outPort == NULL)
		return kMIDIParamErr;
	*outPort = 0;
	if (client == 0)
		return kMIDIInvalidClient;

	MIDIPortObject *port = (MIDIPortObject *)_CFRuntimeCreateInstance(
	    kCFAllocatorDefault, gPortTypeID,
	    sizeof(MIDIPortObject) - sizeof(CFRuntimeBase), NULL);
	if (port == NULL)
		return kMIDIParamErr;

	memset((uint8_t *)port + sizeof(CFRuntimeBase), 0,
	    sizeof(MIDIPortObject) - sizeof(CFRuntimeBase));
	port->obj.kind = MIDI_KIND_PORT;
	port->clientHandle = client;
	port->isInput = isInput;
	port->readProc = readProc;
	port->refCon = refCon;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *clientBase = midi_registry_lookup_locked(client);
	if (clientBase == NULL || clientBase->kind != MIDI_KIND_CLIENT) {
		pthread_mutex_unlock(&gMidiLock);
		CFRelease((CFTypeRef)port);
		return kMIDIInvalidClient;
	}
	midi_init_base_properties(&port->obj, portName);
	MIDIObjectRef handle = midi_registry_insert_locked(&port->obj);
	if (handle != 0) {
		MIDIClientObject *clientObj = (MIDIClientObject *)clientBase;
		if (!midi_append_handle(&clientObj->ownedHandles, &clientObj->ownedCount,
		    &clientObj->ownedCapacity, handle)) {
			MIDIObjectBase *removed = midi_registry_remove_locked(handle);
			if (removed != NULL)
				CFRelease((CFTypeRef)removed);
			handle = 0;
		}
	}
	pthread_mutex_unlock(&gMidiLock);

	CFRelease((CFTypeRef)port);
	if (handle == 0)
		return kMIDIParamErr;

	*outPort = handle;
	return 0;
}

OSStatus MIDI_EXPORT
MIDIInputPortCreate(MIDIClientRef client, CFStringRef portName, MIDIReadProc readProc,
    void *refCon, MIDIPortRef *outPort)
{
	return midi_port_create_common(client, portName, true, readProc, refCon, outPort);
}

OSStatus MIDI_EXPORT
MIDIOutputPortCreate(MIDIClientRef client, CFStringRef portName, MIDIPortRef *outPort)
{
	return midi_port_create_common(client, portName, false, NULL, NULL, outPort);
}

OSStatus MIDI_EXPORT
MIDIPortDispose(MIDIPortRef port)
{
	midi_ensure_classes();
	if (port == 0)
		return kMIDIInvalidPort;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *base = midi_registry_lookup_locked(port);
	if (base == NULL || base->kind != MIDI_KIND_PORT) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIInvalidPort;
	}
	MIDIPortObject *portObj = (MIDIPortObject *)base;
	MIDIObjectBase *clientBase = midi_registry_lookup_locked(portObj->clientHandle);
	if (clientBase != NULL && clientBase->kind == MIDI_KIND_CLIENT) {
		MIDIClientObject *clientObj = (MIDIClientObject *)clientBase;
		midi_remove_handle(clientObj->ownedHandles, &clientObj->ownedCount, port);
	}
	MIDIObjectBase *removed = midi_registry_remove_locked(port);
	pthread_mutex_unlock(&gMidiLock);

	if (removed != NULL)
		CFRelease((CFTypeRef)removed);
	return 0;
}

OSStatus MIDI_EXPORT
MIDIPortConnectSource(MIDIPortRef port, MIDIEndpointRef source, void *connRefCon)
{
	midi_ensure_classes();
	if (port == 0)
		return kMIDIInvalidPort;
	if (source == 0)
		return kMIDIUnknownEndpoint;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *portBase = midi_registry_lookup_locked(port);
	if (portBase == NULL || portBase->kind != MIDI_KIND_PORT) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIInvalidPort;
	}
	MIDIPortObject *portObj = (MIDIPortObject *)portBase;
	if (!portObj->isInput) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIWrongEndpointType;
	}
	MIDIObjectBase *srcBase = midi_registry_lookup_locked(source);
	if (srcBase == NULL || srcBase->kind != MIDI_KIND_ENDPOINT) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIUnknownEndpoint;
	}
	MIDIEndpointObject *srcObj = (MIDIEndpointObject *)srcBase;
	if (!srcObj->isSource) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIWrongEndpointType;
	}

	for (size_t i = 0; i < portObj->connCount; i++) {
		if (portObj->connections[i].sourceHandle == source) {
			portObj->connections[i].connRefCon = connRefCon;
			pthread_mutex_unlock(&gMidiLock);
			return 0;
		}
	}

	if (portObj->connCount == portObj->connCapacity) {
		size_t newCap = (portObj->connCapacity == 0) ? 4 : (portObj->connCapacity * 2);
		MIDIConnectionEntry *newArr = realloc(portObj->connections,
		    newCap * sizeof(MIDIConnectionEntry));
		if (newArr == NULL) {
			pthread_mutex_unlock(&gMidiLock);
			return kMIDIParamErr;
		}
		portObj->connections = newArr;
		portObj->connCapacity = newCap;
	}
	portObj->connections[portObj->connCount].sourceHandle = source;
	portObj->connections[portObj->connCount].connRefCon = connRefCon;
	portObj->connCount++;
	pthread_mutex_unlock(&gMidiLock);
	return 0;
}

OSStatus MIDI_EXPORT
MIDIPortDisconnectSource(MIDIPortRef port, MIDIEndpointRef source)
{
	midi_ensure_classes();
	if (port == 0)
		return kMIDIInvalidPort;
	if (source == 0)
		return kMIDIUnknownEndpoint;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *portBase = midi_registry_lookup_locked(port);
	if (portBase == NULL || portBase->kind != MIDI_KIND_PORT) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIInvalidPort;
	}
	MIDIPortObject *portObj = (MIDIPortObject *)portBase;
	for (size_t i = 0; i < portObj->connCount; i++) {
		if (portObj->connections[i].sourceHandle == source) {
			portObj->connections[i] = portObj->connections[portObj->connCount - 1];
			portObj->connCount--;
			pthread_mutex_unlock(&gMidiLock);
			return 0;
		}
	}
	pthread_mutex_unlock(&gMidiLock);
	return kMIDINoConnection;
}

ItemCount MIDI_EXPORT
MIDIGetNumberOfSources(void)
{
	midi_ensure_classes();
	pthread_mutex_lock(&gMidiLock);
	ItemCount count = (ItemCount)gSourceCount;
	pthread_mutex_unlock(&gMidiLock);
	return count;
}

MIDIEndpointRef MIDI_EXPORT
MIDIGetSource(ItemCount sourceIndex0)
{
	midi_ensure_classes();
	pthread_mutex_lock(&gMidiLock);
	MIDIEndpointRef ref = (sourceIndex0 < gSourceCount) ? gSources[sourceIndex0] : 0;
	pthread_mutex_unlock(&gMidiLock);
	return ref;
}

ItemCount MIDI_EXPORT
MIDIGetNumberOfDestinations(void)
{
	midi_ensure_classes();
	pthread_mutex_lock(&gMidiLock);
	ItemCount count = (ItemCount)gDestinationCount;
	pthread_mutex_unlock(&gMidiLock);
	return count;
}

MIDIEndpointRef MIDI_EXPORT
MIDIGetDestination(ItemCount destIndex0)
{
	midi_ensure_classes();
	pthread_mutex_lock(&gMidiLock);
	MIDIEndpointRef ref = (destIndex0 < gDestinationCount) ? gDestinations[destIndex0] : 0;
	pthread_mutex_unlock(&gMidiLock);
	return ref;
}

static OSStatus
midi_endpoint_create_common(MIDIClientRef client, CFStringRef name, Boolean isSource,
    MIDIReadProc readProc, void *refCon, MIDIEndpointRef *outEndpoint)
{
	midi_ensure_classes();
	if (outEndpoint == NULL)
		return kMIDIParamErr;
	*outEndpoint = 0;
	if (client == 0)
		return kMIDIInvalidClient;

	MIDIEndpointObject *ep = (MIDIEndpointObject *)_CFRuntimeCreateInstance(
	    kCFAllocatorDefault, gEndpointTypeID,
	    sizeof(MIDIEndpointObject) - sizeof(CFRuntimeBase), NULL);
	if (ep == NULL)
		return kMIDIParamErr;

	memset((uint8_t *)ep + sizeof(CFRuntimeBase), 0,
	    sizeof(MIDIEndpointObject) - sizeof(CFRuntimeBase));
	ep->obj.kind = MIDI_KIND_ENDPOINT;
	ep->clientHandle = client;
	ep->isSource = isSource;
	ep->readProc = readProc;
	ep->refCon = refCon;

	MIDINotifyTarget *targets = NULL;
	size_t targetCount = 0;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *clientBase = midi_registry_lookup_locked(client);
	if (clientBase == NULL || clientBase->kind != MIDI_KIND_CLIENT) {
		pthread_mutex_unlock(&gMidiLock);
		CFRelease((CFTypeRef)ep);
		return kMIDIInvalidClient;
	}
	midi_init_base_properties(&ep->obj, name);
	MIDIObjectRef handle = midi_registry_insert_locked(&ep->obj);
	if (handle != 0) {
		MIDIClientObject *clientObj = (MIDIClientObject *)clientBase;
		Boolean ok = midi_append_handle(&clientObj->ownedHandles,
		    &clientObj->ownedCount, &clientObj->ownedCapacity, handle);
		if (ok) {
			if (isSource)
				ok = midi_append_handle(&gSources, &gSourceCount, &gSourceCap, handle);
			else
				ok = midi_append_handle(&gDestinations, &gDestinationCount, &gDestinationCap, handle);
		}
		if (!ok) {
			midi_remove_handle(clientObj->ownedHandles, &clientObj->ownedCount, handle);
			MIDIObjectBase *removed = midi_registry_remove_locked(handle);
			if (removed != NULL)
				CFRelease((CFTypeRef)removed);
			handle = 0;
		} else {
			midi_broadcast_notification_locked(NULL, &targets, &targetCount);
		}
	}
	pthread_mutex_unlock(&gMidiLock);

	CFRelease((CFTypeRef)ep);
	if (handle == 0) {
		free(targets);
		return kMIDIParamErr;
	}

	*outEndpoint = handle;
	if (targetCount > 0) {
		MIDIObjectAddRemoveNotification note;
		note.messageID = kMIDIMsgObjectAdded;
		note.messageSize = sizeof(note);
		note.parent = 0;
		note.parentType = kMIDIObjectType_Other;
		note.child = handle;
		note.childType = isSource ? kMIDIObjectType_Source : kMIDIObjectType_Destination;
		midi_dispatch_notifications((const MIDINotification *)&note, targets, targetCount);
	} else {
		free(targets);
	}
	return 0;
}

OSStatus MIDI_EXPORT
MIDISourceCreate(MIDIClientRef client, CFStringRef name, MIDIEndpointRef *outSrc)
{
	return midi_endpoint_create_common(client, name, true, NULL, NULL, outSrc);
}

OSStatus MIDI_EXPORT
MIDIDestinationCreate(MIDIClientRef client, CFStringRef name, MIDIReadProc readProc,
    void *refCon, MIDIEndpointRef *outDest)
{
	return midi_endpoint_create_common(client, name, false, readProc, refCon, outDest);
}

OSStatus MIDI_EXPORT
MIDIEndpointDispose(MIDIEndpointRef endpt)
{
	midi_ensure_classes();
	if (endpt == 0)
		return kMIDIUnknownEndpoint;

	MIDINotifyTarget *targets = NULL;
	size_t targetCount = 0;
	MIDIObjectType objType = kMIDIObjectType_Other;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *base = midi_registry_lookup_locked(endpt);
	if (base == NULL || base->kind != MIDI_KIND_ENDPOINT) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIUnknownEndpoint;
	}
	MIDIEndpointObject *ep = (MIDIEndpointObject *)base;
	objType = ep->isSource ? kMIDIObjectType_Source : kMIDIObjectType_Destination;
	MIDIObjectBase *clientBase = midi_registry_lookup_locked(ep->clientHandle);
	if (clientBase != NULL && clientBase->kind == MIDI_KIND_CLIENT) {
		MIDIClientObject *clientObj = (MIDIClientObject *)clientBase;
		midi_remove_handle(clientObj->ownedHandles, &clientObj->ownedCount, endpt);
	}
	MIDIObjectBase *toRelease[1] = { NULL };
	size_t relCount = 0;
	midi_dispose_handle_locked(endpt, toRelease, &relCount);
	midi_broadcast_notification_locked(NULL, &targets, &targetCount);
	pthread_mutex_unlock(&gMidiLock);

	for (size_t i = 0; i < relCount; i++)
		CFRelease((CFTypeRef)toRelease[i]);

	if (targetCount > 0) {
		MIDIObjectAddRemoveNotification note;
		note.messageID = kMIDIMsgObjectRemoved;
		note.messageSize = sizeof(note);
		note.parent = 0;
		note.parentType = kMIDIObjectType_Other;
		note.child = endpt;
		note.childType = objType;
		midi_dispatch_notifications((const MIDINotification *)&note, targets, targetCount);
	} else {
		free(targets);
	}
	return 0;
}

OSStatus MIDI_EXPORT
MIDIObjectGetIntegerProperty(MIDIObjectRef obj, CFStringRef propertyID, SInt32 *outValue)
{
	midi_ensure_classes();
	if (obj == 0)
		return kMIDIObjectNotFound;
	if (propertyID == NULL || outValue == NULL)
		return kMIDIParamErr;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *base = midi_registry_lookup_locked(obj);
	if (base == NULL) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIObjectNotFound;
	}
	CFTypeRef val = (base->properties != NULL)
	    ? CFDictionaryGetValue(base->properties, propertyID)
	    : NULL;
	if (val == NULL) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIUnknownProperty;
	}
	if (CFGetTypeID(val) != CFNumberGetTypeID()) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIWrongPropertyType;
	}
	SInt32 num = 0;
	Boolean ok = CFNumberGetValue((CFNumberRef)val, kCFNumberSInt32Type, &num);
	pthread_mutex_unlock(&gMidiLock);

	if (!ok)
		return kMIDIWrongPropertyType;
	*outValue = num;
	return 0;
}

OSStatus MIDI_EXPORT
MIDIObjectSetIntegerProperty(MIDIObjectRef obj, CFStringRef propertyID, SInt32 value)
{
	midi_ensure_classes();
	if (obj == 0)
		return kMIDIObjectNotFound;
	if (propertyID == NULL)
		return kMIDIParamErr;

	CFNumberRef num = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &value);
	if (num == NULL)
		return kMIDIParamErr;

	MIDINotifyTarget *targets = NULL;
	size_t targetCount = 0;
	MIDIObjectType objType = kMIDIObjectType_Other;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *base = midi_registry_lookup_locked(obj);
	if (base == NULL) {
		pthread_mutex_unlock(&gMidiLock);
		CFRelease(num);
		return kMIDIObjectNotFound;
	}
	if (base->properties != NULL)
		CFDictionarySetValue(base->properties, propertyID, num);
	objType = midi_object_type_for_base(base);
	midi_broadcast_notification_locked(NULL, &targets, &targetCount);
	pthread_mutex_unlock(&gMidiLock);

	CFRelease(num);

	if (targetCount > 0) {
		MIDIObjectPropertyChangeNotification note;
		note.messageID = kMIDIMsgPropertyChanged;
		note.messageSize = sizeof(note);
		note.object = obj;
		note.objectType = objType;
		note.propertyName = propertyID;
		midi_dispatch_notifications((const MIDINotification *)&note, targets, targetCount);
	} else {
		free(targets);
	}
	return 0;
}

OSStatus MIDI_EXPORT
MIDIObjectGetStringProperty(MIDIObjectRef obj, CFStringRef propertyID, CFStringRef *str)
{
	midi_ensure_classes();
	if (obj == 0)
		return kMIDIObjectNotFound;
	if (propertyID == NULL || str == NULL)
		return kMIDIParamErr;
	*str = NULL;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *base = midi_registry_lookup_locked(obj);
	if (base == NULL) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIObjectNotFound;
	}
	CFTypeRef val = (base->properties != NULL)
	    ? CFDictionaryGetValue(base->properties, propertyID)
	    : NULL;
	if (val == NULL) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIUnknownProperty;
	}
	if (CFGetTypeID(val) != CFStringGetTypeID()) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIWrongPropertyType;
	}
	*str = (CFStringRef)CFRetain(val);
	pthread_mutex_unlock(&gMidiLock);
	return 0;
}

OSStatus MIDI_EXPORT
MIDIObjectSetStringProperty(MIDIObjectRef obj, CFStringRef propertyID, CFStringRef str)
{
	midi_ensure_classes();
	if (obj == 0)
		return kMIDIObjectNotFound;
	if (propertyID == NULL)
		return kMIDIParamErr;

	CFStringRef copy = NULL;
	if (str != NULL) {
		copy = CFStringCreateCopy(kCFAllocatorDefault, str);
		if (copy == NULL)
			return kMIDIParamErr;
	}

	MIDINotifyTarget *targets = NULL;
	size_t targetCount = 0;
	MIDIObjectType objType = kMIDIObjectType_Other;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *base = midi_registry_lookup_locked(obj);
	if (base == NULL) {
		pthread_mutex_unlock(&gMidiLock);
		if (copy != NULL)
			CFRelease(copy);
		return kMIDIObjectNotFound;
	}
	if (base->properties != NULL) {
		if (copy != NULL)
			CFDictionarySetValue(base->properties, propertyID, copy);
		else
			CFDictionaryRemoveValue(base->properties, propertyID);
	}
	objType = midi_object_type_for_base(base);
	midi_broadcast_notification_locked(NULL, &targets, &targetCount);
	pthread_mutex_unlock(&gMidiLock);

	if (copy != NULL)
		CFRelease(copy);

	if (targetCount > 0) {
		MIDIObjectPropertyChangeNotification note;
		note.messageID = kMIDIMsgPropertyChanged;
		note.messageSize = sizeof(note);
		note.object = obj;
		note.objectType = objType;
		note.propertyName = propertyID;
		midi_dispatch_notifications((const MIDINotification *)&note, targets, targetCount);
	} else {
		free(targets);
	}
	return 0;
}

OSStatus MIDI_EXPORT
MIDIFlushOutput(MIDIEndpointRef dest)
{
	midi_ensure_classes();
	if (dest == 0)
		return 0;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *base = midi_registry_lookup_locked(dest);
	Boolean valid = (base != NULL && base->kind == MIDI_KIND_ENDPOINT &&
	    !((MIDIEndpointObject *)base)->isSource);
	pthread_mutex_unlock(&gMidiLock);

	if (base == NULL)
		return kMIDIUnknownEndpoint;
	return valid ? 0 : kMIDIWrongEndpointType;
}

typedef struct {
	MIDIReadProc readProc;
	void *readProcRefCon;
	void *connRefCon;
} MIDIDeliveryTarget;

OSStatus MIDI_EXPORT
MIDIReceived(MIDIEndpointRef src, const MIDIPacketList *pktlist)
{
	midi_ensure_classes();
	if (src == 0)
		return kMIDIUnknownEndpoint;
	if (pktlist == NULL)
		return kMIDIParamErr;

	MIDIDeliveryTarget *deliveries = NULL;
	size_t delivCount = 0;
	size_t delivCap = 0;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *srcBase = midi_registry_lookup_locked(src);
	if (srcBase == NULL || srcBase->kind != MIDI_KIND_ENDPOINT) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIUnknownEndpoint;
	}
	if (!((MIDIEndpointObject *)srcBase)->isSource) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIWrongEndpointType;
	}

	for (size_t i = 0; i < gRegistryCount; i++) {
		MIDIObjectBase *obj = gRegistry[i].object;
		if (obj->kind != MIDI_KIND_PORT)
			continue;
		MIDIPortObject *port = (MIDIPortObject *)obj;
		if (!port->isInput || port->readProc == NULL)
			continue;
		for (size_t j = 0; j < port->connCount; j++) {
			if (port->connections[j].sourceHandle == src) {
				if (delivCount == delivCap) {
					size_t newCap = (delivCap == 0) ? 4 : (delivCap * 2);
					MIDIDeliveryTarget *tmp = realloc(deliveries,
					    newCap * sizeof(MIDIDeliveryTarget));
					if (tmp == NULL)
						break;
					deliveries = tmp;
					delivCap = newCap;
				}
				deliveries[delivCount].readProc = port->readProc;
				deliveries[delivCount].readProcRefCon = port->refCon;
				deliveries[delivCount].connRefCon = port->connections[j].connRefCon;
				delivCount++;
			}
		}
	}
	pthread_mutex_unlock(&gMidiLock);

	for (size_t i = 0; i < delivCount; i++) {
		deliveries[i].readProc(pktlist, deliveries[i].readProcRefCon,
		    deliveries[i].connRefCon);
	}
	free(deliveries);
	return 0;
}

OSStatus MIDI_EXPORT
MIDISend(MIDIPortRef port, MIDIEndpointRef dest, const MIDIPacketList *pktlist)
{
	midi_ensure_classes();
	if (port == 0)
		return kMIDIInvalidPort;
	if (dest == 0)
		return kMIDIUnknownEndpoint;
	if (pktlist == NULL)
		return kMIDIParamErr;

	MIDIReadProc readProc = NULL;
	void *refCon = NULL;

	pthread_mutex_lock(&gMidiLock);
	MIDIObjectBase *portBase = midi_registry_lookup_locked(port);
	if (portBase == NULL || portBase->kind != MIDI_KIND_PORT) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIInvalidPort;
	}
	if (((MIDIPortObject *)portBase)->isInput) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIWrongEndpointType;
	}
	MIDIObjectBase *destBase = midi_registry_lookup_locked(dest);
	if (destBase == NULL || destBase->kind != MIDI_KIND_ENDPOINT) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIUnknownEndpoint;
	}
	MIDIEndpointObject *destObj = (MIDIEndpointObject *)destBase;
	if (destObj->isSource) {
		pthread_mutex_unlock(&gMidiLock);
		return kMIDIWrongEndpointType;
	}
	readProc = destObj->readProc;
	refCon = destObj->refCon;
	pthread_mutex_unlock(&gMidiLock);

	if (readProc != NULL)
		readProc(pktlist, refCon, NULL);
	return 0;
}

OSStatus MIDI_EXPORT
MIDIRestart(void)
{
	midi_ensure_classes();

	MIDINotifyTarget *targets = NULL;
	size_t targetCount = 0;

	pthread_mutex_lock(&gMidiLock);
	midi_broadcast_notification_locked(NULL, &targets, &targetCount);
	pthread_mutex_unlock(&gMidiLock);

	if (targetCount > 0) {
		MIDINotification note;
		note.messageID = kMIDIMsgSetupChanged;
		note.messageSize = sizeof(note);
		midi_dispatch_notifications(&note, targets, targetCount);
	} else {
		free(targets);
	}
	return 0;
}
