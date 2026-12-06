/*
 * Symbols a stock application expects from CoreFoundation itself.
 *
 * dyld reported this one by name, with the owning library spelled out:
 *
 *   Symbol not found: _NSDefaultRunLoopMode
 *   Expected in: /System/Library/Frameworks/CoreFoundation.framework/...
 *
 * On macOS the NS* run loop mode strings are reachable through
 * CoreFoundation, so XUL's binding names CF, not Foundation.  The value is
 * the documented string for the constant; making it a real CFString keeps
 * run-loop calls and dictionary lookups working.
 */
#include "CFInternal.h"

CFStringRef NSDefaultRunLoopMode = NULL;
CFStringRef NSRunLoopCommonModes = NULL;

/*
 * Empty-collection singletons.  Clang's @[] and @{} literals reference these
 * data symbols, and on macOS CoreFoundation exports them.  They cannot be
 * created here: the classes live in Foundation, so Foundation fills them in
 * its +load (Frameworks/Foundation/NSEmptyCollections.m).  A NULL here until
 * then is honest -- the only caller is the compiler's literal machinery,
 * which runs after Foundation is loaded.
 */
void *__NSArray0__ = NULL;
void *__NSDictionary0__ = NULL;

CFStringRef NSSystemTimeZoneDidChangeNotification = NULL;

/*
 * CFURL resource property keys.  These are declared `const CFStringRef` in
 * the headers, so they must be compile-time constants; the build uses
 * -fconstant-cfstrings, and __CFInitialize fills the constant-string class
 * reference these literals point at.
 */
const CFStringRef kCFURLQuarantinePropertiesKey = CFSTR("NSURLQuarantinePropertiesKey");

/* NSLocale keys, exported through CoreFoundation on macOS. */
CFStringRef NSLocaleIdentifier = NULL;
CFStringRef NSLocaleLanguageCode = NULL;
CFStringRef NSLocaleCountryCode = NULL;
CFStringRef NSLocaleScriptCode = NULL;
CFStringRef NSLocaleVariantCode = NULL;
CFStringRef NSLocaleExemplarCharacterSet = NULL;
CFStringRef NSLocaleCalendar = NULL;
CFStringRef NSLocaleCollationIdentifier = NULL;
CFStringRef NSLocaleUsesMetricSystem = NULL;
CFStringRef NSLocaleMeasurementSystem = NULL;
CFStringRef NSLocaleDecimalSeparator = NULL;
CFStringRef NSLocaleGroupingSeparator = NULL;
CFStringRef NSLocaleCurrencySymbol = NULL;
CFStringRef NSLocaleCurrencyCode = NULL;
CFStringRef NSLocaleCollatorIdentifier = NULL;
CFStringRef NSLocaleQuotationBeginDelimiterKey = NULL;
CFStringRef NSLocaleQuotationEndDelimiterKey = NULL;
CFStringRef NSLocaleAlternateQuotationBeginDelimiterKey = NULL;
CFStringRef NSLocaleAlternateQuotationEndDelimiterKey = NULL;

/* NSException names, exported through CoreFoundation on macOS. */
CFStringRef NSGenericException = NULL;
CFStringRef NSRangeException = NULL;
CFStringRef NSInvalidArgumentException = NULL;
CFStringRef NSInternalInconsistencyException = NULL;
CFStringRef NSMallocException = NULL;
CFStringRef NSObjectInaccessibleException = NULL;
CFStringRef NSObjectNotAvailableException = NULL;
CFStringRef NSDestinationInvalidException = NULL;
CFStringRef NSPortTimeoutException = NULL;
CFStringRef NSInvalidSendPortException = NULL;
CFStringRef NSInvalidReceivePortException = NULL;
CFStringRef NSPortSendException = NULL;
CFStringRef NSPortReceiveException = NULL;
CFStringRef NSOldStyleException = NULL;

