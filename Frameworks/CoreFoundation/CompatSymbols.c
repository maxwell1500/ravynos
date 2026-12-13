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
const CFStringRef kCFURLKeysOfUnsetValuesKey = CFSTR("NSURLKeysOfUnsetValuesKey");
const CFStringRef kCFURLNameKey = CFSTR("NSURLNameKey");
const CFStringRef kCFURLLocalizedNameKey = CFSTR("NSURLLocalizedNameKey");
const CFStringRef kCFURLIsRegularFileKey = CFSTR("NSURLIsRegularFileKey");
const CFStringRef kCFURLIsDirectoryKey = CFSTR("NSURLIsDirectoryKey");
const CFStringRef kCFURLIsSymbolicLinkKey = CFSTR("NSURLIsSymbolicLinkKey");
const CFStringRef kCFURLIsVolumeKey = CFSTR("NSURLIsVolumeKey");
const CFStringRef kCFURLIsPackageKey = CFSTR("NSURLIsPackageKey");
const CFStringRef kCFURLIsApplicationKey = CFSTR("NSURLIsApplicationKey");
const CFStringRef kCFURLIsSystemImmutableKey = CFSTR("NSURLIsSystemImmutableKey");
const CFStringRef kCFURLIsUserImmutableKey = CFSTR("NSURLIsUserImmutableKey");
const CFStringRef kCFURLIsHiddenKey = CFSTR("NSURLIsHiddenKey");
const CFStringRef kCFURLHasHiddenExtensionKey = CFSTR("NSURLHasHiddenExtensionKey");
const CFStringRef kCFURLCreationDateKey = CFSTR("NSURLCreationDateKey");
const CFStringRef kCFURLContentAccessDateKey = CFSTR("NSURLContentAccessDateKey");
const CFStringRef kCFURLContentModificationDateKey = CFSTR("NSURLContentModificationDateKey");
const CFStringRef kCFURLAttributeModificationDateKey = CFSTR("NSURLAttributeModificationDateKey");
const CFStringRef kCFURLLinkCountKey = CFSTR("NSURLLinkCountKey");
const CFStringRef kCFURLParentDirectoryURLKey = CFSTR("NSURLParentDirectoryURLKey");
const CFStringRef kCFURLVolumeURLKey = CFSTR("NSURLVolumeURLKey");
const CFStringRef kCFURLTypeIdentifierKey = CFSTR("NSURLTypeIdentifierKey");
const CFStringRef kCFURLLocalizedTypeDescriptionKey = CFSTR("NSURLLocalizedTypeDescriptionKey");
const CFStringRef kCFURLLabelNumberKey = CFSTR("NSURLLabelNumberKey");
const CFStringRef kCFURLLabelColorKey = CFSTR("NSURLLabelColorKey");
const CFStringRef kCFURLLocalizedLabelKey = CFSTR("NSURLLocalizedLabelKey");
const CFStringRef kCFURLEffectiveIconKey = CFSTR("NSURLEffectiveIconKey");
const CFStringRef kCFURLCustomIconKey = CFSTR("NSURLCustomIconKey");
const CFStringRef kCFURLFileResourceIdentifierKey = CFSTR("NSURLFileResourceIdentifierKey");
const CFStringRef kCFURLVolumeIdentifierKey = CFSTR("NSURLVolumeIdentifierKey");
const CFStringRef kCFURLPreferredIOBlockSizeKey = CFSTR("NSURLPreferredIOBlockSizeKey");
const CFStringRef kCFURLIsReadableKey = CFSTR("NSURLIsReadableKey");
const CFStringRef kCFURLIsWritableKey = CFSTR("NSURLIsWritableKey");
const CFStringRef kCFURLIsExecutableKey = CFSTR("NSURLIsExecutableKey");
const CFStringRef kCFURLFileSecurityKey = CFSTR("NSURLFileSecurityKey");
const CFStringRef kCFURLIsExcludedFromBackupKey = CFSTR("NSURLIsExcludedFromBackupKey");
const CFStringRef kCFURLTagNamesKey = CFSTR("NSURLTagNamesKey");
const CFStringRef kCFURLPathKey = CFSTR("NSURLPathKey");
const CFStringRef kCFURLIsMountTriggerKey = CFSTR("NSURLIsMountTriggerKey");
const CFStringRef kCFURLGenerationIdentifierKey = CFSTR("NSURLGenerationIdentifierKey");
const CFStringRef kCFURLDocumentIdentifierKey = CFSTR("NSURLDocumentIdentifierKey");
const CFStringRef kCFURLAddedToDirectoryDateKey = CFSTR("NSURLAddedToDirectoryDateKey");
const CFStringRef kCFURLQuarantinePropertiesKey = CFSTR("NSURLQuarantinePropertiesKey");
const CFStringRef kCFURLFileResourceTypeKey = CFSTR("NSURLFileResourceTypeKey");
const CFStringRef kCFURLFileResourceTypeNamedPipe = CFSTR("NSURLFileResourceTypeNamedPipe");
const CFStringRef kCFURLFileResourceTypeCharacterSpecial = CFSTR("NSURLFileResourceTypeCharacterSpecial");
const CFStringRef kCFURLFileResourceTypeDirectory = CFSTR("NSURLFileResourceTypeDirectory");
const CFStringRef kCFURLFileResourceTypeBlockSpecial = CFSTR("NSURLFileResourceTypeBlockSpecial");
const CFStringRef kCFURLFileResourceTypeRegular = CFSTR("NSURLFileResourceTypeRegular");
const CFStringRef kCFURLFileResourceTypeSymbolicLink = CFSTR("NSURLFileResourceTypeSymbolicLink");
const CFStringRef kCFURLFileResourceTypeSocket = CFSTR("NSURLFileResourceTypeSocket");
const CFStringRef kCFURLFileResourceTypeUnknown = CFSTR("NSURLFileResourceTypeUnknown");
const CFStringRef kCFURLFileSizeKey = CFSTR("NSURLFileSizeKey");
const CFStringRef kCFURLFileAllocatedSizeKey = CFSTR("NSURLFileAllocatedSizeKey");
const CFStringRef kCFURLTotalFileSizeKey = CFSTR("NSURLTotalFileSizeKey");
const CFStringRef kCFURLTotalFileAllocatedSizeKey = CFSTR("NSURLTotalFileAllocatedSizeKey");
const CFStringRef kCFURLIsAliasFileKey = CFSTR("NSURLIsAliasFileKey");
const CFStringRef kCFURLVolumeLocalizedFormatDescriptionKey = CFSTR("NSURLVolumeLocalizedFormatDescriptionKey");
const CFStringRef kCFURLVolumeTotalCapacityKey = CFSTR("NSURLVolumeTotalCapacityKey");
const CFStringRef kCFURLVolumeAvailableCapacityKey = CFSTR("NSURLVolumeAvailableCapacityKey");
const CFStringRef kCFURLVolumeResourceCountKey = CFSTR("NSURLVolumeResourceCountKey");
const CFStringRef kCFURLVolumeSupportsPersistentIDsKey = CFSTR("NSURLVolumeSupportsPersistentIDsKey");
const CFStringRef kCFURLVolumeSupportsSymbolicLinksKey = CFSTR("NSURLVolumeSupportsSymbolicLinksKey");
const CFStringRef kCFURLVolumeSupportsHardLinksKey = CFSTR("NSURLVolumeSupportsHardLinksKey");
const CFStringRef kCFURLVolumeSupportsJournalingKey = CFSTR("NSURLVolumeSupportsJournalingKey");
const CFStringRef kCFURLVolumeIsJournalingKey = CFSTR("NSURLVolumeIsJournalingKey");
const CFStringRef kCFURLVolumeSupportsSparseFilesKey = CFSTR("NSURLVolumeSupportsSparseFilesKey");
const CFStringRef kCFURLVolumeSupportsZeroRunsKey = CFSTR("NSURLVolumeSupportsZeroRunsKey");
const CFStringRef kCFURLVolumeSupportsCaseSensitiveNamesKey = CFSTR("NSURLVolumeSupportsCaseSensitiveNamesKey");
const CFStringRef kCFURLVolumeSupportsCasePreservedNamesKey = CFSTR("NSURLVolumeSupportsCasePreservedNamesKey");
const CFStringRef kCFURLVolumeSupportsRootDirectoryDatesKey = CFSTR("NSURLVolumeSupportsRootDirectoryDatesKey");
const CFStringRef kCFURLVolumeSupportsVolumeSizesKey = CFSTR("NSURLVolumeSupportsVolumeSizesKey");
const CFStringRef kCFURLVolumeSupportsRenamingKey = CFSTR("NSURLVolumeSupportsRenamingKey");
const CFStringRef kCFURLVolumeSupportsAdvisoryFileLockingKey = CFSTR("NSURLVolumeSupportsAdvisoryFileLockingKey");
const CFStringRef kCFURLVolumeSupportsExtendedSecurityKey = CFSTR("NSURLVolumeSupportsExtendedSecurityKey");
const CFStringRef kCFURLVolumeIsBrowsableKey = CFSTR("NSURLVolumeIsBrowsableKey");
const CFStringRef kCFURLVolumeMaximumFileSizeKey = CFSTR("NSURLVolumeMaximumFileSizeKey");
const CFStringRef kCFURLVolumeIsEjectableKey = CFSTR("NSURLVolumeIsEjectableKey");
const CFStringRef kCFURLVolumeIsRemovableKey = CFSTR("NSURLVolumeIsRemovableKey");
const CFStringRef kCFURLVolumeIsInternalKey = CFSTR("NSURLVolumeIsInternalKey");
const CFStringRef kCFURLVolumeIsAutomountedKey = CFSTR("NSURLVolumeIsAutomountedKey");
const CFStringRef kCFURLVolumeIsLocalKey = CFSTR("NSURLVolumeIsLocalKey");
const CFStringRef kCFURLVolumeIsReadOnlyKey = CFSTR("NSURLVolumeIsReadOnlyKey");
const CFStringRef kCFURLVolumeCreationDateKey = CFSTR("NSURLVolumeCreationDateKey");
const CFStringRef kCFURLVolumeURLForRemountingKey = CFSTR("NSURLVolumeURLForRemountingKey");
const CFStringRef kCFURLVolumeUUIDStringKey = CFSTR("NSURLVolumeUUIDStringKey");
const CFStringRef kCFURLVolumeNameKey = CFSTR("NSURLVolumeNameKey");
const CFStringRef kCFURLVolumeLocalizedNameKey = CFSTR("NSURLVolumeLocalizedNameKey");
const CFStringRef kCFURLIsUbiquitousItemKey = CFSTR("NSURLIsUbiquitousItemKey");
const CFStringRef kCFURLUbiquitousItemHasUnresolvedConflictsKey = CFSTR("NSURLUbiquitousItemHasUnresolvedConflictsKey");
const CFStringRef kCFURLUbiquitousItemIsDownloadedKey = CFSTR("NSURLUbiquitousItemIsDownloadedKey");
const CFStringRef kCFURLUbiquitousItemIsDownloadingKey = CFSTR("NSURLUbiquitousItemIsDownloadingKey");
const CFStringRef kCFURLUbiquitousItemIsUploadedKey = CFSTR("NSURLUbiquitousItemIsUploadedKey");
const CFStringRef kCFURLUbiquitousItemIsUploadingKey = CFSTR("NSURLUbiquitousItemIsUploadingKey");
const CFStringRef kCFURLUbiquitousItemPercentDownloadedKey = CFSTR("NSURLUbiquitousItemPercentDownloadedKey");
const CFStringRef kCFURLUbiquitousItemPercentUploadedKey = CFSTR("NSURLUbiquitousItemPercentUploadedKey");
const CFStringRef kCFURLUbiquitousItemDownloadingStatusKey = CFSTR("NSURLUbiquitousItemDownloadingStatusKey");
const CFStringRef kCFURLUbiquitousItemDownloadingErrorKey = CFSTR("NSURLUbiquitousItemDownloadingErrorKey");
const CFStringRef kCFURLUbiquitousItemUploadingErrorKey = CFSTR("NSURLUbiquitousItemUploadingErrorKey");
const CFStringRef kCFURLUbiquitousItemDownloadingStatusNotDownloaded = CFSTR("NSURLUbiquitousItemDownloadingStatusNotDownloaded");
const CFStringRef kCFURLUbiquitousItemDownloadingStatusDownloaded = CFSTR("NSURLUbiquitousItemDownloadingStatusDownloaded");
const CFStringRef kCFURLUbiquitousItemDownloadingStatusCurrent = CFSTR("NSURLUbiquitousItemDownloadingStatusCurrent");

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
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFError.h>
#include <CoreFoundation/CFNumber.h>
#include <CoreFoundation/CFLocale.h>
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFDictionary.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <unicode/ubrk.h>
#include <unicode/uchar.h>
#include <unicode/uloc.h>
#include <unicode/uscript.h>
#include <unicode/utrans.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <poll.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/mount.h>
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

