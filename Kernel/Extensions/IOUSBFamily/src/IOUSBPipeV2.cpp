/*
 * IOUSBPipeV2.cpp - SuperSpeed / stream-capable pipe subclass of IOUSBPipe,
 * plus gUSBStackDebugFlags required by USBTracepoints.h.
 */

#include <IOKit/usb/IOUSBPipeV2.h>
#include <IOKit/usb/IOUSBDevice.h>
#include <IOKit/usb/IOUSBInterface.h>
#include <IOKit/usb/IOUSBController.h>

UInt32 gUSBStackDebugFlags = 0;

#define super IOUSBPipe

OSDefineMetaClassAndStructors(IOUSBPipeV2, IOUSBPipe)

IOUSBPipeV2 *
IOUSBPipeV2::ToEndpoint(const IOUSBEndpointDescriptor *endpoint,
                        IOUSBSuperSpeedEndpointCompanionDescriptor *sscd,
                        IOUSBDevice *device,
                        IOUSBController *controller,
                        IOUSBInterface *interface)
{
    IOUSBPipeV2 *me = OSTypeAlloc(IOUSBPipeV2);
    if (me == NULL)
        return NULL;

    UInt8 speed = device ? device->GetSpeed() : kUSBDeviceSpeedHigh;
    USBDeviceAddress addr = device ? device->GetAddress() : 0;
    if (!me->InitToEndpoint(endpoint, sscd, speed, addr, controller, device, interface)) {
        me->release();
        return NULL;
    }
    return me;
}

bool
IOUSBPipeV2::InitToEndpoint(const IOUSBEndpointDescriptor *endpoint,
                            IOUSBSuperSpeedEndpointCompanionDescriptor *sscd,
                            UInt8 speed,
                            USBDeviceAddress address,
                            IOUSBController *controller,
                            IOUSBDevice *device,
                            IOUSBInterface *interface)
{
    if (!super::InitToEndpoint(endpoint, speed, address, controller, device, interface))
        return false;

    _sscd = sscd;
    _maxStream = 0;
    _maxBurst = sscd ? sscd->bMaxBurst : 0;
    _configuredStreams = 0;
    _mult = sscd ? (sscd->bmAttributes & 0x03) : 0;
    _bytesPerInterval = sscd ? sscd->wBytesPerInterval : 0;
    _v2PipeExpansionData = NULL;
    return true;
}

IOReturn
IOUSBPipeV2::SetPipePolicy(UInt16 maxPacketSize, UInt8 maxInterval)
{
    return super::SetPipePolicy(maxPacketSize, maxInterval);
}

IOReturn
IOUSBPipeV2::Read(UInt32 streamID,
                  IOMemoryDescriptor *buffer,
                  UInt32 noDataTimeout,
                  UInt32 completionTimeout,
                  IOByteCount reqCount,
                  IOUSBCompletion *completion,
                  IOByteCount *bytesRead)
{
    if (streamID == 0)
        return super::Read(buffer, noDataTimeout, completionTimeout, reqCount, completion, bytesRead);
    return kIOReturnUnsupported;
}

IOReturn
IOUSBPipeV2::Write(UInt32 streamID,
                   IOMemoryDescriptor *buffer,
                   UInt32 noDataTimeout,
                   UInt32 completionTimeout,
                   IOByteCount reqCount,
                   IOUSBCompletion *completion)
{
    if (streamID == 0)
        return super::Write(buffer, noDataTimeout, completionTimeout, reqCount, completion);
    return kIOReturnUnsupported;
}

UInt32 IOUSBPipeV2::SupportsStreams(void) { return _maxStream; }
IOReturn IOUSBPipeV2::CreateStreams(UInt32 maxStreams) { return (maxStreams == 0) ? kIOReturnSuccess : kIOReturnUnsupported; }
IOReturn IOUSBPipeV2::Abort(UInt32 streamID) { return (streamID == 0) ? super::Abort() : kIOReturnUnsupported; }
UInt32 IOUSBPipeV2::GetConfiguredStreams(void) { return _configuredStreams; }
const IOUSBSuperSpeedEndpointCompanionDescriptor *IOUSBPipeV2::GetSuperSpeedEndpointCompanionDescriptor() { return _sscd; }
UInt8 IOUSBPipeV2::GetMaxBurst() { return (UInt8)_maxBurst; }
UInt8 IOUSBPipeV2::GetMult() { return (UInt8)_mult; }
UInt16 IOUSBPipeV2::GetBytesPerInterval() { return (UInt16)_bytesPerInterval; }

OSMetaClassDefineReservedUnused(IOUSBPipeV2,  0);
OSMetaClassDefineReservedUnused(IOUSBPipeV2,  1);
OSMetaClassDefineReservedUnused(IOUSBPipeV2,  2);
OSMetaClassDefineReservedUnused(IOUSBPipeV2,  3);
OSMetaClassDefineReservedUnused(IOUSBPipeV2,  4);
OSMetaClassDefineReservedUnused(IOUSBPipeV2,  5);
OSMetaClassDefineReservedUnused(IOUSBPipeV2,  6);
OSMetaClassDefineReservedUnused(IOUSBPipeV2,  7);
OSMetaClassDefineReservedUnused(IOUSBPipeV2,  8);
OSMetaClassDefineReservedUnused(IOUSBPipeV2,  9);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 10);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 11);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 12);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 13);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 14);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 15);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 16);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 17);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 18);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 19);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 20);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 21);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 22);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 23);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 24);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 25);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 26);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 27);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 28);
OSMetaClassDefineReservedUnused(IOUSBPipeV2, 29);