__attribute__((constructor)) static void
__CFCompatRunLoopModesInit(void)
{
	if (NSDefaultRunLoopMode == NULL) {
		NSDefaultRunLoopMode = __CFStringMakeConstantString("NSDefaultRunLoopMode");
	}
	if (NSRunLoopCommonModes == NULL) {
		NSRunLoopCommonModes = __CFStringMakeConstantString("NSRunLoopCommonModes");
	}
	if (NSSystemTimeZoneDidChangeNotification == NULL) {
		NSSystemTimeZoneDidChangeNotification = __CFStringMakeConstantString("NSSystemTimeZoneDidChangeNotification");
	}
	if (NSLocaleIdentifier == NULL) {
		NSLocaleIdentifier = __CFStringMakeConstantString("NSLocaleIdentifier");
	}
	if (NSLocaleLanguageCode == NULL) {
		NSLocaleLanguageCode = __CFStringMakeConstantString("NSLocaleLanguageCode");
	}
	if (NSLocaleCountryCode == NULL) {
		NSLocaleCountryCode = __CFStringMakeConstantString("NSLocaleCountryCode");
	}
	if (NSLocaleScriptCode == NULL) {
		NSLocaleScriptCode = __CFStringMakeConstantString("NSLocaleScriptCode");
	}
	if (NSLocaleVariantCode == NULL) {
		NSLocaleVariantCode = __CFStringMakeConstantString("NSLocaleVariantCode");
	}
	if (NSLocaleExemplarCharacterSet == NULL) {
		NSLocaleExemplarCharacterSet = __CFStringMakeConstantString("NSLocaleExemplarCharacterSet");
	}
	if (NSLocaleCalendar == NULL) {
		NSLocaleCalendar = __CFStringMakeConstantString("NSLocaleCalendar");
	}
	if (NSLocaleCollationIdentifier == NULL) {
		NSLocaleCollationIdentifier = __CFStringMakeConstantString("NSLocaleCollationIdentifier");
	}
	if (NSLocaleUsesMetricSystem == NULL) {
		NSLocaleUsesMetricSystem = __CFStringMakeConstantString("NSLocaleUsesMetricSystem");
	}
	if (NSLocaleMeasurementSystem == NULL) {
		NSLocaleMeasurementSystem = __CFStringMakeConstantString("NSLocaleMeasurementSystem");
	}
	if (NSLocaleDecimalSeparator == NULL) {
		NSLocaleDecimalSeparator = __CFStringMakeConstantString("NSLocaleDecimalSeparator");
	}
	if (NSLocaleGroupingSeparator == NULL) {
		NSLocaleGroupingSeparator = __CFStringMakeConstantString("NSLocaleGroupingSeparator");
	}
	if (NSLocaleCurrencySymbol == NULL) {
		NSLocaleCurrencySymbol = __CFStringMakeConstantString("NSLocaleCurrencySymbol");
	}
	if (NSLocaleCurrencyCode == NULL) {
		NSLocaleCurrencyCode = __CFStringMakeConstantString("NSLocaleCurrencyCode");
	}
	if (NSLocaleCollatorIdentifier == NULL) {
		NSLocaleCollatorIdentifier = __CFStringMakeConstantString("NSLocaleCollatorIdentifier");
	}
	if (NSLocaleQuotationBeginDelimiterKey == NULL) {
		NSLocaleQuotationBeginDelimiterKey = __CFStringMakeConstantString("NSLocaleQuotationBeginDelimiterKey");
	}
	if (NSLocaleQuotationEndDelimiterKey == NULL) {
		NSLocaleQuotationEndDelimiterKey = __CFStringMakeConstantString("NSLocaleQuotationEndDelimiterKey");
	}
	if (NSLocaleAlternateQuotationBeginDelimiterKey == NULL) {
		NSLocaleAlternateQuotationBeginDelimiterKey = __CFStringMakeConstantString("NSLocaleAlternateQuotationBeginDelimiterKey");
	}
	if (NSLocaleAlternateQuotationEndDelimiterKey == NULL) {
		NSLocaleAlternateQuotationEndDelimiterKey = __CFStringMakeConstantString("NSLocaleAlternateQuotationEndDelimiterKey");
	}
	if (NSGenericException == NULL) {
		NSGenericException = __CFStringMakeConstantString("NSGenericException");
	}
	if (NSRangeException == NULL) {
		NSRangeException = __CFStringMakeConstantString("NSRangeException");
	}
	if (NSInvalidArgumentException == NULL) {
		NSInvalidArgumentException = __CFStringMakeConstantString("NSInvalidArgumentException");
	}
	if (NSInternalInconsistencyException == NULL) {
		NSInternalInconsistencyException = __CFStringMakeConstantString("NSInternalInconsistencyException");
	}
	if (NSMallocException == NULL) {
		NSMallocException = __CFStringMakeConstantString("NSMallocException");
	}
	if (NSObjectInaccessibleException == NULL) {
		NSObjectInaccessibleException = __CFStringMakeConstantString("NSObjectInaccessibleException");
	}
	if (NSObjectNotAvailableException == NULL) {
		NSObjectNotAvailableException = __CFStringMakeConstantString("NSObjectNotAvailableException");
	}
	if (NSDestinationInvalidException == NULL) {
		NSDestinationInvalidException = __CFStringMakeConstantString("NSDestinationInvalidException");
	}
	if (NSPortTimeoutException == NULL) {
		NSPortTimeoutException = __CFStringMakeConstantString("NSPortTimeoutException");
	}
	if (NSInvalidSendPortException == NULL) {
		NSInvalidSendPortException = __CFStringMakeConstantString("NSInvalidSendPortException");
	}
	if (NSInvalidReceivePortException == NULL) {
		NSInvalidReceivePortException = __CFStringMakeConstantString("NSInvalidReceivePortException");
	}
	if (NSPortSendException == NULL) {
		NSPortSendException = __CFStringMakeConstantString("NSPortSendException");
	}
	if (NSPortReceiveException == NULL) {
		NSPortReceiveException = __CFStringMakeConstantString("NSPortReceiveException");
	}
	if (NSOldStyleException == NULL) {
		NSOldStyleException = __CFStringMakeConstantString("NSOldStyleException");
	}
}

#include <CoreFoundation/CFURL.h>
#include <CoreFoundation/CFRunLoop.h>
#include <CoreFoundation/CFDate.h>
#include <CoreFoundation/CFError.h>
#include <CoreFoundation/CFNumber.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <errno.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static Boolean
__CFCompatHasSuffix(const char *s, const char *suffix)
{
	size_t slen = strlen(s);
	size_t suflen = strlen(suffix);
	if (slen < suflen)
		return false;
	return strcasecmp(s + slen - suflen, suffix) == 0;
}