static void
__CFCompatStripTrailingSlashes(char *path)
{
	size_t len = strlen(path);
	while (len > 1 && path[len - 1] == '/')
		path[--len] = '\0';
}

static CFErrorRef
__CFCompatPOSIXError(int errCode)
{
	return CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainPOSIX, (CFIndex)errCode, NULL);
}

static struct timespec
__CFCompatTimespecFromCFAbsoluteTime(CFAbsoluteTime at)
{
	double unixTime = (double)at + (double)kCFAbsoluteTimeIntervalSince1970;
	double secFloor = floor(unixTime);
	long nsec = (long)((unixTime - secFloor) * 1e9);
	if (nsec < 0)
		nsec = 0;
	else if (nsec > 999999999L)
		nsec = 999999999L;
	struct timespec ts;
	ts.tv_sec = (time_t)secFloor;
	ts.tv_nsec = nsec;
	return ts;
}

/*
 * Bounded temporary resource-property storage keyed by (CFURLRef, CFStringRef).
 * Keeps the API functional without altering struct __CFURL's layout.
 */
#define __CFURL_TEMP_CAP 128

typedef struct {
	CFURLRef url;
	CFStringRef key;
	CFTypeRef value;
	uint64_t seq;
} __CFURLTempEntry;

static pthread_mutex_t __CFURLTempLock = PTHREAD_MUTEX_INITIALIZER;
static __CFURLTempEntry __CFURLTempEntries[__CFURL_TEMP_CAP];
static uint64_t __CFURLTempSeq = 0;

static Boolean
__CFURLCopyTemporaryResourcePropertyForKey(CFURLRef url, CFStringRef key, CFTypeRef *outValue)
{
	Boolean found = false;
	pthread_mutex_lock(&__CFURLTempLock);
	for (size_t i = 0; i < __CFURL_TEMP_CAP; i++) {
		if (__CFURLTempEntries[i].url == url && __CFURLTempEntries[i].key != NULL &&
		    CFEqual(__CFURLTempEntries[i].key, key)) {
			if (outValue != NULL)
				*outValue = __CFURLTempEntries[i].value ? CFRetain(__CFURLTempEntries[i].value) : NULL;
			__CFURLTempEntries[i].seq = ++__CFURLTempSeq;
			found = true;
			break;
		}
	}
	pthread_mutex_unlock(&__CFURLTempLock);
	return found;
}

void
CFURLSetTemporaryResourcePropertyForKey(CFURLRef url, CFStringRef key, CFTypeRef propertyValue)
{
	if (url == NULL || key == NULL)
		return;
	pthread_mutex_lock(&__CFURLTempLock);
	size_t slot = __CFURL_TEMP_CAP;
	size_t lruSlot = 0;
	uint64_t minSeq = UINT64_MAX;
	for (size_t i = 0; i < __CFURL_TEMP_CAP; i++) {
		if (__CFURLTempEntries[i].url == url && __CFURLTempEntries[i].key != NULL &&
		    CFEqual(__CFURLTempEntries[i].key, key)) {
			slot = i;
			break;
		}
		if (__CFURLTempEntries[i].url == NULL && slot == __CFURL_TEMP_CAP) {
			slot = i;
		}
		if (__CFURLTempEntries[i].seq < minSeq) {
			minSeq = __CFURLTempEntries[i].seq;
			lruSlot = i;
		}
	}
	if (slot == __CFURL_TEMP_CAP)
		slot = lruSlot;
	if (__CFURLTempEntries[slot].key != NULL) {
		CFRelease(__CFURLTempEntries[slot].key);
		__CFURLTempEntries[slot].key = NULL;
	}
	if (__CFURLTempEntries[slot].value != NULL) {
		CFRelease(__CFURLTempEntries[slot].value);
		__CFURLTempEntries[slot].value = NULL;
	}
	if (propertyValue == NULL) {
		__CFURLTempEntries[slot].url = NULL;
		__CFURLTempEntries[slot].seq = 0;
	} else {
		__CFURLTempEntries[slot].url = url;
		__CFURLTempEntries[slot].key = CFStringCreateCopy(kCFAllocatorDefault, key);
		__CFURLTempEntries[slot].value = CFRetain(propertyValue);
		__CFURLTempEntries[slot].seq = ++__CFURLTempSeq;
	}
	pthread_mutex_unlock(&__CFURLTempLock);
}

void
CFURLClearResourcePropertyCacheForKey(CFURLRef url, CFStringRef key)
{
	if (url == NULL || key == NULL)
		return;
	pthread_mutex_lock(&__CFURLTempLock);
	for (size_t i = 0; i < __CFURL_TEMP_CAP; i++) {
		if (__CFURLTempEntries[i].url == url && __CFURLTempEntries[i].key != NULL &&
		    CFEqual(__CFURLTempEntries[i].key, key)) {
			CFRelease(__CFURLTempEntries[i].key);
			if (__CFURLTempEntries[i].value != NULL)
				CFRelease(__CFURLTempEntries[i].value);
			__CFURLTempEntries[i].url = NULL;
			__CFURLTempEntries[i].key = NULL;
			__CFURLTempEntries[i].value = NULL;
			__CFURLTempEntries[i].seq = 0;
			break;
		}
	}
	pthread_mutex_unlock(&__CFURLTempLock);
}

void
CFURLClearResourcePropertyCache(CFURLRef url)
{
	if (url == NULL)
		return;
	pthread_mutex_lock(&__CFURLTempLock);
	for (size_t i = 0; i < __CFURL_TEMP_CAP; i++) {
		if (__CFURLTempEntries[i].url == url) {
			if (__CFURLTempEntries[i].key != NULL)
				CFRelease(__CFURLTempEntries[i].key);
			if (__CFURLTempEntries[i].value != NULL)
				CFRelease(__CFURLTempEntries[i].value);
			__CFURLTempEntries[i].url = NULL;
			__CFURLTempEntries[i].key = NULL;
			__CFURLTempEntries[i].value = NULL;
			__CFURLTempEntries[i].seq = 0;
		}
	}
	pthread_mutex_unlock(&__CFURLTempLock);
}

Boolean
CFURLResourceIsReachable(CFURLRef url, CFErrorRef *error)
{
	if (error != NULL)
		*error = NULL;
	if (url == NULL) {
		if (error != NULL)
			*error = __CFCompatPOSIXError(EINVAL);
		return false;
	}
	char path[PATH_MAX];
	if (!CFURLGetFileSystemRepresentation(url, true, (UInt8 *)path, (CFIndex)sizeof(path))) {
		if (error != NULL)
			*error = __CFCompatPOSIXError(EINVAL);
		return false;
	}
	struct stat lst;
	if (lstat(path, &lst) != 0) {
		if (error != NULL)
			*error = __CFCompatPOSIXError(errno);
		return false;
	}
	return true;
}

static const char *
__CFCompatLastSlash(const char *s)
{
	const char *last = NULL;
	if (s == NULL)
		return NULL;
	for (; *s != '\0'; s++) {
		if (*s == '/')
			last = s;
	}
	return last;
}