Boolean
CFURLCopyResourcePropertyForKey(CFURLRef url, CFStringRef key,
    void *propertyValueTypeRefPtr, CFErrorRef *error)
{
	if (propertyValueTypeRefPtr != NULL)
		*(CFTypeRef *)propertyValueTypeRefPtr = NULL;
	if (error != NULL)
		*error = NULL;
	if (url == NULL || key == NULL)
		return false;

	if (CFEqual(key, kCFURLQuarantinePropertiesKey))
		return true;

	char path[PATH_MAX];
	if (!CFURLGetFileSystemRepresentation(url, true, (UInt8 *)path, (CFIndex)sizeof(path)))
		return false;

	if (CFEqual(key, CFSTR("NSURLPathKey"))) {
		if (propertyValueTypeRefPtr != NULL)
			*(CFTypeRef *)propertyValueTypeRefPtr =
			    CFStringCreateWithCString(kCFAllocatorDefault, path, kCFStringEncodingUTF8);
		return true;
	}

	if (CFEqual(key, CFSTR("NSURLParentDirectoryURLKey"))) {
		if (propertyValueTypeRefPtr != NULL)
			*(CFTypeRef *)propertyValueTypeRefPtr =
			    CFURLCreateCopyDeletingLastPathComponent(kCFAllocatorDefault, url);
		return true;
	}

	const char *base = strrchr(path, '/');
	base = (base != NULL && base[1] != '\0') ? (base + 1) : path;

	if (CFEqual(key, CFSTR("NSURLNameKey")) || CFEqual(key, CFSTR("NSURLLocalizedNameKey"))) {
		if (propertyValueTypeRefPtr != NULL)
			*(CFTypeRef *)propertyValueTypeRefPtr =
			    CFStringCreateWithCString(kCFAllocatorDefault, base, kCFStringEncodingUTF8);
		return true;
	}

	if (CFEqual(key, CFSTR("NSURLIsHiddenKey"))) {
		Boolean hidden = (base[0] == '.' && strcmp(base, ".") != 0 && strcmp(base, "..") != 0);
		if (propertyValueTypeRefPtr != NULL)
			*(CFTypeRef *)propertyValueTypeRefPtr = hidden ? kCFBooleanTrue : kCFBooleanFalse;
		return true;
	}

	struct stat lst;
	if (lstat(path, &lst) != 0) {
		if (error != NULL)
			*error = CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainPOSIX, (CFIndex)errno, NULL);
		return false;
	}
	struct stat st;
	if (stat(path, &st) != 0)
		st = lst;

	CFTypeRef value = NULL;
	if (CFEqual(key, CFSTR("NSURLIsDirectoryKey"))) {
		value = S_ISDIR(st.st_mode) ? kCFBooleanTrue : kCFBooleanFalse;
	} else if (CFEqual(key, CFSTR("NSURLIsRegularFileKey"))) {
		value = S_ISREG(st.st_mode) ? kCFBooleanTrue : kCFBooleanFalse;
	} else if (CFEqual(key, CFSTR("NSURLIsSymbolicLinkKey")) ||
	    CFEqual(key, CFSTR("NSURLIsAliasFileKey"))) {
		value = S_ISLNK(lst.st_mode) ? kCFBooleanTrue : kCFBooleanFalse;
	} else if (CFEqual(key, CFSTR("NSURLIsReadableKey"))) {
		value = (access(path, R_OK) == 0) ? kCFBooleanTrue : kCFBooleanFalse;
	} else if (CFEqual(key, CFSTR("NSURLIsWritableKey"))) {
		value = (access(path, W_OK) == 0) ? kCFBooleanTrue : kCFBooleanFalse;
	} else if (CFEqual(key, CFSTR("NSURLIsExecutableKey"))) {
		value = (access(path, X_OK) == 0) ? kCFBooleanTrue : kCFBooleanFalse;
	} else if (CFEqual(key, CFSTR("NSURLIsApplicationKey"))) {
		Boolean isApp = S_ISDIR(st.st_mode) && __CFCompatHasSuffix(base, ".app");
		value = isApp ? kCFBooleanTrue : kCFBooleanFalse;
	} else if (CFEqual(key, CFSTR("NSURLIsPackageKey"))) {
		Boolean isPkg = S_ISDIR(st.st_mode) &&
		    (__CFCompatHasSuffix(base, ".app") ||
		     __CFCompatHasSuffix(base, ".bundle") ||
		     __CFCompatHasSuffix(base, ".framework") ||
		     __CFCompatHasSuffix(base, ".kext") ||
		     __CFCompatHasSuffix(base, ".pkg"));
		value = isPkg ? kCFBooleanTrue : kCFBooleanFalse;
	} else if (CFEqual(key, CFSTR("NSURLFileSizeKey")) ||
	    CFEqual(key, CFSTR("NSURLTotalFileSizeKey"))) {
		int64_t sz = (int64_t)st.st_size;
		value = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &sz);
	} else if (CFEqual(key, CFSTR("NSURLFileAllocatedSizeKey")) ||
	    CFEqual(key, CFSTR("NSURLTotalFileAllocatedSizeKey"))) {
		int64_t sz = (int64_t)st.st_blocks * 512;
		value = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &sz);
	} else if (CFEqual(key, CFSTR("NSURLContentModificationDateKey"))) {
		CFAbsoluteTime t = (CFAbsoluteTime)st.st_mtimespec.tv_sec - kCFAbsoluteTimeIntervalSince1970 +
		    (double)st.st_mtimespec.tv_nsec * 1e-9;
		value = CFDateCreate(kCFAllocatorDefault, t);
	} else if (CFEqual(key, CFSTR("NSURLContentAccessDateKey"))) {
		CFAbsoluteTime t = (CFAbsoluteTime)st.st_atimespec.tv_sec - kCFAbsoluteTimeIntervalSince1970 +
		    (double)st.st_atimespec.tv_nsec * 1e-9;
		value = CFDateCreate(kCFAllocatorDefault, t);
	} else if (CFEqual(key, CFSTR("NSURLCreationDateKey"))) {
		CFAbsoluteTime t = (CFAbsoluteTime)st.st_birthtimespec.tv_sec - kCFAbsoluteTimeIntervalSince1970 +
		    (double)st.st_birthtimespec.tv_nsec * 1e-9;
		value = CFDateCreate(kCFAllocatorDefault, t);
	} else if (CFEqual(key, CFSTR("NSURLFileResourceTypeKey"))) {
		if (S_ISDIR(lst.st_mode))
			value = CFSTR("NSURLFileResourceTypeDirectory");
		else if (S_ISREG(lst.st_mode))
			value = CFSTR("NSURLFileResourceTypeRegular");
		else if (S_ISLNK(lst.st_mode))
			value = CFSTR("NSURLFileResourceTypeSymbolicLink");
		else if (S_ISFIFO(lst.st_mode))
			value = CFSTR("NSURLFileResourceTypeNamedPipe");
		else if (S_ISSOCK(lst.st_mode))
			value = CFSTR("NSURLFileResourceTypeSocket");
		else if (S_ISCHR(lst.st_mode))
			value = CFSTR("NSURLFileResourceTypeCharacterSpecial");
		else if (S_ISBLK(lst.st_mode))
			value = CFSTR("NSURLFileResourceTypeBlockSpecial");
		else
			value = CFSTR("NSURLFileResourceTypeUnknown");
	}

	if (propertyValueTypeRefPtr != NULL)
		*(CFTypeRef *)propertyValueTypeRefPtr = value;
	else if (value != NULL)
		CFRelease(value);
	return true;
}

Boolean
CFURLSetResourcePropertyForKey(CFURLRef url, CFStringRef key,
    CFTypeRef propertyValue, CFErrorRef *error)
{
	(void)url;
	(void)key;
	(void)propertyValue;
	if (error != NULL)
		*error = NULL;
	return true;
}

CFTypeRef
CFAttributedStringCreate(CFAllocatorRef alloc, CFStringRef str, CFDictionaryRef attributes)
{
	(void)alloc;
	Class cls = objc_lookUpClass("NSAttributedString");
	if (cls == Nil)
		return NULL;
	id (*msg0)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
	id (*msg2)(id, SEL, CFStringRef, CFDictionaryRef) =
	    (id (*)(id, SEL, CFStringRef, CFDictionaryRef))objc_msgSend;
	id obj = msg0((id)cls, sel_registerName("alloc"));
	return (CFTypeRef)msg2(obj, sel_registerName("initWithString:attributes:"),
	    str ? str : CFSTR(""), attributes);
}

CFTypeRef
CFAttributedStringCreateMutable(CFAllocatorRef alloc, CFIndex maxLength)
{
	(void)alloc;
	(void)maxLength;
	Class cls = objc_lookUpClass("NSMutableAttributedString");
	if (cls == Nil)
		return NULL;
	id (*msg0)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
	id obj = msg0((id)cls, sel_registerName("alloc"));
	return (CFTypeRef)msg0(obj, sel_registerName("init"));
}

/* --------------------------------------------------------------------------
 * CFFileDescriptor
 * -------------------------------------------------------------------------- */

enum {
	__kCFFileDescriptorReadCallBack  = 1UL << 0,
	__kCFFileDescriptorWriteCallBack = 1UL << 1
};

typedef struct __CFFileDescriptor *CFFileDescriptorRef;
typedef int CFFileDescriptorNativeDescriptor;
typedef struct {
	CFIndex version;
	void *info;
	void *(*retain)(void *info);
	void (*release)(void *info);
	CFStringRef (*copyDescription)(void *info);
} CFFileDescriptorContext;
typedef void (*CFFileDescriptorCallBack)(CFFileDescriptorRef f, CFOptionFlags callBackTypes, void *info);

struct __CFFileDescriptor {
	CFRuntimeBase _base;
	pthread_mutex_t lock;
	CFFileDescriptorNativeDescriptor fd;
	Boolean closeOnInvalidate;
	Boolean valid;
	CFOptionFlags enabledCallbacks;
	CFOptionFlags pendingCallbacks;
	CFFileDescriptorCallBack callout;
	CFFileDescriptorContext context;
	CFRunLoopSourceRef source;
	CFRunLoopRef runLoop;
};

static CFTypeID __kCFFileDescriptorTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t __CFFileDescriptorTypeOnce = PTHREAD_ONCE_INIT;