Boolean
CFURLCopyResourcePropertyForKey(CFURLRef url, CFStringRef key,
    void *propertyValueTypeRefPtr, CFErrorRef *error)
{
	if (propertyValueTypeRefPtr != NULL)
		*(CFTypeRef *)propertyValueTypeRefPtr = NULL;
	if (error != NULL)
		*error = NULL;
	if (url == NULL || key == NULL) {
		if (error != NULL)
			*error = __CFCompatPOSIXError(EINVAL);
		return false;
	}

	CFTypeRef tempVal = NULL;
	if (__CFURLCopyTemporaryResourcePropertyForKey(url, key, &tempVal)) {
		if (propertyValueTypeRefPtr != NULL)
			*(CFTypeRef *)propertyValueTypeRefPtr = tempVal;
		else if (tempVal != NULL)
			CFRelease(tempVal);
		return true;
	}

	if (CFEqual(key, kCFURLQuarantinePropertiesKey))
		return true;

	char path[PATH_MAX];
	if (!CFURLGetFileSystemRepresentation(url, true, (UInt8 *)path, (CFIndex)sizeof(path))) {
		if (error != NULL)
			*error = __CFCompatPOSIXError(EINVAL);
		return false;
	}
	__CFCompatStripTrailingSlashes(path);

	if (CFEqual(key, kCFURLPathKey)) {
		if (propertyValueTypeRefPtr != NULL)
			*(CFTypeRef *)propertyValueTypeRefPtr =
			    CFStringCreateWithCString(kCFAllocatorDefault, path, kCFStringEncodingUTF8);
		return true;
	}

	if (CFEqual(key, kCFURLParentDirectoryURLKey)) {
		if (propertyValueTypeRefPtr != NULL)
			*(CFTypeRef *)propertyValueTypeRefPtr =
			    CFURLCreateCopyDeletingLastPathComponent(kCFAllocatorDefault, url);
		return true;
	}

	const char *base = __CFCompatLastSlash(path);
	base = (base != NULL && base[1] != '\0') ? (base + 1) : path;

	if (CFEqual(key, kCFURLNameKey) || CFEqual(key, kCFURLLocalizedNameKey)) {
		if (propertyValueTypeRefPtr != NULL)
			*(CFTypeRef *)propertyValueTypeRefPtr =
			    CFStringCreateWithCString(kCFAllocatorDefault, base, kCFStringEncodingUTF8);
		return true;
	}

	struct stat lst;
	if (lstat(path, &lst) != 0) {
		if (CFEqual(key, kCFURLIsHiddenKey)) {
			Boolean hidden = (base[0] == '.' && strcmp(base, ".") != 0 && strcmp(base, "..") != 0);
			if (propertyValueTypeRefPtr != NULL)
				*(CFTypeRef *)propertyValueTypeRefPtr = CFRetain(hidden ? kCFBooleanTrue : kCFBooleanFalse);
			return true;
		}
		if (error != NULL)
			*error = __CFCompatPOSIXError(errno);
		return false;
	}
	struct stat st;
	if (stat(path, &st) != 0)
		st = lst;

	CFTypeRef value = NULL;
	if (CFEqual(key, kCFURLIsHiddenKey)) {
		Boolean hidden = (base[0] == '.' && strcmp(base, ".") != 0 && strcmp(base, "..") != 0) ||
		    ((lst.st_flags & UF_HIDDEN) != 0);
		value = CFRetain(hidden ? kCFBooleanTrue : kCFBooleanFalse);
	} else if (CFEqual(key, kCFURLIsUserImmutableKey)) {
		value = CFRetain((st.st_flags & UF_IMMUTABLE) ? kCFBooleanTrue : kCFBooleanFalse);
	} else if (CFEqual(key, kCFURLIsSystemImmutableKey)) {
		value = CFRetain((st.st_flags & SF_IMMUTABLE) ? kCFBooleanTrue : kCFBooleanFalse);
	} else if (CFEqual(key, kCFURLIsDirectoryKey)) {
		value = CFRetain(S_ISDIR(st.st_mode) ? kCFBooleanTrue : kCFBooleanFalse);
	} else if (CFEqual(key, kCFURLIsRegularFileKey)) {
		value = CFRetain(S_ISREG(st.st_mode) ? kCFBooleanTrue : kCFBooleanFalse);
	} else if (CFEqual(key, kCFURLIsSymbolicLinkKey) ||
	    CFEqual(key, kCFURLIsAliasFileKey)) {
		value = CFRetain(S_ISLNK(lst.st_mode) ? kCFBooleanTrue : kCFBooleanFalse);
	} else if (CFEqual(key, kCFURLIsReadableKey)) {
		value = CFRetain((access(path, R_OK) == 0) ? kCFBooleanTrue : kCFBooleanFalse);
	} else if (CFEqual(key, kCFURLIsWritableKey)) {
		value = CFRetain((access(path, W_OK) == 0) ? kCFBooleanTrue : kCFBooleanFalse);
	} else if (CFEqual(key, kCFURLIsExecutableKey)) {
		value = CFRetain((access(path, X_OK) == 0) ? kCFBooleanTrue : kCFBooleanFalse);
	} else if (CFEqual(key, kCFURLIsApplicationKey)) {
		Boolean isApp = S_ISDIR(st.st_mode) && __CFCompatHasSuffix(base, ".app");
		value = CFRetain(isApp ? kCFBooleanTrue : kCFBooleanFalse);
	} else if (CFEqual(key, kCFURLIsPackageKey)) {
		Boolean isPkg = S_ISDIR(st.st_mode) &&
		    (__CFCompatHasSuffix(base, ".app") ||
		     __CFCompatHasSuffix(base, ".bundle") ||
		     __CFCompatHasSuffix(base, ".framework") ||
		     __CFCompatHasSuffix(base, ".kext") ||
		     __CFCompatHasSuffix(base, ".pkg"));
		value = CFRetain(isPkg ? kCFBooleanTrue : kCFBooleanFalse);
	} else if (CFEqual(key, kCFURLFileSizeKey) ||
	    CFEqual(key, kCFURLTotalFileSizeKey)) {
		int64_t sz = (int64_t)st.st_size;
		value = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &sz);
	} else if (CFEqual(key, kCFURLFileAllocatedSizeKey) ||
	    CFEqual(key, kCFURLTotalFileAllocatedSizeKey)) {
		int64_t sz = (int64_t)st.st_blocks * 512;
		value = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &sz);
	} else if (CFEqual(key, kCFURLLinkCountKey)) {
		int64_t lc = (int64_t)st.st_nlink;
		value = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &lc);
	} else if (CFEqual(key, kCFURLPreferredIOBlockSizeKey)) {
		int64_t bsz = (int64_t)st.st_blksize;
		value = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &bsz);
	} else if (CFEqual(key, kCFURLContentModificationDateKey)) {
		CFAbsoluteTime t = (CFAbsoluteTime)st.st_mtimespec.tv_sec - kCFAbsoluteTimeIntervalSince1970 +
		    (double)st.st_mtimespec.tv_nsec * 1e-9;
		value = CFDateCreate(kCFAllocatorDefault, t);
	} else if (CFEqual(key, kCFURLContentAccessDateKey)) {
		CFAbsoluteTime t = (CFAbsoluteTime)st.st_atimespec.tv_sec - kCFAbsoluteTimeIntervalSince1970 +
		    (double)st.st_atimespec.tv_nsec * 1e-9;
		value = CFDateCreate(kCFAllocatorDefault, t);
	} else if (CFEqual(key, kCFURLCreationDateKey)) {
		CFAbsoluteTime t = (CFAbsoluteTime)st.st_birthtimespec.tv_sec - kCFAbsoluteTimeIntervalSince1970 +
		    (double)st.st_birthtimespec.tv_nsec * 1e-9;
		value = CFDateCreate(kCFAllocatorDefault, t);
	} else if (CFEqual(key, kCFURLAttributeModificationDateKey)) {
		CFAbsoluteTime t = (CFAbsoluteTime)st.st_ctimespec.tv_sec - kCFAbsoluteTimeIntervalSince1970 +
		    (double)st.st_ctimespec.tv_nsec * 1e-9;
		value = CFDateCreate(kCFAllocatorDefault, t);
	} else if (CFEqual(key, kCFURLFileResourceIdentifierKey)) {
		struct {
			uint64_t dev;
			uint64_t ino;
		} ident = { (uint64_t)st.st_dev, (uint64_t)st.st_ino };
		value = CFDataCreate(kCFAllocatorDefault, (const UInt8 *)&ident, (CFIndex)sizeof(ident));
	} else if (CFEqual(key, kCFURLVolumeIdentifierKey)) {
		int64_t dev = (int64_t)st.st_dev;
		value = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &dev);
	} else if (CFEqual(key, kCFURLIsExcludedFromBackupKey) ||
	    CFEqual(key, kCFURLHasHiddenExtensionKey) ||
	    CFEqual(key, kCFURLIsMountTriggerKey) ||
	    CFEqual(key, kCFURLIsUbiquitousItemKey)) {
		value = CFRetain(kCFBooleanFalse);
	} else if (CFEqual(key, kCFURLFileResourceTypeKey)) {
		if (S_ISDIR(lst.st_mode))
			value = CFRetain(kCFURLFileResourceTypeDirectory);
		else if (S_ISREG(lst.st_mode))
			value = CFRetain(kCFURLFileResourceTypeRegular);
		else if (S_ISLNK(lst.st_mode))
			value = CFRetain(kCFURLFileResourceTypeSymbolicLink);
		else if (S_ISFIFO(lst.st_mode))
			value = CFRetain(kCFURLFileResourceTypeNamedPipe);
		else if (S_ISSOCK(lst.st_mode))
			value = CFRetain(kCFURLFileResourceTypeSocket);
		else if (S_ISCHR(lst.st_mode))
			value = CFRetain(kCFURLFileResourceTypeCharacterSpecial);
		else if (S_ISBLK(lst.st_mode))
			value = CFRetain(kCFURLFileResourceTypeBlockSpecial);
		else
			value = CFRetain(kCFURLFileResourceTypeUnknown);
	} else {
		struct statfs sfs;
		if (statfs(path, &sfs) == 0) {
			if (CFEqual(key, kCFURLVolumeURLKey)) {
				value = CFURLCreateFromFileSystemRepresentation(kCFAllocatorDefault,
				    (const UInt8 *)sfs.f_mntonname, (CFIndex)strlen(sfs.f_mntonname), true);
			} else if (CFEqual(key, kCFURLIsVolumeKey)) {
				value = CFRetain(strcmp(path, sfs.f_mntonname) == 0 ? kCFBooleanTrue : kCFBooleanFalse);
			} else if (CFEqual(key, kCFURLVolumeTotalCapacityKey)) {
				int64_t cap = (int64_t)sfs.f_blocks * (int64_t)sfs.f_bsize;
				value = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &cap);
			} else if (CFEqual(key, kCFURLVolumeAvailableCapacityKey)) {
				int64_t avail = (int64_t)sfs.f_bavail * (int64_t)sfs.f_bsize;
				value = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &avail);
			} else if (CFEqual(key, kCFURLVolumeIsReadOnlyKey)) {
				value = CFRetain((sfs.f_flags & MNT_RDONLY) ? kCFBooleanTrue : kCFBooleanFalse);
			} else if (CFEqual(key, kCFURLVolumeIsLocalKey)) {
				value = CFRetain((sfs.f_flags & MNT_LOCAL) ? kCFBooleanTrue : kCFBooleanFalse);
			} else if (CFEqual(key, kCFURLVolumeNameKey) ||
			    CFEqual(key, kCFURLVolumeLocalizedNameKey)) {
				const char *mntSlash = __CFCompatLastSlash(sfs.f_mntonname);
				const char *vname = strcmp(sfs.f_mntonname, "/") == 0 ? "ravynOS" :
				    (mntSlash != NULL ? mntSlash + 1 : sfs.f_mntonname);
				value = CFStringCreateWithCString(kCFAllocatorDefault, vname, kCFStringEncodingUTF8);
			}
		}
	}

	if (propertyValueTypeRefPtr != NULL)
		*(CFTypeRef *)propertyValueTypeRefPtr = value;
	else if (value != NULL)
		CFRelease(value);
	return true;
}