void CFFileDescriptorInvalidate(CFFileDescriptorRef f);

static void
__CFFileDescriptorFinalize(CFTypeRef cf)
{
	struct __CFFileDescriptor *f = (struct __CFFileDescriptor *)cf;
	CFFileDescriptorInvalidate(f);
	pthread_mutex_destroy(&f->lock);
}

static const CFRuntimeClass __CFFileDescriptorClass = {
	0,
	"CFFileDescriptor",
	NULL,
	NULL,
	__CFFileDescriptorFinalize,
	NULL,
	NULL,
	NULL,
	NULL
};

static void
__CFFileDescriptorRegisterType(void)
{
	__kCFFileDescriptorTypeID = _CFRuntimeRegisterClass(&__CFFileDescriptorClass);
}

CFTypeID
CFFileDescriptorGetTypeID(void)
{
	pthread_once(&__CFFileDescriptorTypeOnce, __CFFileDescriptorRegisterType);
	return __kCFFileDescriptorTypeID;
}

static void
__CFFileDescriptorPerform(void *info)
{
	struct __CFFileDescriptor *f = (struct __CFFileDescriptor *)info;
	if (f == NULL)
		return;
	pthread_mutex_lock(&f->lock);
	if (!f->valid || f->callout == NULL) {
		pthread_mutex_unlock(&f->lock);
		return;
	}
	CFOptionFlags ready = f->pendingCallbacks;
	f->pendingCallbacks = 0;
	if (ready == 0 && f->enabledCallbacks != 0 && f->fd >= 0) {
		struct pollfd pfd;
		pfd.fd = f->fd;
		pfd.events = 0;
		pfd.revents = 0;
		if (f->enabledCallbacks & __kCFFileDescriptorReadCallBack)
			pfd.events |= POLLIN;
		if (f->enabledCallbacks & __kCFFileDescriptorWriteCallBack)
			pfd.events |= POLLOUT;
		if (poll(&pfd, 1, 0) > 0) {
			if (pfd.revents & (POLLIN | POLLHUP | POLLERR))
				ready |= __kCFFileDescriptorReadCallBack;
			if (pfd.revents & (POLLOUT | POLLERR))
				ready |= __kCFFileDescriptorWriteCallBack;
		}
	}
	ready &= f->enabledCallbacks;
	if (ready == 0) {
		pthread_mutex_unlock(&f->lock);
		return;
	}
	/* One-shot semantics per Apple CFFileDescriptor docs: disable fired bits before callout. */
	f->enabledCallbacks &= ~ready;
	CFFileDescriptorCallBack cb = f->callout;
	void *cbInfo = f->context.info;
	CFRetain(f);
	pthread_mutex_unlock(&f->lock);

	cb(f, ready, cbInfo);
	CFRelease(f);
}

static void
__CFFileDescriptorSchedule(void *info, CFRunLoopRef rl, CFStringRef mode)
{
	(void)mode;
	struct __CFFileDescriptor *f = (struct __CFFileDescriptor *)info;
	if (f == NULL)
		return;
	pthread_mutex_lock(&f->lock);
	f->runLoop = rl;
	pthread_mutex_unlock(&f->lock);
}

static void
__CFFileDescriptorCancel(void *info, CFRunLoopRef rl, CFStringRef mode)
{
	(void)mode;
	struct __CFFileDescriptor *f = (struct __CFFileDescriptor *)info;
	if (f == NULL)
		return;
	pthread_mutex_lock(&f->lock);
	if (f->runLoop == rl)
		f->runLoop = NULL;
	pthread_mutex_unlock(&f->lock);
}

static void
__CFFileDescriptorCheckAndSignalLocked(struct __CFFileDescriptor *f)
{
	if (!f->valid || f->source == NULL || f->enabledCallbacks == 0 || f->fd < 0)
		return;
	struct pollfd pfd;
	pfd.fd = f->fd;
	pfd.events = 0;
	pfd.revents = 0;
	if (f->enabledCallbacks & __kCFFileDescriptorReadCallBack)
		pfd.events |= POLLIN;
	if (f->enabledCallbacks & __kCFFileDescriptorWriteCallBack)
		pfd.events |= POLLOUT;
	if (poll(&pfd, 1, 0) > 0) {
		if (pfd.revents & (POLLIN | POLLHUP | POLLERR))
			f->pendingCallbacks |= __kCFFileDescriptorReadCallBack;
		if (pfd.revents & (POLLOUT | POLLERR))
			f->pendingCallbacks |= __kCFFileDescriptorWriteCallBack;
		if (f->pendingCallbacks & f->enabledCallbacks) {
			CFRunLoopSourceSignal(f->source);
			if (f->runLoop != NULL)
				CFRunLoopWakeUp(f->runLoop);
		}
	}
}

CFFileDescriptorRef
CFFileDescriptorCreate(CFAllocatorRef allocator, CFFileDescriptorNativeDescriptor fd,
    Boolean closeOnInvalidate, CFFileDescriptorCallBack callout,
    const CFFileDescriptorContext *context)
{
	if (fd < 0)
		return NULL;
	CFTypeID typeID = CFFileDescriptorGetTypeID();
	CFIndex extra = (CFIndex)(sizeof(struct __CFFileDescriptor) - sizeof(CFRuntimeBase));
	struct __CFFileDescriptor *f = (struct __CFFileDescriptor *)_CFRuntimeCreateInstance(
	    allocator ? allocator : kCFAllocatorDefault, typeID, extra, NULL);
	if (f == NULL)
		return NULL;
	memset(&f->lock, 0, (size_t)extra);
	pthread_mutex_init(&f->lock, NULL);
	f->fd = fd;
	f->closeOnInvalidate = closeOnInvalidate;
	f->valid = true;
	f->callout = callout;
	if (context != NULL) {
		f->context = *context;
		if (f->context.retain != NULL && f->context.info != NULL)
			f->context.info = f->context.retain(f->context.info);
	}
	return f;
}

CFRunLoopSourceRef
CFFileDescriptorCreateRunLoopSource(CFAllocatorRef allocator, CFFileDescriptorRef f, CFIndex order)
{
	if (f == NULL)
		return NULL;
	pthread_mutex_lock(&f->lock);
	if (!f->valid) {
		pthread_mutex_unlock(&f->lock);
		return NULL;
	}
	if (f->source == NULL) {
		CFRunLoopSourceContext sctx;
		memset(&sctx, 0, sizeof(sctx));
		sctx.version = 0;
		sctx.info = f;
		sctx.retain = (const void *(*)(const void *))CFRetain;
		sctx.release = (void (*)(const void *))CFRelease;
		sctx.schedule = __CFFileDescriptorSchedule;
		sctx.cancel = __CFFileDescriptorCancel;
		sctx.perform = __CFFileDescriptorPerform;
		f->source = CFRunLoopSourceCreate(
		    allocator ? allocator : kCFAllocatorDefault, order, &sctx);
	}
	CFRunLoopSourceRef result = f->source ? (CFRunLoopSourceRef)CFRetain(f->source) : NULL;
	__CFFileDescriptorCheckAndSignalLocked(f);
	pthread_mutex_unlock(&f->lock);
	return result;
}

void
CFFileDescriptorEnableCallBacks(CFFileDescriptorRef f, CFOptionFlags callBackTypes)
{
	if (f == NULL)
		return;
	pthread_mutex_lock(&f->lock);
	if (f->valid) {
		f->enabledCallbacks |= (callBackTypes &
		    (__kCFFileDescriptorReadCallBack | __kCFFileDescriptorWriteCallBack));
		__CFFileDescriptorCheckAndSignalLocked(f);
	}
	pthread_mutex_unlock(&f->lock);
}

void
CFFileDescriptorDisableCallBacks(CFFileDescriptorRef f, CFOptionFlags callBackTypes)
{
	if (f == NULL)
		return;
	pthread_mutex_lock(&f->lock);
	f->enabledCallbacks &= ~callBackTypes;
	pthread_mutex_unlock(&f->lock);
}

void
CFFileDescriptorGetContext(CFFileDescriptorRef f, CFFileDescriptorContext *context)
{
	if (context == NULL)
		return;
	if (f == NULL) {
		memset(context, 0, sizeof(*context));
		return;
	}
	pthread_mutex_lock(&f->lock);
	*context = f->context;
	pthread_mutex_unlock(&f->lock);
}

CFFileDescriptorNativeDescriptor
CFFileDescriptorGetNativeDescriptor(CFFileDescriptorRef f)
{
	if (f == NULL)
		return -1;
	pthread_mutex_lock(&f->lock);
	CFFileDescriptorNativeDescriptor fd = f->valid ? f->fd : -1;
	pthread_mutex_unlock(&f->lock);
	return fd;
}

void
CFFileDescriptorInvalidate(CFFileDescriptorRef f)
{
	if (f == NULL)
		return;
	pthread_mutex_lock(&f->lock);
	if (!f->valid) {
		pthread_mutex_unlock(&f->lock);
		return;
	}
	f->valid = false;
	f->enabledCallbacks = 0;
	f->pendingCallbacks = 0;
	int fdToClose = (f->closeOnInvalidate && f->fd >= 0) ? f->fd : -1;
	f->fd = -1;
	CFRunLoopSourceRef src = f->source;
	f->source = NULL;
	f->runLoop = NULL;
	void (*rel)(void *) = f->context.release;
	void *info = f->context.info;
	f->context.release = NULL;
	f->context.info = NULL;
	pthread_mutex_unlock(&f->lock);

	if (src != NULL) {
		CFRunLoopSourceInvalidate(src);
		CFRelease(src);
	}
	if (fdToClose >= 0)
		close(fdToClose);
	if (rel != NULL && info != NULL)
		rel(info);
}

Boolean
CFFileDescriptorIsValid(CFFileDescriptorRef f)
{
	if (f == NULL)
		return false;
	pthread_mutex_lock(&f->lock);
	Boolean valid = f->valid;
	pthread_mutex_unlock(&f->lock);
	return valid;
}

void
_CFFileDescriptorInduceFakeReadCallBack(CFFileDescriptorRef f)
{
	if (f == NULL)
		return;
	pthread_mutex_lock(&f->lock);
	if (f->valid && f->source != NULL) {
		f->enabledCallbacks |= __kCFFileDescriptorReadCallBack;
		f->pendingCallbacks |= __kCFFileDescriptorReadCallBack;
		CFRunLoopSourceSignal(f->source);
		if (f->runLoop != NULL)
			CFRunLoopWakeUp(f->runLoop);
	}
	pthread_mutex_unlock(&f->lock);
}