CFDictionaryRef
CFURLCopyResourcePropertiesForKeys(CFURLRef url, CFArrayRef keys, CFErrorRef *error)
{
	if (error != NULL)
		*error = NULL;
	if (url == NULL || keys == NULL) {
		if (error != NULL)
			*error = __CFCompatPOSIXError(EINVAL);
		return NULL;
	}
	CFMutableDictionaryRef dict = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
	    &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
	if (dict == NULL)
		return NULL;
	CFIndex count = CFArrayGetCount(keys);
	for (CFIndex i = 0; i < count; i++) {
		CFStringRef key = (CFStringRef)CFArrayGetValueAtIndex(keys, i);
		CFTypeRef val = NULL;
		if (!CFURLCopyResourcePropertyForKey(url, key, &val, error)) {
			CFRelease(dict);
			return NULL;
		}
		if (val != NULL) {
			CFDictionarySetValue(dict, key, val);
			CFRelease(val);
		}
	}
	return dict;
}

Boolean
CFURLSetResourcePropertyForKey(CFURLRef url, CFStringRef key,
    CFTypeRef propertyValue, CFErrorRef *error)
{
	if (error != NULL)
		*error = NULL;
	if (url == NULL || key == NULL) {
		if (error != NULL)
			*error = __CFCompatPOSIXError(EINVAL);
		return false;
	}

	char path[PATH_MAX];
	if (!CFURLGetFileSystemRepresentation(url, true, (UInt8 *)path, (CFIndex)sizeof(path))) {
		if (error != NULL)
			*error = __CFCompatPOSIXError(EINVAL);
		return false;
	}
	__CFCompatStripTrailingSlashes(path);

	struct stat lst;
	if (lstat(path, &lst) != 0) {
		if (error != NULL)
			*error = __CFCompatPOSIXError(errno);
		return false;
	}

	if (CFEqual(key, kCFURLContentModificationDateKey) ||
	    CFEqual(key, kCFURLContentAccessDateKey)) {
		if (propertyValue == NULL || CFGetTypeID(propertyValue) != CFDateGetTypeID()) {
			if (error != NULL)
				*error = __CFCompatPOSIXError(EINVAL);
			return false;
		}
		struct timespec times[2];
		struct timespec target = __CFCompatTimespecFromCFAbsoluteTime(
		    CFDateGetAbsoluteTime((CFDateRef)propertyValue));
		if (CFEqual(key, kCFURLContentAccessDateKey)) {
			times[0] = target;
			times[1].tv_sec = 0;
			times[1].tv_nsec = UTIME_OMIT;
		} else {
			times[0].tv_sec = 0;
			times[0].tv_nsec = UTIME_OMIT;
			times[1] = target;
		}
		if (utimensat(AT_FDCWD, path, times, 0) != 0) {
			if (error != NULL)
				*error = __CFCompatPOSIXError(errno);
			return false;
		}
		return true;
	}

	if (CFEqual(key, kCFURLCreationDateKey)) {
		if (propertyValue == NULL || CFGetTypeID(propertyValue) != CFDateGetTypeID()) {
			if (error != NULL)
				*error = __CFCompatPOSIXError(EINVAL);
			return false;
		}
		struct attrlist al;
		memset(&al, 0, sizeof(al));
		al.bitmapcount = ATTR_BIT_MAP_COUNT;
		al.commonattr = ATTR_CMN_CRTIME;
		struct timespec crtime = __CFCompatTimespecFromCFAbsoluteTime(
		    CFDateGetAbsoluteTime((CFDateRef)propertyValue));
		if (setattrlist(path, &al, &crtime, sizeof(crtime), 0) != 0) {
			if (errno == ENOSYS || errno == ENOTSUP)
				return true;
			if (error != NULL)
				*error = __CFCompatPOSIXError(errno);
			return false;
		}
		return true;
	}

	if (CFEqual(key, kCFURLIsHiddenKey) ||
	    CFEqual(key, kCFURLIsUserImmutableKey) ||
	    CFEqual(key, kCFURLIsSystemImmutableKey)) {
		if (propertyValue == NULL || CFGetTypeID(propertyValue) != CFBooleanGetTypeID()) {
			if (error != NULL)
				*error = __CFCompatPOSIXError(EINVAL);
			return false;
		}
		uint32_t bit = UF_HIDDEN;
		if (CFEqual(key, kCFURLIsUserImmutableKey))
			bit = UF_IMMUTABLE;
		else if (CFEqual(key, kCFURLIsSystemImmutableKey))
			bit = SF_IMMUTABLE;
		uint32_t newFlags = CFBooleanGetValue((CFBooleanRef)propertyValue) ?
		    (lst.st_flags | bit) : (lst.st_flags & ~bit);
		if (lchflags(path, newFlags) != 0) {
			if (errno == ENOSYS || errno == ENOTSUP)
				return true;
			if (error != NULL)
				*error = __CFCompatPOSIXError(errno);
			return false;
		}
		return true;
	}

	if (CFEqual(key, kCFURLNameKey)) {
		if (propertyValue == NULL || CFGetTypeID(propertyValue) != CFStringGetTypeID()) {
			if (error != NULL)
				*error = __CFCompatPOSIXError(EINVAL);
			return false;
		}
		char newName[NAME_MAX + 1];
		if (!CFStringGetCString((CFStringRef)propertyValue, newName,
		    (CFIndex)sizeof(newName), kCFStringEncodingUTF8) ||
		    newName[0] == '\0' || strchr(newName, '/') != NULL ||
		    strcmp(newName, ".") == 0 || strcmp(newName, "..") == 0) {
			if (error != NULL)
				*error = __CFCompatPOSIXError(EINVAL);
			return false;
		}
		char newPath[PATH_MAX];
		const char *slash = __CFCompatLastSlash(path);
		if (slash != NULL) {
			size_t dirLen = (size_t)(slash - path + 1);
			size_t nameLen = strlen(newName);
			if (dirLen + nameLen >= sizeof(newPath)) {
				if (error != NULL)
					*error = __CFCompatPOSIXError(ENAMETOOLONG);
				return false;
			}
			memcpy(newPath, path, dirLen);
			memcpy(newPath + dirLen, newName, nameLen + 1);
		} else {
			size_t nameLen = strlen(newName);
			if (nameLen >= sizeof(newPath)) {
				if (error != NULL)
					*error = __CFCompatPOSIXError(ENAMETOOLONG);
				return false;
			}
			memcpy(newPath, newName, nameLen + 1);
		}
		if (rename(path, newPath) != 0) {
			if (error != NULL)
				*error = __CFCompatPOSIXError(errno);
			return false;
		}
		return true;
	}

	/* Per Apple CFURL docs: read-only or unsupported properties are ignored without error. */
	return true;
}