/* --------------------------------------------------------------------------
 * CFStringTokenizer
 * -------------------------------------------------------------------------- */

enum {
	__kCFStringTokenizerUnitWord         = 0,
	__kCFStringTokenizerUnitSentence     = 1,
	__kCFStringTokenizerUnitParagraph    = 2,
	__kCFStringTokenizerUnitLineBreak    = 3,
	__kCFStringTokenizerUnitWordBoundary = 4,
	__kCFStringTokenizerTokenNone        = 0,
	__kCFStringTokenizerTokenNormal      = 1
};

typedef struct __CFStringTokenizer *CFStringTokenizerRef;

struct __CFStringTokenizer {
	CFRuntimeBase _base;
	CFStringRef string;
	CFRange range;
	CFOptionFlags options;
	CFIndex pos;
	CFRange currentToken;
};

static CFTypeID __kCFStringTokenizerTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t __CFStringTokenizerTypeOnce = PTHREAD_ONCE_INIT;

static void
__CFStringTokenizerFinalize(CFTypeRef cf)
{
	struct __CFStringTokenizer *tok = (struct __CFStringTokenizer *)cf;
	if (tok->string != NULL) {
		CFRelease(tok->string);
		tok->string = NULL;
	}
}

static const CFRuntimeClass __CFStringTokenizerClass = {
	0,
	"CFStringTokenizer",
	NULL,
	NULL,
	__CFStringTokenizerFinalize,
	NULL,
	NULL,
	NULL,
	NULL
};

static void
__CFStringTokenizerRegisterType(void)
{
	__kCFStringTokenizerTypeID = _CFRuntimeRegisterClass(&__CFStringTokenizerClass);
}

CFTypeID
CFStringTokenizerGetTypeID(void)
{
	pthread_once(&__CFStringTokenizerTypeOnce, __CFStringTokenizerRegisterType);
	return __kCFStringTokenizerTypeID;
}

static Boolean
__CFTokIsSpace(UniChar c)
{
	return (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f' ||
	    c == 0x00A0 || c == 0x3000 || (c >= 0x2000 && c <= 0x200B));
}

static Boolean
__CFTokIsCJK(UniChar c)
{
	return ((c >= 0x3040 && c <= 0x30FF) || /* Hiragana / Katakana */
	        (c >= 0x4E00 && c <= 0x9FFF) || /* CJK Unified Ideographs */
	        (c >= 0x3400 && c <= 0x4DBF) || /* CJK Extension A */
	        (c >= 0xAC00 && c <= 0xD7AF));  /* Hangul Syllables */
}

static Boolean
__CFTokIsWordChar(UniChar c)
{
	if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_')
		return true;
	if (c >= 0x00C0 && c <= 0x02AF) /* Latin Extended */
		return true;
	if (c >= 0x0370 && c <= 0x052F) /* Greek & Cyrillic */
		return true;
	if (__CFTokIsCJK(c))
		return true;
	return false;
}

CFStringTokenizerRef
CFStringTokenizerCreate(CFAllocatorRef alloc, CFStringRef string, CFRange range,
    CFOptionFlags options, CFLocaleRef locale)
{
	(void)locale;
	CFTypeID typeID = CFStringTokenizerGetTypeID();
	CFIndex extra = (CFIndex)(sizeof(struct __CFStringTokenizer) - sizeof(CFRuntimeBase));
	struct __CFStringTokenizer *tok = (struct __CFStringTokenizer *)_CFRuntimeCreateInstance(
	    alloc ? alloc : kCFAllocatorDefault, typeID, extra, NULL);
	if (tok == NULL)
		return NULL;
	memset(&tok->string, 0, (size_t)extra);
	if (string != NULL) {
		CFIndex len = CFStringGetLength(string);
		if (range.location < 0)
			range.location = 0;
		if (range.location > len)
			range.location = len;
		if (range.length < 0 || range.location + range.length > len)
			range.length = len - range.location;
		tok->string = (CFStringRef)CFRetain(string);
		tok->range = range;
	} else {
		tok->range = CFRangeMake(0, 0);
	}
	tok->options = options;
	tok->pos = tok->range.location;
	tok->currentToken = CFRangeMake(kCFNotFound, 0);
	return tok;
}

void
CFStringTokenizerSetString(CFStringTokenizerRef tokenizer, CFStringRef string, CFRange range)
{
	if (tokenizer == NULL)
		return;
	if (tokenizer->string != NULL) {
		CFRelease(tokenizer->string);
		tokenizer->string = NULL;
	}
	if (string != NULL) {
		CFIndex len = CFStringGetLength(string);
		if (range.location < 0)
			range.location = 0;
		if (range.location > len)
			range.location = len;
		if (range.length < 0 || range.location + range.length > len)
			range.length = len - range.location;
		tokenizer->string = (CFStringRef)CFRetain(string);
		tokenizer->range = range;
	} else {
		tokenizer->range = CFRangeMake(0, 0);
	}
	tokenizer->pos = tokenizer->range.location;
	tokenizer->currentToken = CFRangeMake(kCFNotFound, 0);
}