Boolean
CFURLSetResourcePropertiesForKeys(CFURLRef url, CFDictionaryRef keyedPropertyValues, CFErrorRef *error)
{
	if (error != NULL)
		*error = NULL;
	if (url == NULL || keyedPropertyValues == NULL) {
		if (error != NULL)
			*error = __CFCompatPOSIXError(EINVAL);
		return false;
	}
	CFIndex count = CFDictionaryGetCount(keyedPropertyValues);
	if (count == 0)
		return true;

	const void *stackKeys[32];
	const void *stackVals[32];
	const void **keys = stackKeys;
	const void **vals = stackVals;
	if (count > 32) {
		keys = (const void **)malloc((size_t)count * sizeof(void *));
		vals = (const void **)malloc((size_t)count * sizeof(void *));
		if (keys == NULL || vals == NULL) {
			free(keys);
			free(vals);
			if (error != NULL)
				*error = __CFCompatPOSIXError(ENOMEM);
			return false;
		}
	}
	CFDictionaryGetKeysAndValues(keyedPropertyValues, keys, vals);

	Boolean ok = true;
	CFErrorRef firstErr = NULL;
	CFMutableArrayRef unsetKeys = NULL;
	for (CFIndex i = 0; i < count; i++) {
		if (ok) {
			CFErrorRef itemErr = NULL;
			if (!CFURLSetResourcePropertyForKey(url, (CFStringRef)keys[i],
			    (CFTypeRef)vals[i], &itemErr)) {
				ok = false;
				firstErr = itemErr;
				unsetKeys = CFArrayCreateMutable(kCFAllocatorDefault, count - i, &kCFTypeArrayCallBacks);
				if (unsetKeys != NULL)
					CFArrayAppendValue(unsetKeys, keys[i]);
			}
		} else if (unsetKeys != NULL) {
			CFArrayAppendValue(unsetKeys, keys[i]);
		}
	}

	if (!ok && error != NULL) {
		CFMutableDictionaryRef userInfo = CFDictionaryCreateMutable(kCFAllocatorDefault, 2,
		    &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
		if (userInfo != NULL) {
			if (unsetKeys != NULL)
				CFDictionarySetValue(userInfo, kCFURLKeysOfUnsetValuesKey, unsetKeys);
			if (firstErr != NULL)
				CFDictionarySetValue(userInfo, kCFErrorUnderlyingErrorKey, firstErr);
		}
		CFStringRef domain = firstErr ? CFErrorGetDomain(firstErr) : kCFErrorDomainPOSIX;
		CFIndex code = firstErr ? CFErrorGetCode(firstErr) : EINVAL;
		*error = CFErrorCreate(kCFAllocatorDefault, domain, code, userInfo);
		if (userInfo != NULL)
			CFRelease(userInfo);
	}
	if (firstErr != NULL)
		CFRelease(firstErr);
	if (unsetKeys != NULL)
		CFRelease(unsetKeys);
	if (keys != stackKeys) {
		free(keys);
		free(vals);
	}
	return ok;
}

/* --------------------------------------------------------------------------
 * CFAttributedString
 * -------------------------------------------------------------------------- */

static CFTypeID __kCFAttributedStringTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t __CFAttributedStringTypeOnce = PTHREAD_ONCE_INIT;

static const CFRuntimeClass __CFAttributedStringClass = {
	0,
	"CFAttributedString",
	NULL,
	NULL,
	NULL,
	NULL,
	NULL,
	NULL,
	NULL
};

static void
__CFAttributedStringRegisterType(void)
{
	__kCFAttributedStringTypeID = _CFRuntimeRegisterClass(&__CFAttributedStringClass);
}

CFTypeID
CFAttributedStringGetTypeID(void)
{
	pthread_once(&__CFAttributedStringTypeOnce, __CFAttributedStringRegisterType);
	return __kCFAttributedStringTypeID;
}

static NSRange
__CFCompatNSRange(CFRange range)
{
	NSRange r;
	r.location = (range.location < 0) ? 0UL : (NSUInteger)range.location;
	r.length = (range.length < 0) ? 0UL : (NSUInteger)range.length;
	return r;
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
CFAttributedStringCreateWithSubstring(CFAllocatorRef alloc, CFTypeRef aStr, CFRange range)
{
	(void)alloc;
	if (aStr == NULL)
		return NULL;
	id (*msg1)(id, SEL, NSRange) = (id (*)(id, SEL, NSRange))objc_msgSend;
	id sub = msg1((id)aStr, sel_registerName("attributedSubstringFromRange:"), __CFCompatNSRange(range));
	return sub ? CFRetain((CFTypeRef)sub) : NULL;
}

CFTypeRef
CFAttributedStringCreateCopy(CFAllocatorRef alloc, CFTypeRef aStr)
{
	(void)alloc;
	if (aStr == NULL)
		return NULL;
	Class cls = objc_lookUpClass("NSAttributedString");
	if (cls == Nil)
		return NULL;
	id (*msg0)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
	id (*msg1)(id, SEL, id) = (id (*)(id, SEL, id))objc_msgSend;
	id obj = msg0((id)cls, sel_registerName("alloc"));
	return (CFTypeRef)msg1(obj, sel_registerName("initWithAttributedString:"), (id)aStr);
}

CFStringRef
CFAttributedStringGetString(CFTypeRef aStr)
{
	if (aStr == NULL)
		return NULL;
	id (*msg0)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
	return (CFStringRef)msg0((id)aStr, sel_registerName("string"));
}

CFIndex
CFAttributedStringGetLength(CFTypeRef aStr)
{
	if (aStr == NULL)
		return 0;
	NSUInteger (*msg0)(id, SEL) = (NSUInteger (*)(id, SEL))objc_msgSend;
	return (CFIndex)msg0((id)aStr, sel_registerName("length"));
}

CFDictionaryRef
CFAttributedStringGetAttributes(CFTypeRef aStr, CFIndex loc, CFRange *effectiveRange)
{
	if (aStr == NULL || loc < 0 || loc >= CFAttributedStringGetLength(aStr)) {
		if (effectiveRange != NULL)
			*effectiveRange = CFRangeMake(kCFNotFound, 0);
		return NULL;
	}
	NSRange eff = { 0, 0 };
	id (*msg2)(id, SEL, NSUInteger, NSRange *) =
	    (id (*)(id, SEL, NSUInteger, NSRange *))objc_msgSend;
	id dict = msg2((id)aStr, sel_registerName("attributesAtIndex:effectiveRange:"),
	    (NSUInteger)loc, effectiveRange ? &eff : NULL);
	if (effectiveRange != NULL)
		*effectiveRange = CFRangeMake((CFIndex)eff.location, (CFIndex)eff.length);
	return (CFDictionaryRef)dict;
}

CFTypeRef
CFAttributedStringGetAttribute(CFTypeRef aStr, CFIndex loc, CFStringRef attrName, CFRange *effectiveRange)
{
	if (aStr == NULL || attrName == NULL || loc < 0 || loc >= CFAttributedStringGetLength(aStr)) {
		if (effectiveRange != NULL)
			*effectiveRange = CFRangeMake(kCFNotFound, 0);
		return NULL;
	}
	NSRange eff = { 0, 0 };
	id (*msg3)(id, SEL, id, NSUInteger, NSRange *) =
	    (id (*)(id, SEL, id, NSUInteger, NSRange *))objc_msgSend;
	id val = msg3((id)aStr, sel_registerName("attribute:atIndex:effectiveRange:"),
	    (id)attrName, (NSUInteger)loc, effectiveRange ? &eff : NULL);
	if (effectiveRange != NULL)
		*effectiveRange = CFRangeMake((CFIndex)eff.location, (CFIndex)eff.length);
	return (CFTypeRef)val;
}

static Boolean
__CFCompatObjCEqual(CFTypeRef a, CFTypeRef b)
{
	if (a == b)
		return true;
	if (a == NULL || b == NULL)
		return false;
	BOOL (*msg1)(id, SEL, id) = (BOOL (*)(id, SEL, id))objc_msgSend;
	return msg1((id)a, sel_registerName("isEqual:"), (id)b) ? true : false;
}

CFDictionaryRef
CFAttributedStringGetAttributesAndLongestEffectiveRange(CFTypeRef aStr, CFIndex loc,
    CFRange inRange, CFRange *longestEffectiveRange)
{
	CFRange eff = CFRangeMake(kCFNotFound, 0);
	CFDictionaryRef base = CFAttributedStringGetAttributes(aStr, loc, &eff);
	if (longestEffectiveRange == NULL || base == NULL || eff.location == kCFNotFound) {
		if (longestEffectiveRange != NULL)
			*longestEffectiveRange = eff;
		return base;
	}
	CFIndex minPos = inRange.location < 0 ? 0 : inRange.location;
	CFIndex maxPos = inRange.location + inRange.length;
	CFIndex totalLen = CFAttributedStringGetLength(aStr);
	if (maxPos > totalLen)
		maxPos = totalLen;
	CFIndex start = eff.location < minPos ? minPos : eff.location;
	CFIndex end = eff.location + eff.length;
	if (end > maxPos)
		end = maxPos;
	while (start > minPos) {
		CFRange prevEff;
		CFDictionaryRef prev = CFAttributedStringGetAttributes(aStr, start - 1, &prevEff);
		if (!__CFCompatObjCEqual(prev, base))
			break;
		start = prevEff.location < minPos ? minPos : prevEff.location;
	}
	while (end < maxPos) {
		CFRange nextEff;
		CFDictionaryRef next = CFAttributedStringGetAttributes(aStr, end, &nextEff);
		if (!__CFCompatObjCEqual(next, base) || nextEff.length <= 0)
			break;
		end = nextEff.location + nextEff.length;
		if (end > maxPos)
			end = maxPos;
	}
	*longestEffectiveRange = CFRangeMake(start, end - start);
	return base;
}

CFTypeRef
CFAttributedStringGetAttributeAndLongestEffectiveRange(CFTypeRef aStr, CFIndex loc,
    CFStringRef attrName, CFRange inRange, CFRange *longestEffectiveRange)
{
	CFRange eff = CFRangeMake(kCFNotFound, 0);
	CFTypeRef base = CFAttributedStringGetAttribute(aStr, loc, attrName, &eff);
	if (longestEffectiveRange == NULL || eff.location == kCFNotFound) {
		if (longestEffectiveRange != NULL)
			*longestEffectiveRange = eff;
		return base;
	}
	CFIndex minPos = inRange.location < 0 ? 0 : inRange.location;
	CFIndex maxPos = inRange.location + inRange.length;
	CFIndex totalLen = CFAttributedStringGetLength(aStr);
	if (maxPos > totalLen)
		maxPos = totalLen;
	CFIndex start = eff.location < minPos ? minPos : eff.location;
	CFIndex end = eff.location + eff.length;
	if (end > maxPos)
		end = maxPos;
	while (start > minPos) {
		CFRange prevEff;
		CFTypeRef prev = CFAttributedStringGetAttribute(aStr, start - 1, attrName, &prevEff);
		if (!__CFCompatObjCEqual(prev, base))
			break;
		start = prevEff.location < minPos ? minPos : prevEff.location;
	}
	while (end < maxPos) {
		CFRange nextEff;
		CFTypeRef next = CFAttributedStringGetAttribute(aStr, end, attrName, &nextEff);
		if (!__CFCompatObjCEqual(next, base) || nextEff.length <= 0)
			break;
		end = nextEff.location + nextEff.length;
		if (end > maxPos)
			end = maxPos;
	}
	*longestEffectiveRange = CFRangeMake(start, end - start);
	return base;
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

CFTypeRef
CFAttributedStringCreateMutableCopy(CFAllocatorRef alloc, CFIndex maxLength, CFTypeRef aStr)
{
	(void)alloc;
	(void)maxLength;
	if (aStr == NULL)
		return CFAttributedStringCreateMutable(alloc, maxLength);
	Class cls = objc_lookUpClass("NSMutableAttributedString");
	if (cls == Nil)
		return NULL;
	id (*msg0)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
	id (*msg1)(id, SEL, id) = (id (*)(id, SEL, id))objc_msgSend;
	id obj = msg0((id)cls, sel_registerName("alloc"));
	return (CFTypeRef)msg1(obj, sel_registerName("initWithAttributedString:"), (id)aStr);
}

void
CFAttributedStringReplaceString(CFTypeRef aStr, CFRange range, CFStringRef replacement)
{
	if (aStr == NULL)
		return;
	void (*msg2)(id, SEL, NSRange, id) = (void (*)(id, SEL, NSRange, id))objc_msgSend;
	msg2((id)aStr, sel_registerName("replaceCharactersInRange:withString:"),
	    __CFCompatNSRange(range), replacement ? (id)replacement : (id)CFSTR(""));
}

CFMutableStringRef
CFAttributedStringGetMutableString(CFTypeRef aStr)
{
	if (aStr == NULL)
		return NULL;
	id (*msg0)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
	return (CFMutableStringRef)msg0((id)aStr, sel_registerName("mutableString"));
}

void
CFAttributedStringSetAttributes(CFTypeRef aStr, CFRange range, CFDictionaryRef replacement, Boolean clearOtherAttributes)
{
	if (aStr == NULL)
		return;
	void (*msg2)(id, SEL, id, NSRange) = (void (*)(id, SEL, id, NSRange))objc_msgSend;
	SEL sel = clearOtherAttributes ?
	    sel_registerName("setAttributes:range:") :
	    sel_registerName("addAttributes:range:");
	msg2((id)aStr, sel, (id)replacement, __CFCompatNSRange(range));
}

void
CFAttributedStringSetAttribute(CFTypeRef aStr, CFRange range, CFStringRef attrName, CFTypeRef value)
{
	if (aStr == NULL || attrName == NULL || value == NULL)
		return;
	void (*msg3)(id, SEL, id, id, NSRange) = (void (*)(id, SEL, id, id, NSRange))objc_msgSend;
	msg3((id)aStr, sel_registerName("addAttribute:value:range:"),
	    (id)attrName, (id)value, __CFCompatNSRange(range));
}

void
CFAttributedStringRemoveAttribute(CFTypeRef aStr, CFRange range, CFStringRef attrName)
{
	if (aStr == NULL || attrName == NULL)
		return;
	void (*msg2)(id, SEL, id, NSRange) = (void (*)(id, SEL, id, NSRange))objc_msgSend;
	msg2((id)aStr, sel_registerName("removeAttribute:range:"),
	    (id)attrName, __CFCompatNSRange(range));
}

void
CFAttributedStringReplaceAttributedString(CFTypeRef aStr, CFRange range, CFTypeRef replacement)
{
	if (aStr == NULL || replacement == NULL)
		return;
	void (*msg2)(id, SEL, NSRange, id) = (void (*)(id, SEL, NSRange, id))objc_msgSend;
	msg2((id)aStr, sel_registerName("replaceCharactersInRange:withAttributedString:"),
	    __CFCompatNSRange(range), (id)replacement);
}

void
CFAttributedStringBeginEditing(CFTypeRef aStr)
{
	if (aStr == NULL)
		return;
	void (*msg0)(id, SEL) = (void (*)(id, SEL))objc_msgSend;
	msg0((id)aStr, sel_registerName("beginEditing"));
}

void
CFAttributedStringEndEditing(CFTypeRef aStr)
{
	if (aStr == NULL)
		return;
	void (*msg0)(id, SEL) = (void (*)(id, SEL))objc_msgSend;
	msg0((id)aStr, sel_registerName("endEditing"));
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
	__kCFStringTokenizerUnitWord                       = 0,
	__kCFStringTokenizerUnitSentence                   = 1,
	__kCFStringTokenizerUnitParagraph                  = 2,
	__kCFStringTokenizerUnitLineBreak                  = 3,
	__kCFStringTokenizerUnitWordBoundary               = 4,

	__kCFStringTokenizerAttributeLatinTranscription    = 1UL << 16,
	__kCFStringTokenizerAttributeLanguage              = 1UL << 17,

	__kCFStringTokenizerTokenNone                      = 0,
	__kCFStringTokenizerTokenNormal                    = 1UL << 0,
	__kCFStringTokenizerTokenHasSubTokensMask          = 1UL << 1,
	__kCFStringTokenizerTokenHasDerivedSubTokensMask   = 1UL << 2,
	__kCFStringTokenizerTokenHasHasNumbersMask         = 1UL << 3,
	__kCFStringTokenizerTokenHasNonLettersMask         = 1UL << 4,
	__kCFStringTokenizerTokenIsCJWordMask              = 1UL << 5
};

typedef struct __CFStringTokenizer *CFStringTokenizerRef;

struct __CFStringTokenizer {
	CFRuntimeBase _base;
	CFStringRef string;
	CFLocaleRef locale;
	char localeID[128];
	UBreakIterator *brk;
	UChar *chars;
	CFRange range;
	CFOptionFlags options;
	CFIndex pos;
	CFRange currentToken;
	CFOptionFlags currentTokenType;
};

static CFTypeID __kCFStringTokenizerTypeID = _kCFRuntimeNotATypeID;
static pthread_once_t __CFStringTokenizerTypeOnce = PTHREAD_ONCE_INIT;

static void
__CFStringTokenizerFinalize(CFTypeRef cf)
{
	struct __CFStringTokenizer *tok = (struct __CFStringTokenizer *)cf;
	if (tok->brk != NULL) {
		ubrk_close(tok->brk);
		tok->brk = NULL;
	}
	if (tok->chars != NULL) {
		free(tok->chars);
		tok->chars = NULL;
	}
	if (tok->string != NULL) {
		CFRelease(tok->string);
		tok->string = NULL;
	}
	if (tok->locale != NULL) {
		CFRelease(tok->locale);
		tok->locale = NULL;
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

static Boolean
__CFTokSpanHasWordChar(const UChar *chars, CFIndex start, CFIndex end)
{
	CFIndex k = start;
	while (k < end) {
		UChar32 cp = 0;
		U16_NEXT(chars, k, end, cp);
		if (u_isalpha(cp) || u_isdigit(cp))
			return true;
	}
	return false;
}

static CFOptionFlags
__CFTokClassifySpan(const UChar *chars, CFIndex start, CFIndex end)
{
	CFOptionFlags flags = __kCFStringTokenizerTokenNormal;
	Boolean hasDigit = false;
	Boolean hasNonLetter = false;
	Boolean hasCJ = false;
	CFIndex k = start;
	while (k < end) {
		UChar32 cp = 0;
		U16_NEXT(chars, k, end, cp);
		if (u_isdigit(cp))
			hasDigit = true;
		if (!u_isalpha(cp))
			hasNonLetter = true;
		UErrorCode se = U_ZERO_ERROR;
		UScriptCode sc = uscript_getScript(cp, &se);
		if (U_SUCCESS(se) &&
		    (sc == USCRIPT_HIRAGANA || sc == USCRIPT_KATAKANA || sc == USCRIPT_HAN))
			hasCJ = true;
	}
	if (hasDigit)
		flags |= __kCFStringTokenizerTokenHasHasNumbersMask;
	if (hasNonLetter)
		flags |= __kCFStringTokenizerTokenHasNonLettersMask;
	if (hasCJ)
		flags |= __kCFStringTokenizerTokenIsCJWordMask;
	return flags;
}

static void
__CFStringTokenizerSetupString(struct __CFStringTokenizer *tok, CFStringRef string, CFRange range)
{
	if (tok->chars != NULL) {
		free(tok->chars);
		tok->chars = NULL;
	}
	if (tok->string != NULL) {
		CFRelease(tok->string);
		tok->string = NULL;
	}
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
		size_t allocCount = (size_t)(range.length > 0 ? range.length : 1);
		tok->chars = (UChar *)malloc(allocCount * sizeof(UChar));
		if (tok->chars != NULL && range.length > 0)
			CFStringGetCharacters(string, range, (UniChar *)tok->chars);
	} else {
		tok->range = CFRangeMake(0, 0);
	}
	if (tok->brk != NULL) {
		UErrorCode uerr = U_ZERO_ERROR;
		if (tok->chars != NULL && tok->range.length > 0) {
			ubrk_setText(tok->brk, tok->chars, (int32_t)tok->range.length, &uerr);
			ubrk_first(tok->brk);
		} else {
			static const UChar emptyChar = 0;
			ubrk_setText(tok->brk, &emptyChar, 0, &uerr);
			ubrk_first(tok->brk);
		}
	}
	tok->pos = 0;
	tok->currentToken = CFRangeMake(kCFNotFound, 0);
	tok->currentTokenType = __kCFStringTokenizerTokenNone;
}

CFStringRef
CFStringTokenizerCopyBestStringLanguage(CFStringRef string, CFRange range)
{
	if (string == NULL || range.location < 0 || range.length <= 0)
		return NULL;
	CFIndex len = CFStringGetLength(string);
	if (range.location + range.length > len)
		return NULL;

	CFIndex sampleLen = range.length > 512 ? 512 : range.length;
	UChar stackBuf[512];
	CFStringGetCharacters(string, CFRangeMake(range.location, sampleLen), (UniChar *)stackBuf);

	int latin = 0, kana = 0, han = 0, hangul = 0, cyrillic = 0;
	int greek = 0, arabic = 0, hebrew = 0, thai = 0, devanagari = 0;
	int deHint = 0, frHint = 0, esHint = 0, ptHint = 0;

	CFIndex i = 0;
	while (i < sampleLen) {
		UChar32 cp = 0;
		U16_NEXT(stackBuf, i, sampleLen, cp);
		UErrorCode uerr = U_ZERO_ERROR;
		UScriptCode sc = uscript_getScript(cp, &uerr);
		if (U_FAILURE(uerr))
			continue;
		switch (sc) {
		case USCRIPT_HIRAGANA:
		case USCRIPT_KATAKANA:
			kana++;
			break;
		case USCRIPT_HAN:
			han++;
			break;
		case USCRIPT_HANGUL:
			hangul++;
			break;
		case USCRIPT_CYRILLIC:
			cyrillic++;
			break;
		case USCRIPT_GREEK:
			greek++;
			break;
		case USCRIPT_ARABIC:
			arabic++;
			break;
		case USCRIPT_HEBREW:
			hebrew++;
			break;
		case USCRIPT_THAI:
			thai++;
			break;
		case USCRIPT_DEVANAGARI:
			devanagari++;
			break;
		case USCRIPT_LATIN:
			latin++;
			if (cp == 0x00DF || cp == 0x00E4 || cp == 0x00F6 || cp == 0x00FC ||
			    cp == 0x00C4 || cp == 0x00D6 || cp == 0x00DC)
				deHint++;
			if (cp == 0x0153 || cp == 0x00E7 || cp == 0x00E8 || cp == 0x00EA || cp == 0x00E0)
				frHint++;
			if (cp == 0x00F1 || cp == 0x00BF || cp == 0x00A1)
				esHint++;
			if (cp == 0x00E3 || cp == 0x00F5)
				ptHint++;
			break;
		default:
			break;
		}
	}

	if (kana > 0)
		return CFStringCreateWithCString(kCFAllocatorDefault, "ja", kCFStringEncodingUTF8);
	if (hangul > 0)
		return CFStringCreateWithCString(kCFAllocatorDefault, "ko", kCFStringEncodingUTF8);
	if (han > 0 && han >= latin)
		return CFStringCreateWithCString(kCFAllocatorDefault, "zh-Hans", kCFStringEncodingUTF8);

	struct { int count; const char *lang; } buckets[] = {
		{ cyrillic, "ru" },
		{ greek, "el" },
		{ arabic, "ar" },
		{ hebrew, "he" },
		{ thai, "th" },
		{ devanagari, "hi" },
	};
	int bestCount = latin;
	const char *bestLang = NULL;
	if (latin > 0) {
		bestLang = "en";
		if (deHint > 0 && deHint >= frHint && deHint >= esHint && deHint >= ptHint)
			bestLang = "de";
		else if (frHint > 0 && frHint >= esHint && frHint >= ptHint)
			bestLang = "fr";
		else if (esHint > 0 && esHint >= ptHint)
			bestLang = "es";
		else if (ptHint > 0)
			bestLang = "pt";
	}
	for (size_t b = 0; b < sizeof(buckets) / sizeof(buckets[0]); b++) {
		if (buckets[b].count > bestCount) {
			bestCount = buckets[b].count;
			bestLang = buckets[b].lang;
		}
	}
	if (bestLang == NULL)
		return NULL;
	return CFStringCreateWithCString(kCFAllocatorDefault, bestLang, kCFStringEncodingUTF8);
}

CFStringTokenizerRef
CFStringTokenizerCreate(CFAllocatorRef alloc, CFStringRef string, CFRange range,
    CFOptionFlags options, CFLocaleRef locale)
{
	CFTypeID typeID = CFStringTokenizerGetTypeID();
	CFIndex extra = (CFIndex)(sizeof(struct __CFStringTokenizer) - sizeof(CFRuntimeBase));
	struct __CFStringTokenizer *tok = (struct __CFStringTokenizer *)_CFRuntimeCreateInstance(
	    alloc ? alloc : kCFAllocatorDefault, typeID, extra, NULL);
	if (tok == NULL)
		return NULL;
	memset(&tok->string, 0, (size_t)extra);
	tok->options = options;
	tok->locale = locale ? (CFLocaleRef)CFRetain(locale) : CFLocaleCopyCurrent();
	if (tok->locale != NULL) {
		CFStringRef locID = CFLocaleGetIdentifier(tok->locale);
		if (locID != NULL)
			CFStringGetCString(locID, tok->localeID, (CFIndex)sizeof(tok->localeID), kCFStringEncodingUTF8);
	}

	CFOptionFlags unit = options & 0xFF;
	if (unit != __kCFStringTokenizerUnitParagraph) {
		UBreakIteratorType brkType = UBRK_WORD;
		if (unit == __kCFStringTokenizerUnitSentence)
			brkType = UBRK_SENTENCE;
		else if (unit == __kCFStringTokenizerUnitLineBreak)
			brkType = UBRK_LINE;
		UErrorCode uerr = U_ZERO_ERROR;
		tok->brk = ubrk_open(brkType, tok->localeID[0] ? tok->localeID : "", NULL, 0, &uerr);
		if (U_FAILURE(uerr) || tok->brk == NULL) {
			uerr = U_ZERO_ERROR;
			tok->brk = ubrk_open(brkType, "", NULL, 0, &uerr);
			if (U_FAILURE(uerr))
				tok->brk = NULL;
		}
	}

	__CFStringTokenizerSetupString(tok, string, range);
	return tok;
}

void
CFStringTokenizerSetString(CFStringTokenizerRef tokenizer, CFStringRef string, CFRange range)
{
	if (tokenizer == NULL)
		return;
	__CFStringTokenizerSetupString(tokenizer, string, range);
}

CFOptionFlags
CFStringTokenizerAdvanceToNextToken(CFStringTokenizerRef tokenizer)
{
	if (tokenizer == NULL || tokenizer->string == NULL || tokenizer->chars == NULL)
		return __kCFStringTokenizerTokenNone;

	CFIndex len = tokenizer->range.length;
	CFIndex i = tokenizer->pos;
	if (i >= len) {
		tokenizer->currentToken = CFRangeMake(kCFNotFound, 0);
		tokenizer->currentTokenType = __kCFStringTokenizerTokenNone;
		return __kCFStringTokenizerTokenNone;
	}

	CFOptionFlags unit = tokenizer->options & 0xFF;

	if (unit == __kCFStringTokenizerUnitParagraph) {
		CFIndex start = i;
		while (i < len) {
			UniChar c = (UniChar)tokenizer->chars[i++];
			if (c == '\r') {
				if (i < len && tokenizer->chars[i] == '\n')
					i++;
				break;
			}
			if (c == '\n' || c == 0x2028 || c == 0x2029 || c == 0x0085)
				break;
		}
		tokenizer->pos = i;
		tokenizer->currentToken = CFRangeMake(tokenizer->range.location + start, i - start);
		tokenizer->currentTokenType = __CFTokClassifySpan(tokenizer->chars, start, i);
		return tokenizer->currentTokenType;
	}

	if (tokenizer->brk != NULL) {
		int32_t cur = ubrk_current(tokenizer->brk);
		if (cur != (int32_t)i) {
			if (i == 0)
				cur = ubrk_first(tokenizer->brk);
			else {
				cur = ubrk_following(tokenizer->brk, (int32_t)(i - 1));
				if (cur == UBRK_DONE)
					cur = (int32_t)len;
			}
		}
		int32_t prev = cur;
		int32_t next;
		while ((next = ubrk_next(tokenizer->brk)) != UBRK_DONE) {
			if (unit == __kCFStringTokenizerUnitWord) {
				int32_t status = ubrk_getRuleStatus(tokenizer->brk);
				if (status < UBRK_WORD_NUMBER && !__CFTokSpanHasWordChar(tokenizer->chars, prev, next)) {
					prev = next;
					continue;
				}
			}
			tokenizer->pos = (CFIndex)next;
			tokenizer->currentToken = CFRangeMake(tokenizer->range.location + prev, (CFIndex)(next - prev));
			tokenizer->currentTokenType = __CFTokClassifySpan(tokenizer->chars, prev, next);
			return tokenizer->currentTokenType;
		}
		tokenizer->pos = len;
		tokenizer->currentToken = CFRangeMake(kCFNotFound, 0);
		tokenizer->currentTokenType = __kCFStringTokenizerTokenNone;
		return __kCFStringTokenizerTokenNone;
	}

	/* Fallback path when ICU UBreakIterator could not be opened */
	if (unit == __kCFStringTokenizerUnitLineBreak) {
		CFIndex start = i;
		while (i < len) {
			UniChar c = (UniChar)tokenizer->chars[i++];
			if (c == '\r') {
				if (i < len && tokenizer->chars[i] == '\n')
					i++;
				break;
			}
			if (c == '\n' || c == 0x2028 || c == 0x2029)
				break;
		}
		tokenizer->pos = i;
		tokenizer->currentToken = CFRangeMake(tokenizer->range.location + start, i - start);
		tokenizer->currentTokenType = __CFTokClassifySpan(tokenizer->chars, start, i);
		return tokenizer->currentTokenType;
	}

	if (unit == __kCFStringTokenizerUnitSentence) {
		CFIndex start = i;
		while (i < len) {
			UniChar c = (UniChar)tokenizer->chars[i++];
			if (c == '.' || c == '!' || c == '?' || c == '\n' || c == '\r') {
				while (i < len && __CFTokIsSpace((UniChar)tokenizer->chars[i]))
					i++;
				break;
			}
		}
		tokenizer->pos = i;
		tokenizer->currentToken = CFRangeMake(tokenizer->range.location + start, i - start);
		tokenizer->currentTokenType = __CFTokClassifySpan(tokenizer->chars, start, i);
		return tokenizer->currentTokenType;
	}

	if (unit == __kCFStringTokenizerUnitWordBoundary) {
		CFIndex start = i;
		UniChar first = (UniChar)tokenizer->chars[i];
		if (__CFTokIsCJK(first)) {
			i++;
		} else if (__CFTokIsWordChar(first)) {
			i++;
			while (i < len) {
				UniChar c = (UniChar)tokenizer->chars[i];
				if (__CFTokIsCJK(c) || !__CFTokIsWordChar(c))
					break;
				i++;
			}
		} else {
			i++;
			while (i < len) {
				UniChar c = (UniChar)tokenizer->chars[i];
				if (__CFTokIsWordChar(c))
					break;
				i++;
			}
		}
		tokenizer->pos = i;
		tokenizer->currentToken = CFRangeMake(tokenizer->range.location + start, i - start);
		tokenizer->currentTokenType = __CFTokClassifySpan(tokenizer->chars, start, i);
		return tokenizer->currentTokenType;
	}

	while (i < len && !__CFTokIsWordChar((UniChar)tokenizer->chars[i]))
		i++;
	if (i >= len) {
		tokenizer->pos = len;
		tokenizer->currentToken = CFRangeMake(kCFNotFound, 0);
		tokenizer->currentTokenType = __kCFStringTokenizerTokenNone;
		return __kCFStringTokenizerTokenNone;
	}

	CFIndex start = i;
	UniChar first = (UniChar)tokenizer->chars[i];
	if (__CFTokIsCJK(first)) {
		i++;
	} else {
		i++;
		while (i < len) {
			UniChar c = (UniChar)tokenizer->chars[i];
			if (__CFTokIsCJK(c))
				break;
			if (__CFTokIsWordChar(c)) {
				i++;
			} else if ((c == '\'' || c == 0x2019) && (i + 1) < len &&
			    __CFTokIsWordChar((UniChar)tokenizer->chars[i + 1])) {
				i++;
			} else {
				break;
			}
		}
	}
	tokenizer->pos = i;
	tokenizer->currentToken = CFRangeMake(tokenizer->range.location + start, i - start);
	tokenizer->currentTokenType = __CFTokClassifySpan(tokenizer->chars, start, i);
	return tokenizer->currentTokenType;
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
	if (tokenizer == NULL || tokenizer->string == NULL || tokenizer->chars == NULL)
		return __kCFStringTokenizerTokenNone;
	CFIndex end = tokenizer->range.location + tokenizer->range.length;
	if (index < tokenizer->range.location || index >= end) {
		tokenizer->currentToken = CFRangeMake(kCFNotFound, 0);
		tokenizer->currentTokenType = __kCFStringTokenizerTokenNone;
		return __kCFStringTokenizerTokenNone;
	}

	CFOptionFlags unit = tokenizer->options & 0xFF;
	if (unit != __kCFStringTokenizerUnitParagraph && tokenizer->brk != NULL) {
		int32_t localIdx = (int32_t)(index - tokenizer->range.location);
		int32_t tokEnd = ubrk_following(tokenizer->brk, localIdx);
		if (tokEnd == UBRK_DONE) {
			tokenizer->pos = tokenizer->range.length;
			tokenizer->currentToken = CFRangeMake(kCFNotFound, 0);
			tokenizer->currentTokenType = __kCFStringTokenizerTokenNone;
			return __kCFStringTokenizerTokenNone;
		}
		int32_t status = ubrk_getRuleStatus(tokenizer->brk);
		int32_t tokStart = ubrk_previous(tokenizer->brk);
		if (tokStart == UBRK_DONE)
			tokStart = 0;
		/* Reposition iterator at tokEnd so AdvanceToNextToken continues cleanly. */
		ubrk_following(tokenizer->brk, tokEnd - 1);
		if (unit == __kCFStringTokenizerUnitWord &&
		    status < UBRK_WORD_NUMBER && !__CFTokSpanHasWordChar(tokenizer->chars, tokStart, tokEnd)) {
			tokenizer->pos = (CFIndex)tokEnd;
			tokenizer->currentToken = CFRangeMake(kCFNotFound, 0);
			tokenizer->currentTokenType = __kCFStringTokenizerTokenNone;
			return __kCFStringTokenizerTokenNone;
		}
		tokenizer->pos = (CFIndex)tokEnd;
		tokenizer->currentToken = CFRangeMake(tokenizer->range.location + tokStart, (CFIndex)(tokEnd - tokStart));
		tokenizer->currentTokenType = __CFTokClassifySpan(tokenizer->chars, tokStart, tokEnd);
		return tokenizer->currentTokenType;
	}

	tokenizer->pos = 0;
	CFOptionFlags flags = __kCFStringTokenizerTokenNone;
	while ((flags = CFStringTokenizerAdvanceToNextToken(tokenizer)) != __kCFStringTokenizerTokenNone) {
		CFRange r = tokenizer->currentToken;
		if (index >= r.location && index < r.location + r.length)
			return flags;
		if (r.location > index)
			break;
	}
	tokenizer->currentToken = CFRangeMake(kCFNotFound, 0);
	tokenizer->currentTokenType = __kCFStringTokenizerTokenNone;
	return __kCFStringTokenizerTokenNone;
}

static pthread_mutex_t __CFTokTransLock = PTHREAD_MUTEX_INITIALIZER;
static UTransliterator *__CFTokLatinTrans = NULL;
static Boolean __CFTokLatinTransTried = false;

CFTypeRef
CFStringTokenizerCopyCurrentTokenAttribute(CFStringTokenizerRef tokenizer, CFOptionFlags attribute)
{
	if (tokenizer == NULL || tokenizer->string == NULL ||
	    tokenizer->currentToken.location == kCFNotFound ||
	    tokenizer->currentToken.length <= 0)
		return NULL;

	if (attribute == __kCFStringTokenizerAttributeLanguage) {
		if ((tokenizer->options & __kCFStringTokenizerAttributeLanguage) == 0)
			return NULL;
		return CFStringTokenizerCopyBestStringLanguage(tokenizer->string, tokenizer->currentToken);
	}

	if (attribute == __kCFStringTokenizerAttributeLatinTranscription) {
		if ((tokenizer->options & __kCFStringTokenizerAttributeLatinTranscription) == 0 ||
		    tokenizer->chars == NULL)
			return NULL;

		CFIndex start = tokenizer->currentToken.location - tokenizer->range.location;
		CFIndex len = tokenizer->currentToken.length;
		if (start < 0 || start + len > tokenizer->range.length)
			return NULL;

		Boolean hasNonLatin = false;
		CFIndex k = start;
		while (k < start + len) {
			UChar32 cp = 0;
			U16_NEXT(tokenizer->chars, k, start + len, cp);
			UErrorCode se = U_ZERO_ERROR;
			UScriptCode sc = uscript_getScript(cp, &se);
			if (U_SUCCESS(se) && sc != USCRIPT_LATIN && sc != USCRIPT_COMMON && sc != USCRIPT_INHERITED) {
				hasNonLatin = true;
				break;
			}
		}
		if (!hasNonLatin)
			return NULL;

		pthread_mutex_lock(&__CFTokTransLock);
		if (!__CFTokLatinTransTried) {
			__CFTokLatinTransTried = true;
			static const UChar id[] = { 'A','n','y','-','L','a','t','i','n',0 };
			UErrorCode uerr = U_ZERO_ERROR;
			__CFTokLatinTrans = utrans_openU(id, 9, UTRANS_FORWARD, NULL, 0, NULL, &uerr);
			if (U_FAILURE(uerr))
				__CFTokLatinTrans = NULL;
		}
		if (__CFTokLatinTrans == NULL) {
			pthread_mutex_unlock(&__CFTokTransLock);
			return NULL;
		}
		int32_t cap = (int32_t)(len * 4 + 16);
		if (cap < 64)
			cap = 64;
		UChar *buf = (UChar *)malloc((size_t)cap * sizeof(UChar));
		CFStringRef result = NULL;
		if (buf != NULL) {
			memcpy(buf, tokenizer->chars + start, (size_t)len * sizeof(UChar));
			int32_t textLen = (int32_t)len;
			int32_t limit = (int32_t)len;
			UErrorCode uerr = U_ZERO_ERROR;
			utrans_transUChars(__CFTokLatinTrans, buf, &textLen, cap, 0, &limit, &uerr);
			if (uerr == U_BUFFER_OVERFLOW_ERROR && textLen > 0) {
				UChar *bigger = (UChar *)realloc(buf, (size_t)(textLen + 16) * sizeof(UChar));
				if (bigger != NULL) {
					buf = bigger;
					cap = textLen + 16;
					memcpy(buf, tokenizer->chars + start, (size_t)len * sizeof(UChar));
					textLen = (int32_t)len;
					limit = (int32_t)len;
					uerr = U_ZERO_ERROR;
					utrans_transUChars(__CFTokLatinTrans, buf, &textLen, cap, 0, &limit, &uerr);
				}
			}
			if (U_SUCCESS(uerr) && textLen > 0)
				result = CFStringCreateWithCharacters(kCFAllocatorDefault, (const UniChar *)buf, (CFIndex)textLen);
			free(buf);
		}
		pthread_mutex_unlock(&__CFTokTransLock);
		return result;
	}

	return NULL;
}

CFIndex
CFStringTokenizerGetCurrentSubTokens(CFStringTokenizerRef tokenizer, CFRange *ranges,
    CFIndex maxRangeLength, CFMutableArrayRef derivedSubTokens)
{
	if (tokenizer == NULL || tokenizer->string == NULL ||
	    tokenizer->currentToken.location == kCFNotFound ||
	    tokenizer->currentToken.length <= 0)
		return 0;

	if (ranges != NULL && maxRangeLength >= 1)
		ranges[0] = tokenizer->currentToken;

	if (derivedSubTokens != NULL) {
		CFStringRef sub = CFStringCreateWithSubstring(kCFAllocatorDefault,
		    tokenizer->string, tokenizer->currentToken);
		if (sub != NULL) {
			CFArrayAppendValue(derivedSubTokens, sub);
			CFRelease(sub);
		}
	}
	return 1;
}