CFOptionFlags
CFStringTokenizerAdvanceToNextToken(CFStringTokenizerRef tokenizer)
{
	if (tokenizer == NULL || tokenizer->string == NULL)
		return __kCFStringTokenizerTokenNone;

	CFIndex end = tokenizer->range.location + tokenizer->range.length;
	CFIndex i = tokenizer->pos;
	if (i >= end) {
		tokenizer->currentToken = CFRangeMake(kCFNotFound, 0);
		return __kCFStringTokenizerTokenNone;
	}

	CFOptionFlags unit = tokenizer->options & 0xFF;

	if (unit == __kCFStringTokenizerUnitParagraph || unit == __kCFStringTokenizerUnitLineBreak) {
		CFIndex start = i;
		while (i < end) {
			UniChar c = CFStringGetCharacterAtIndex(tokenizer->string, i++);
			if (c == '\r') {
				if (i < end && CFStringGetCharacterAtIndex(tokenizer->string, i) == '\n')
					i++;
				break;
			}
			if (c == '\n' || c == 0x2028 || c == 0x2029)
				break;
		}
		tokenizer->pos = i;
		tokenizer->currentToken = CFRangeMake(start, i - start);
		return __kCFStringTokenizerTokenNormal;
	}

	if (unit == __kCFStringTokenizerUnitSentence) {
		CFIndex start = i;
		while (i < end) {
			UniChar c = CFStringGetCharacterAtIndex(tokenizer->string, i++);
			if (c == '.' || c == '!' || c == '?' || c == '\n' || c == '\r') {
				while (i < end && __CFTokIsSpace(CFStringGetCharacterAtIndex(tokenizer->string, i)))
					i++;
				break;
			}
		}
		tokenizer->pos = i;
		tokenizer->currentToken = CFRangeMake(start, i - start);
		return __kCFStringTokenizerTokenNormal;
	}

	if (unit == __kCFStringTokenizerUnitWordBoundary) {
		CFIndex start = i;
		UniChar first = CFStringGetCharacterAtIndex(tokenizer->string, i);
		if (__CFTokIsCJK(first)) {
			i++;
		} else if (__CFTokIsWordChar(first)) {
			i++;
			while (i < end) {
				UniChar c = CFStringGetCharacterAtIndex(tokenizer->string, i);
				if (__CFTokIsCJK(c) || !__CFTokIsWordChar(c))
					break;
				i++;
			}
		} else {
			i++;
			while (i < end) {
				UniChar c = CFStringGetCharacterAtIndex(tokenizer->string, i);
				if (__CFTokIsWordChar(c))
					break;
				i++;
			}
		}
		tokenizer->pos = i;
		tokenizer->currentToken = CFRangeMake(start, i - start);
		return __kCFStringTokenizerTokenNormal;
	}

	/* Default: kCFStringTokenizerUnitWord */
	while (i < end && !__CFTokIsWordChar(CFStringGetCharacterAtIndex(tokenizer->string, i)))
		i++;
	if (i >= end) {
		tokenizer->pos = end;
		tokenizer->currentToken = CFRangeMake(kCFNotFound, 0);
		return __kCFStringTokenizerTokenNone;
	}

	CFIndex start = i;
	UniChar first = CFStringGetCharacterAtIndex(tokenizer->string, i);
	if (__CFTokIsCJK(first)) {
		i++;
	} else {
		i++;
		while (i < end) {
			UniChar c = CFStringGetCharacterAtIndex(tokenizer->string, i);
			if (__CFTokIsCJK(c))
				break;
			if (__CFTokIsWordChar(c)) {
				i++;
			} else if ((c == '\'' || c == 0x2019) && (i + 1) < end &&
			    __CFTokIsWordChar(CFStringGetCharacterAtIndex(tokenizer->string, i + 1))) {
				i++;
			} else {
				break;
			}
		}
	}
	tokenizer->pos = i;
	tokenizer->currentToken = CFRangeMake(start, i - start);
	return __kCFStringTokenizerTokenNormal;
}

CFRange
CFStringTokenizerGetCurrentTokenRange(CFStringTokenizerRef tokenizer)
{
	if (tokenizer == NULL)
		return CFRangeMake(kCFNotFound, 0);
	return tokenizer->currentToken;
}

CFOptionFlags
CFStringTokenizerGoToTokenAtIndex(CFStringTokenizerRef tokenizer, CFIndex index)
{
	if (tokenizer == NULL || tokenizer->string == NULL)
		return __kCFStringTokenizerTokenNone;
	CFIndex end = tokenizer->range.location + tokenizer->range.length;
	if (index < tokenizer->range.location || index >= end) {
		tokenizer->currentToken = CFRangeMake(kCFNotFound, 0);
		return __kCFStringTokenizerTokenNone;
	}
	tokenizer->pos = tokenizer->range.location;
	CFOptionFlags flags = __kCFStringTokenizerTokenNone;
	while ((flags = CFStringTokenizerAdvanceToNextToken(tokenizer)) != __kCFStringTokenizerTokenNone) {
		CFRange r = tokenizer->currentToken;
		if (index >= r.location && index < r.location + r.length)
			return flags;
		if (r.location > index)
			break;
	}
	tokenizer->currentToken = CFRangeMake(kCFNotFound, 0);
	return __kCFStringTokenizerTokenNone;
}
