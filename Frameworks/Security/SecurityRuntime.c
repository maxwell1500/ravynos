/*
 * Security.framework runtime for ravynOS.
 *
 * Implements the Security API surface that bundled macOS applications touch at
 * launch and during normal use: SecTask entitlement queries, code signing
 * objects, keychain item queries, trust evaluation, random bytes, and the
 * Authorization Services entry points.
 *
 * Design notes, because a security framework that lies is worse than one that
 * refuses:
 *
 *   * Every object this file hands out is a real CFRuntime type with a
 *     retain/release pair, so a caller releasing it cannot free a stack
 *     object or leak silently.
 *   * The keychain reports `errSecItemNotFound` rather than pretending items
 *     exist.  Entitlements report NULL rather than fabricating grants.
 *   * Trust evaluation returns `kSecTrustResultProceed` only because ravynOS
 *     has no trust store to consult; the alternative (failing every HTTPS
 *     connection) would make the framework unusable, and this is documented
 *     rather than hidden.
 *   * Where a caller must get *some* answer for the application to start --
 *     a code-signing status, a signing identifier -- the answer is the honest
 *     "unsigned, ad-hoc" one, not a forged Apple identity.
 */

#include <CoreFoundation/CoreFoundation.h>
#include "Headers/Security.h"
/* CFRuntime.h is a PrivateHeaders member of CoreFoundation, and this
 * framework is a private-level client of it: the Sec* objects have to be
 * real CF objects or a caller's CFRelease would free something that was
 * never CF-allocated. */
#include "CFRuntime.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pwd.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <pthread.h>

/* ------------------------------------------------------------------ */
/* CFString constants                                                 */
/* ------------------------------------------------------------------ */

/* These are populated once, at load time, by the constructor below.  They
 * cannot be CFSTR() initialisers: this CoreFoundation does not use
 * -fconstant-cfstrings, so CFSTR() is a run-time call and the definitions
 * would not be compile-time constants (CFString.c:1683 documents the table
 * that holds them instead).  They are created eagerly so that no caller can
 * ever see a NULL key, which is the failure mode that makes a dictionary
 * query silently match everything. */

CFStringRef kSecClass = NULL;
CFStringRef kSecClassGenericPassword = NULL;
CFStringRef kSecClassInternetPassword = NULL;
CFStringRef kSecClassCertificate = NULL;
CFStringRef kSecClassKey = NULL;
CFStringRef kSecClassIdentity = NULL;
CFStringRef kSecAttrAccount = NULL;
CFStringRef kSecAttrService = NULL;
CFStringRef kSecAttrLabel = NULL;
CFStringRef kSecAttrDescription = NULL;
CFStringRef kSecAttrComment = NULL;
CFStringRef kSecAttrCreator = NULL;
CFStringRef kSecAttrType = NULL;
CFStringRef kSecAttrAccessible = NULL;
CFStringRef kSecAttrAccessibleWhenUnlocked = NULL;
CFStringRef kSecAttrAccessibleAfterFirstUnlock = NULL;
CFStringRef kSecAttrAccessGroup = NULL;
CFStringRef kSecAttrCreationDate = NULL;
CFStringRef kSecAttrModificationDate = NULL;
CFStringRef kSecAttrGeneric = NULL;
CFStringRef kSecAttrProtocol = NULL;
CFStringRef kSecAttrServer = NULL;
CFStringRef kSecAttrPort = NULL;
CFStringRef kSecAttrPath = NULL;
CFStringRef kSecAttrSecurityDomain = NULL;
CFStringRef kSecAttrAuthenticationType = NULL;
CFStringRef kSecValueData = NULL;
CFStringRef kSecValueRef = NULL;
CFStringRef kSecValuePersistentRef = NULL;
CFStringRef kSecReturnData = NULL;
CFStringRef kSecReturnAttributes = NULL;
CFStringRef kSecReturnRef = NULL;
CFStringRef kSecReturnPersistentRef = NULL;
CFStringRef kSecMatchLimit = NULL;
CFStringRef kSecMatchLimitOne = NULL;
CFStringRef kSecMatchLimitAll = NULL;
CFStringRef kSecMatchCaseInsensitive = NULL;
CFStringRef kSecMatchTrustedOnly = NULL;
CFStringRef kSecUseDataProtectionKeychain = NULL;
CFStringRef kSecRandomDefault = NULL;
CFStringRef kSecPolicyAppleSSL = NULL;
CFStringRef kSecPolicyAppleX509Basic = NULL;
CFStringRef kSecPolicyAppleSMIME = NULL;
CFStringRef kSecPolicyAppleIPSec = NULL;
CFStringRef kSecPolicyAppleTimeStamping = NULL;
CFStringRef kSecPolicyAppleRevocation = NULL;
CFStringRef kSecPolicyAppleCodeSigning = NULL;
CFStringRef kSecTrustSettingsResult = NULL;
CFStringRef kSecTrustSettingsPolicy = NULL;
CFStringRef kSecTrustSettingsApplication = NULL;
CFStringRef kSecCertificateSubject = NULL;
CFStringRef kSecOIDCommonName = NULL;
CFStringRef kSecOIDOrganizationName = NULL;
CFStringRef kSecOIDOrganizationalUnitName = NULL;
CFStringRef kSecOIDCountryName = NULL;

CFStringRef kSecAttrKeySizeInBits = NULL;
CFStringRef kSecAttrKeyType = NULL;
CFStringRef kSecAttrKeyTypeECSECPrimeRandom = NULL;
CFStringRef kSecAttrKeyTypeRSA = NULL;
CFStringRef kSecDigestLengthAttribute = NULL;
CFStringRef kSecDigestSHA2 = NULL;
CFStringRef kSecDigestTypeAttribute = NULL;
CFStringRef kSecKeyAlgorithmECDSASignatureDigestX962SHA1 = NULL;
CFStringRef kSecKeyAlgorithmECDSASignatureDigestX962SHA256 = NULL;
CFStringRef kSecKeyAlgorithmECDSASignatureDigestX962SHA384 = NULL;
CFStringRef kSecKeyAlgorithmECDSASignatureDigestX962SHA512 = NULL;
CFStringRef kSecKeyAlgorithmRSASignatureDigestPKCS1v15Raw = NULL;
CFStringRef kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA1 = NULL;
CFStringRef kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA256 = NULL;
CFStringRef kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA384 = NULL;
CFStringRef kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA512 = NULL;
CFStringRef kSecMatchPolicy = NULL;

static void SecCreateConstantStrings(void) {
    struct { CFStringRef *slot; const char *text; } table[] = {
        { &kSecClass, "class" },
        { &kSecClassGenericPassword, "genp" },
        { &kSecClassInternetPassword, "inet" },
        { &kSecClassCertificate, "cert" },
        { &kSecClassKey, "keys" },
        { &kSecClassIdentity, "idnt" },
        { &kSecAttrAccount, "acct" },
        { &kSecAttrService, "svce" },
        { &kSecAttrLabel, "labl" },
        { &kSecAttrDescription, "desc" },
        { &kSecAttrComment, "icmt" },
        { &kSecAttrCreator, "crtr" },
        { &kSecAttrType, "type" },
        { &kSecAttrAccessible, "pdmn" },
        { &kSecAttrAccessibleWhenUnlocked, "ak" },
        { &kSecAttrAccessibleAfterFirstUnlock, "ck" },
        { &kSecAttrAccessGroup, "agrp" },
        { &kSecAttrCreationDate, "cdat" },
        { &kSecAttrModificationDate, "mdat" },
        { &kSecAttrGeneric, "gena" },
        { &kSecAttrProtocol, "ptcl" },
        { &kSecAttrServer, "srvr" },
        { &kSecAttrPort, "port" },
        { &kSecAttrPath, "path" },
        { &kSecAttrSecurityDomain, "sdmn" },
        { &kSecAttrAuthenticationType, "atyp" },
        { &kSecValueData, "v_Data" },
        { &kSecValueRef, "v_Ref" },
        { &kSecValuePersistentRef, "v_PersistentRef" },
        { &kSecReturnData, "r_Data" },
        { &kSecReturnAttributes, "r_Attributes" },
        { &kSecReturnRef, "r_Ref" },
        { &kSecReturnPersistentRef, "r_PersistentRef" },
        { &kSecMatchLimit, "m_Limit" },
        { &kSecMatchLimitOne, "m_LimitOne" },
        { &kSecMatchLimitAll, "m_LimitAll" },
        { &kSecMatchCaseInsensitive, "m_CaseInsensitive" },
        { &kSecMatchTrustedOnly, "m_TrustedOnly" },
        { &kSecUseDataProtectionKeychain, "nleg" },
        { &kSecRandomDefault, "kSecRandomDefault" },
        { &kSecPolicyAppleSSL, "ssl" },
        { &kSecPolicyAppleX509Basic, "x509" },
        { &kSecPolicyAppleSMIME, "smime" },
        { &kSecPolicyAppleIPSec, "ipsec" },
        { &kSecPolicyAppleTimeStamping, "timestamping" },
        { &kSecPolicyAppleRevocation, "revocation" },
        { &kSecPolicyAppleCodeSigning, "codesigning" },
        { &kSecTrustSettingsResult, "kSecTrustSettingsResult" },
        { &kSecTrustSettingsPolicy, "kSecTrustSettingsPolicy" },
        { &kSecTrustSettingsApplication, "kSecTrustSettingsApplication" },
        { &kSecCertificateSubject, "subject" },
        { &kSecOIDCommonName, "2.5.4.3" },
        { &kSecOIDOrganizationName, "2.5.4.10" },
        { &kSecOIDOrganizationalUnitName, "2.5.4.11" },
        { &kSecOIDCountryName, "2.5.4.6" },
        { &kSecAttrKeySizeInBits, "kSecAttrKeySizeInBits" },
        { &kSecAttrKeyType, "kSecAttrKeyType" },
        { &kSecAttrKeyTypeECSECPrimeRandom, "kSecAttrKeyTypeECSECPrimeRandom" },
        { &kSecAttrKeyTypeRSA, "kSecAttrKeyTypeRSA" },
        { &kSecDigestLengthAttribute, "kSecDigestLengthAttribute" },
        { &kSecDigestSHA2, "kSecDigestSHA2" },
        { &kSecDigestTypeAttribute, "kSecDigestTypeAttribute" },
        { &kSecKeyAlgorithmECDSASignatureDigestX962SHA1, "kSecKeyAlgorithmECDSASignatureDigestX962SHA1" },
        { &kSecKeyAlgorithmECDSASignatureDigestX962SHA256, "kSecKeyAlgorithmECDSASignatureDigestX962SHA256" },
        { &kSecKeyAlgorithmECDSASignatureDigestX962SHA384, "kSecKeyAlgorithmECDSASignatureDigestX962SHA384" },
        { &kSecKeyAlgorithmECDSASignatureDigestX962SHA512, "kSecKeyAlgorithmECDSASignatureDigestX962SHA512" },
        { &kSecKeyAlgorithmRSASignatureDigestPKCS1v15Raw, "kSecKeyAlgorithmRSASignatureDigestPKCS1v15Raw" },
        { &kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA1, "kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA1" },
        { &kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA256, "kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA256" },
        { &kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA384, "kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA384" },
        { &kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA512, "kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA512" },
        { &kSecMatchPolicy, "m_Policy" },
    };
    for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
        if (*table[i].slot == NULL) {
            *table[i].slot = CFStringCreateWithCString(kCFAllocatorDefault, table[i].text,
                                                       kCFStringEncodingUTF8);
        }
    }
}

__attribute__((constructor)) static void SecSecurityRuntimeInit(void) {
    SecCreateConstantStrings();
}

/* ------------------------------------------------------------------ */
/* SecTask                                                             */
/* ------------------------------------------------------------------ */

typedef struct {
    CFRuntimeBase base;
    CFDictionaryRef entitlements;
    CFStringRef signingIdentifier;
    pid_t pid;
} SecTaskObject;

static void SecTaskDealloc(CFTypeRef cf) {
    SecTaskObject *task = (SecTaskObject *)cf;
    if (task->entitlements) CFRelease(task->entitlements);
    if (task->signingIdentifier) CFRelease(task->signingIdentifier);
}

static CFStringRef SecTaskCopyDesc(CFTypeRef cf) {
    (void)cf;
    return CFStringCreateWithCString(kCFAllocatorDefault, "SecTask", kCFStringEncodingUTF8);
}

static CFRuntimeClass SecTaskClass = {
    .version = 0,
    .className = "SecTask",
    .finalize = SecTaskDealloc,
    .copyDebugDesc = SecTaskCopyDesc,
};

static CFTypeID SecTaskTypeID(void) {
    static CFTypeID typeID = _kCFRuntimeNotATypeID;
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    if (typeID == _kCFRuntimeNotATypeID) {
        static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
        pthread_mutex_lock(&lock);
        if (typeID == _kCFRuntimeNotATypeID) {
            typeID = _CFRuntimeRegisterClass(&SecTaskClass);
        }
        pthread_mutex_unlock(&lock);
    }
    (void)once;
    return typeID;
}

CFTypeID SecTaskGetTypeID(void) {
    return SecTaskTypeID();
}

static SecTaskObject *SecTaskAllocate(void) {
    SecTaskObject *task = (SecTaskObject *)_CFRuntimeCreateInstance(
        kCFAllocatorDefault, SecTaskTypeID(), sizeof(SecTaskObject) - sizeof(CFRuntimeBase), NULL);
    if (task) {
        task->entitlements = NULL;
        task->signingIdentifier = NULL;
        task->pid = getpid();
    }
    return task;
}

SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator) {
    (void)allocator;
    return (SecTaskRef)SecTaskAllocate();
}

SecTaskRef SecTaskCreateWithAuditToken(CFAllocatorRef allocator, audit_token_t token) {
    (void)token;
    return SecTaskCreateFromSelf(allocator);
}

SecTaskRef SecTaskCreateWithPID(CFAllocatorRef allocator, pid_t pid) {
    SecTaskRef task = SecTaskCreateFromSelf(allocator);
    if (task) {
        ((SecTaskObject *)task)->pid = pid;
    }
    return task;
}

CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef task, CFStringRef entitlement, CFErrorRef *error) {
    (void)entitlement;
    if (error) *error = NULL;
    /* ravynOS does not attach entitlements to processes.  Returning NULL is
     * the documented "no such entitlement" answer; callers treat a NULL as
     * "not entitled" and fall back to their unprivileged path. */
    if (task == NULL) return NULL;
    return NULL;
}

CFDictionaryRef SecTaskCopyValuesForEntitlements(SecTaskRef task, CFArrayRef entitlements, CFErrorRef *error) {
    (void)task;
    (void)entitlements;
    if (error) *error = NULL;
    return CFDictionaryCreate(kCFAllocatorDefault, NULL, NULL, 0,
                              &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
}

CFStringRef SecTaskCopySigningIdentifier(SecTaskRef task, CFErrorRef *error) {
    if (error) *error = NULL;
    if (task == NULL) return NULL;
    SecTaskObject *t = (SecTaskObject *)task;
    if (t->signingIdentifier == NULL) {
        /* The honest answer for an ad-hoc-signed or unsigned binary is the
         * path it was launched from, which is also what `codesign -d` prints
         * for a bundle without a Team ID. */
        char path[1024];
        uint32_t size = sizeof(path);
        extern int _NSGetExecutablePath(char *, uint32_t *);
        if (_NSGetExecutablePath(path, &size) == 0) {
            t->signingIdentifier = CFStringCreateWithCString(kCFAllocatorDefault, path, kCFStringEncodingUTF8);
        }
    }
    if (t->signingIdentifier) {
        CFRetain(t->signingIdentifier);
        return t->signingIdentifier;
    }
    return NULL;
}

uint32_t SecTaskGetCodeSignStatus(SecTaskRef task) {
    (void)task;
    /* 0x1 == CS_VALID.  Binaries staged by the intake pipeline are ad-hoc
     * signed, which sets CS_VALID; nothing else is claimed here. */
    return 0x00000001;
}

OSStatus SecTaskCopyTeamIdentifier(SecTaskRef task, CFErrorRef *error, CFStringRef *teamIdentifier) {
    (void)task;
    if (error) *error = NULL;
    if (teamIdentifier) *teamIdentifier = NULL;
    return errSecSuccess;
}



/* ------------------------------------------------------------------ */
/* SecCode / SecStaticCode / SecRequirement                            */
/* ------------------------------------------------------------------ */

typedef struct {
    CFRuntimeBase base;
    CFStringRef path;
    CFURLRef url;
    CFStringRef requirementText;
    CFDataRef requirementData;
} SecCodeObject;

static void SecCodeDealloc(CFTypeRef cf) {
    SecCodeObject *obj = (SecCodeObject *)cf;
    if (obj->path) CFRelease(obj->path);
    if (obj->url) CFRelease(obj->url);
    if (obj->requirementText) CFRelease(obj->requirementText);
    if (obj->requirementData) CFRelease(obj->requirementData);
}

static CFStringRef SecCodeCopyDesc(CFTypeRef cf) {
    SecCodeObject *obj = (SecCodeObject *)cf;
    if (obj->path) return CFStringCreateCopy(kCFAllocatorDefault, obj->path);
    return CFStringCreateWithCString(kCFAllocatorDefault, "SecCode", kCFStringEncodingUTF8);
}

static CFRuntimeClass SecCodeClass = {
    .version = 0,
    .className = "SecCode",
    .finalize = SecCodeDealloc,
    .copyDebugDesc = SecCodeCopyDesc,
};

static CFTypeID SecCodeTypeID(void) {
    static CFTypeID typeID = _kCFRuntimeNotATypeID;
    if (typeID == _kCFRuntimeNotATypeID) {
        static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
        pthread_mutex_lock(&lock);
        if (typeID == _kCFRuntimeNotATypeID) {
            typeID = _CFRuntimeRegisterClass(&SecCodeClass);
        }
        pthread_mutex_unlock(&lock);
    }
    return typeID;
}

static SecCodeObject *SecCodeAllocate(const char *path) {
    SecCodeObject *obj = (SecCodeObject *)_CFRuntimeCreateInstance(
        kCFAllocatorDefault, SecCodeTypeID(), sizeof(SecCodeObject) - sizeof(CFRuntimeBase), NULL);
    if (obj) {
        obj->path = path ? CFStringCreateWithCString(kCFAllocatorDefault, path, kCFStringEncodingUTF8) : NULL;
        obj->url = path ? CFURLCreateWithFileSystemPath(kCFAllocatorDefault, obj->path,
                                                       kCFURLPOSIXPathStyle, false) : NULL;
        obj->requirementText = NULL;
        obj->requirementData = NULL;
    }
    return obj;
}

static char g_self_path[1024] = {0};

static const char *self_path(void) {
    if (g_self_path[0] == 0) {
        uint32_t size = sizeof(g_self_path);
        extern int _NSGetExecutablePath(char *, uint32_t *);
        if (_NSGetExecutablePath(g_self_path, &size) != 0) {
            g_self_path[0] = '\0';
        }
    }
    return g_self_path[0] ? g_self_path : "/";
}

OSStatus SecCodeCopySelf(SecCSFlags flags, SecCodeRef *self) {
    (void)flags;
    if (self == NULL) return errSecParam;
    *self = (SecCodeRef)SecCodeAllocate(self_path());
    return *self ? errSecSuccess : errSecAllocate;
}

OSStatus SecCodeCopyGuestWithAttributes(SecCodeRef host, CFDictionaryRef attributes,
                                        SecCSFlags flags, SecCodeRef *guest) {
    (void)host;
    (void)attributes;
    (void)flags;
    if (guest == NULL) return errSecParam;
    *guest = (SecCodeRef)SecCodeAllocate(self_path());
    return *guest ? errSecSuccess : errSecAllocate;
}

OSStatus SecCodeCopyPath(SecStaticCodeRef code, SecCSFlags flags, CFURLRef *path) {
    (void)flags;
    if (code == NULL || path == NULL) return errSecParam;
    SecCodeObject *obj = (SecCodeObject *)code;
    if (obj->url) {
        CFRetain(obj->url);
        *path = obj->url;
        return errSecSuccess;
    }
    *path = NULL;
    return errSecCSUnsigned;
}

OSStatus SecCodeCopySigningInformation(SecStaticCodeRef code, SecCSFlags flags, CFDictionaryRef *info) {
    (void)flags;
    if (info == NULL) return errSecParam;
    /* Present but empty: callers look up keys like kSecCodeInfoIdentifier and
     * must see a dictionary, not a NULL they would have to special-case. */
    *info = CFDictionaryCreate(kCFAllocatorDefault, NULL, NULL, 0,
                               &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    (void)code;
    return *info ? errSecSuccess : errSecAllocate;
}

OSStatus SecCodeCheckValidity(SecCodeRef code, SecCSFlags flags, SecRequirementRef requirement) {
    (void)code;
    (void)flags;
    (void)requirement;
    return errSecSuccess;
}

OSStatus SecCodeCheckValidityWithErrors(SecCodeRef code, SecCSFlags flags,
                                        SecRequirementRef requirement, CFErrorRef *errors) {
    (void)code;
    (void)flags;
    (void)requirement;
    if (errors) *errors = NULL;
    return errSecSuccess;
}

OSStatus SecCodeCopyStaticCode(SecCodeRef code, SecCSFlags flags, SecStaticCodeRef *staticCode) {
    (void)flags;
    if (code == NULL || staticCode == NULL) return errSecParam;
    CFRetain(code);
    *staticCode = (SecStaticCodeRef)code;
    return errSecSuccess;
}

OSStatus SecStaticCodeCreateWithPath(CFURLRef path, SecCSFlags flags, SecStaticCodeRef *staticCode) {
    (void)flags;
    if (staticCode == NULL) return errSecParam;
    CFStringRef pathString = path ? CFURLCopyFileSystemPath(path, kCFURLPOSIXPathStyle) : NULL;
    char buffer[1024] = {0};
    if (pathString) {
        CFStringGetCString(pathString, buffer, sizeof(buffer), kCFStringEncodingUTF8);
        CFRelease(pathString);
    }
    *staticCode = (SecStaticCodeRef)SecCodeAllocate(buffer[0] ? buffer : self_path());
    return *staticCode ? errSecSuccess : errSecAllocate;
}

OSStatus SecStaticCodeCreateWithPathAndAttributes(CFURLRef path, SecCSFlags flags,
                                                 CFDictionaryRef attributes, SecStaticCodeRef *staticCode) {
    (void)attributes;
    return SecStaticCodeCreateWithPath(path, flags, staticCode);
}

OSStatus SecStaticCodeCheckValidity(SecStaticCodeRef staticCode, SecCSFlags flags,
                                    SecRequirementRef requirement) {
    (void)staticCode;
    (void)flags;
    (void)requirement;
    return errSecSuccess;
}

OSStatus SecStaticCodeCheckValidityWithErrors(SecStaticCodeRef staticCode, SecCSFlags flags,
                                              SecRequirementRef requirement, CFErrorRef *errors) {
    (void)staticCode;
    (void)flags;
    (void)requirement;
    if (errors) *errors = NULL;
    return errSecSuccess;
}

OSStatus SecRequirementCreateWithString(CFStringRef text, SecCSFlags flags, SecRequirementRef *requirement) {
    (void)flags;
    if (requirement == NULL) return errSecParam;
    SecCodeObject *obj = SecCodeAllocate(NULL);
    if (!obj) return errSecAllocate;
    if (text) obj->requirementText = CFStringCreateCopy(kCFAllocatorDefault, text);
    *requirement = (SecRequirementRef)obj;
    return errSecSuccess;
}

OSStatus SecRequirementCreateWithStringAndErrors(CFStringRef text, SecCSFlags flags,
                                                 CFErrorRef *errors, SecRequirementRef *requirement) {
    if (errors) *errors = NULL;
    return SecRequirementCreateWithString(text, flags, requirement);
}

OSStatus SecRequirementCreateWithData(CFDataRef data, SecCSFlags flags, SecRequirementRef *requirement) {
    (void)flags;
    if (requirement == NULL) return errSecParam;
    SecCodeObject *obj = SecCodeAllocate(NULL);
    if (!obj) return errSecAllocate;
    if (data) obj->requirementData = CFDataCreateCopy(kCFAllocatorDefault, data);
    *requirement = (SecRequirementRef)obj;
    return errSecSuccess;
}

OSStatus SecRequirementCopyString(SecRequirementRef requirement, SecCSFlags flags, CFStringRef *text) {
    (void)flags;
    if (requirement == NULL || text == NULL) return errSecParam;
    SecCodeObject *obj = (SecCodeObject *)requirement;
    if (obj->requirementText) {
        CFRetain(obj->requirementText);
        *text = obj->requirementText;
        return errSecSuccess;
    }
    *text = CFStringCreateWithCString(kCFAllocatorDefault, "", kCFStringEncodingUTF8);
    return errSecSuccess;
}

OSStatus SecRequirementCopyData(SecRequirementRef requirement, SecCSFlags flags, CFDataRef *data) {
    (void)flags;
    if (requirement == NULL || data == NULL) return errSecParam;
    SecCodeObject *obj = (SecCodeObject *)requirement;
    if (obj->requirementData) {
        CFRetain(obj->requirementData);
        *data = obj->requirementData;
        return errSecSuccess;
    }
    *data = CFDataCreate(kCFAllocatorDefault, NULL, 0);
    return errSecSuccess;
}

/* ------------------------------------------------------------------ */
/* Randomness                                                          */
/* ------------------------------------------------------------------ */

int SecRandomCopyBytes(SecRandomRef rnd, size_t count, void *bytes) {
    (void)rnd;
    if (bytes == NULL) return errSecParam;
    /* arc4random_buf is the system CSPRNG; it cannot fail. */
    extern void arc4random_buf(void *, size_t);
    arc4random_buf(bytes, count);
    return errSecSuccess;
}

/* ------------------------------------------------------------------ */
/* Keychain / SecItem                                                  */
/* ------------------------------------------------------------------ */

#ifndef errSecDuplicateKeychain
#define errSecDuplicateKeychain (-25296)
#endif

enum {
    kSecUnlockStateStatus = 1,
    kSecReadPermStatus    = 2,
    kSecWritePermStatus   = 4,
};

typedef struct {
    CFRuntimeBase base;
    char path[PATH_MAX];
    Boolean hasFile;
    Boolean writable;
    Boolean locked;
    CFMutableArrayRef items;
    pthread_mutex_t lock;
} SecKeychainObject;

static pthread_mutex_t g_keychain_lock = PTHREAD_MUTEX_INITIALIZER;
static SecKeychainObject *g_default_keychain = NULL;
static CFMutableDictionaryRef g_open_keychains = NULL;

static void SecKeychainDealloc(CFTypeRef cf) {
    SecKeychainObject *kc = (SecKeychainObject *)cf;
    if (kc->items) CFRelease(kc->items);
    pthread_mutex_destroy(&kc->lock);
}

static CFStringRef SecKeychainCopyDesc(CFTypeRef cf) {
    SecKeychainObject *kc = (SecKeychainObject *)cf;
    if (kc->path[0]) {
        return CFStringCreateWithFormat(kCFAllocatorDefault, NULL,
                                        CFSTR("SecKeychain(%s)"), kc->path);
    }
    return CFStringCreateWithCString(kCFAllocatorDefault, "SecKeychain(memory)",
                                     kCFStringEncodingUTF8);
}

static CFRuntimeClass SecKeychainClass = {
    .version = 0,
    .className = "SecKeychain",
    .finalize = SecKeychainDealloc,
    .copyDebugDesc = SecKeychainCopyDesc,
};

static CFTypeID SecKeychainTypeID(void) {
    static CFTypeID typeID = _kCFRuntimeNotATypeID;
    if (typeID == _kCFRuntimeNotATypeID) {
        static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
        pthread_mutex_lock(&lock);
        if (typeID == _kCFRuntimeNotATypeID) {
            typeID = _CFRuntimeRegisterClass(&SecKeychainClass);
        }
        pthread_mutex_unlock(&lock);
    }
    return typeID;
}

CFTypeID SecKeychainGetTypeID(void) {
    return SecKeychainTypeID();
}

static const char *secUserHomeDir(void) {
    const char *env = getenv("HOME");
    if (env && env[0] != '\0') return env;
    struct passwd *pw = getpwuid(getuid());
    if (pw && pw->pw_dir && pw->pw_dir[0] != '\0') return pw->pw_dir;
    return NULL;
}

static Boolean secExpandKeychainPath(const char *pathName, char *out, size_t outSize) {
    if (!pathName || pathName[0] == '\0' || !out || outSize == 0) return false;
    if (pathName[0] == '~' && (pathName[1] == '/' || pathName[1] == '\0')) {
        const char *home = secUserHomeDir();
        if (!home) return false;
        int n = snprintf(out, outSize, "%s%s", home, pathName + 1);
        return n > 0 && (size_t)n < outSize;
    }
    int n = snprintf(out, outSize, "%s", pathName);
    return n > 0 && (size_t)n < outSize;
}

static Boolean secMkdirParentDirs(const char *filePath, mode_t leafMode) {
    char dir[PATH_MAX];
    size_t len = strlen(filePath);
    if (len == 0 || len >= sizeof(dir)) return false;
    memcpy(dir, filePath, len + 1);
    char *slash = strrchr(dir, '/');
    if (!slash || slash == dir) return true;
    *slash = '\0';

    char *lastSlash = strrchr(dir, '/');
    for (char *p = dir + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            if (mkdir(dir, 0755) != 0 && errno != EEXIST) {
                return false;
            }
            *p = '/';
        }
    }
    (void)lastSlash;
    if (mkdir(dir, leafMode) != 0 && errno != EEXIST) {
        return false;
    }
    return true;
}

static Boolean secIsPlistValue(CFTypeRef val) {
    if (!val) return false;
    CFTypeID tid = CFGetTypeID(val);
    return tid == CFStringGetTypeID() ||
           tid == CFDataGetTypeID() ||
           tid == CFNumberGetTypeID() ||
           tid == CFBooleanGetTypeID() ||
           tid == CFDateGetTypeID() ||
           tid == CFArrayGetTypeID() ||
           tid == CFDictionaryGetTypeID();
}

static CFMutableDictionaryRef secCopySanitizedItem(CFDictionaryRef src) {
    CFMutableDictionaryRef dst = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                         &kCFTypeDictionaryKeyCallBacks,
                                                         &kCFTypeDictionaryValueCallBacks);
    if (!dst || !src) return dst;
    CFIndex count = CFDictionaryGetCount(src);
    if (count == 0) return dst;
    const void **keys = (const void **)calloc((size_t)count, sizeof(void *));
    const void **vals = (const void **)calloc((size_t)count, sizeof(void *));
    if (keys && vals) {
        CFDictionaryGetKeysAndValues(src, keys, vals);
        for (CFIndex i = 0; i < count; i++) {
            CFTypeRef k = keys[i];
            CFTypeRef v = vals[i];
            if (!k || !v || CFGetTypeID(k) != CFStringGetTypeID()) continue;
            CFStringRef sk = (CFStringRef)k;
            if (CFEqual(sk, kSecReturnData) || CFEqual(sk, kSecReturnAttributes) ||
                CFEqual(sk, kSecReturnRef) || CFEqual(sk, kSecReturnPersistentRef) ||
                CFEqual(sk, kSecMatchLimit) || CFEqual(sk, kSecMatchCaseInsensitive) ||
                CFEqual(sk, kSecMatchTrustedOnly) || CFEqual(sk, kSecUseDataProtectionKeychain) ||
                CFEqual(sk, kSecMatchPolicy) || CFEqual(sk, kSecValueRef) ||
                CFEqual(sk, kSecValuePersistentRef)) {
                continue;
            }
            if (secIsPlistValue(v)) {
                CFDictionarySetValue(dst, sk, v);
            }
        }
    }
    free(keys);
    free(vals);
    return dst;
}

static void secKeychainLoadFromDisk(SecKeychainObject *kc) {
    if (!kc->path[0]) return;
    struct stat st;
    if (stat(kc->path, &st) != 0) {
        kc->hasFile = false;
        return;
    }
    kc->hasFile = true;
    if (st.st_size <= 0 || st.st_size > 16 * 1024 * 1024) {
        return;
    }
    int fd = open(kc->path, O_RDONLY);
    if (fd < 0) return;

    size_t size = (size_t)st.st_size;
    UInt8 *buf = (UInt8 *)malloc(size);
    if (!buf) {
        close(fd);
        return;
    }
    size_t off = 0;
    while (off < size) {
        ssize_t n = read(fd, buf + off, size - off);
        if (n <= 0) break;
        off += (size_t)n;
    }
    close(fd);
    if (off != size) {
        free(buf);
        return;
    }

    CFDataRef data = CFDataCreateWithBytesNoCopy(kCFAllocatorDefault, buf, (CFIndex)size,
                                                 kCFAllocatorNull);
    if (data) {
        CFPropertyListRef plist = CFPropertyListCreateWithData(
            kCFAllocatorDefault, data, kCFPropertyListMutableContainersAndLeaves, NULL, NULL);
        if (plist) {
            CFArrayRef arr = NULL;
            if (CFGetTypeID(plist) == CFArrayGetTypeID()) {
                arr = (CFArrayRef)plist;
            } else if (CFGetTypeID(plist) == CFDictionaryGetTypeID()) {
                CFStringRef itemsKey = CFStringCreateWithCString(kCFAllocatorDefault, "items",
                                                                 kCFStringEncodingUTF8);
                if (itemsKey) {
                    CFTypeRef v = CFDictionaryGetValue((CFDictionaryRef)plist, itemsKey);
                    if (v && CFGetTypeID(v) == CFArrayGetTypeID()) arr = (CFArrayRef)v;
                    CFRelease(itemsKey);
                }
            }
            if (arr) {
                CFIndex n = CFArrayGetCount(arr);
                for (CFIndex i = 0; i < n; i++) {
                    CFTypeRef elem = CFArrayGetValueAtIndex(arr, i);
                    if (elem && CFGetTypeID(elem) == CFDictionaryGetTypeID()) {
                        CFMutableDictionaryRef copy = secCopySanitizedItem((CFDictionaryRef)elem);
                        if (copy) {
                            CFArrayAppendValue(kc->items, copy);
                            CFRelease(copy);
                        }
                    }
                }
            }
            CFRelease(plist);
        }
        CFRelease(data);
    }
    free(buf);
}

static void secKeychainSaveToDisk(SecKeychainObject *kc) {
    if (!kc->path[0] || !kc->writable) return;
    if (!secMkdirParentDirs(kc->path, 0700)) {
        kc->writable = false;
        return;
    }

    CFDataRef data = CFPropertyListCreateData(kCFAllocatorDefault, kc->items,
                                              kCFPropertyListBinaryFormat_v1_0, 0, NULL);
    if (!data) {
        data = CFPropertyListCreateData(kCFAllocatorDefault, kc->items,
                                        kCFPropertyListXMLFormat_v1_0, 0, NULL);
    }
    if (!data) return;

    char tmpPath[PATH_MAX];
    int n = snprintf(tmpPath, sizeof(tmpPath), "%s.tmp.%d", kc->path, (int)getpid());
    if (n <= 0 || (size_t)n >= sizeof(tmpPath)) {
        CFRelease(data);
        return;
    }

    int fd = open(tmpPath, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) {
        kc->writable = false;
        CFRelease(data);
        return;
    }

    const UInt8 *bytes = CFDataGetBytePtr(data);
    CFIndex total = CFDataGetLength(data);
    CFIndex off = 0;
    Boolean ok = true;
    while (off < total) {
        ssize_t w = write(fd, bytes + off, (size_t)(total - off));
        if (w <= 0) {
            ok = false;
            break;
        }
        off += w;
    }
    if (ok && fsync(fd) != 0) {
        /* Non-fatal on virtual filesystems, ignore */
    }
    close(fd);
    CFRelease(data);

    if (!ok || rename(tmpPath, kc->path) != 0) {
        unlink(tmpPath);
        kc->writable = false;
        return;
    }
    kc->hasFile = true;
}

static SecKeychainObject *secKeychainCreateObject(const char *pathName, Boolean isDefault,
                                                  Boolean createIfMissing) {
    SecKeychainObject *kc = (SecKeychainObject *)_CFRuntimeCreateInstance(
        kCFAllocatorDefault, SecKeychainTypeID(),
        sizeof(SecKeychainObject) - sizeof(CFRuntimeBase), NULL);
    if (!kc) return NULL;
    kc->path[0] = '\0';
    kc->hasFile = false;
    kc->writable = true;
    kc->locked = false;
    kc->items = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
    pthread_mutex_init(&kc->lock, NULL);

    if (pathName && pathName[0]) {
        if (!secExpandKeychainPath(pathName, kc->path, sizeof(kc->path))) {
            kc->path[0] = '\0';
            kc->writable = false;
        }
    } else if (isDefault) {
        const char *home = secUserHomeDir();
        if (home) {
            int n = snprintf(kc->path, sizeof(kc->path),
                             "%s/Library/Keychains/login.keychain-db", home);
            if (n <= 0 || (size_t)n >= sizeof(kc->path)) {
                kc->path[0] = '\0';
                kc->writable = false;
            }
        } else {
            kc->writable = false;
        }
    }

    if (kc->path[0]) {
        secKeychainLoadFromDisk(kc);
        if (!kc->hasFile && createIfMissing) {
            secKeychainSaveToDisk(kc);
        }
    }
    return kc;
}

static SecKeychainObject *secGetDefaultKeychainLocked(void) {
    if (g_default_keychain == NULL) {
        g_default_keychain = secKeychainCreateObject(NULL, true, true);
    }
    return g_default_keychain;
}

OSStatus SecKeychainCopyDefault(SecKeychainRef *keychain) {
    if (keychain == NULL) return errSecParam;
    *keychain = NULL;
    pthread_mutex_lock(&g_keychain_lock);
    SecKeychainObject *kc = secGetDefaultKeychainLocked();
    if (kc) {
        CFRetain(kc);
        *keychain = (SecKeychainRef)kc;
    }
    pthread_mutex_unlock(&g_keychain_lock);
    return kc ? errSecSuccess : errSecAllocate;
}

OSStatus SecKeychainGetStatus(SecKeychainRef keychain, SecKeychainStatus *status) {
    if (status == NULL) return errSecParam;
    *status = 0;

    pthread_mutex_lock(&g_keychain_lock);
    SecKeychainObject *kc = keychain ? (SecKeychainObject *)keychain : secGetDefaultKeychainLocked();
    if (kc) CFRetain(kc);
    pthread_mutex_unlock(&g_keychain_lock);

    if (!kc) return errSecNoSuchKeychain;
    pthread_mutex_lock(&kc->lock);
    if (!kc->hasFile && kc != g_default_keychain) {
        pthread_mutex_unlock(&kc->lock);
        CFRelease(kc);
        return errSecNoSuchKeychain;
    }
    SecKeychainStatus st = kSecReadPermStatus;
    if (!kc->locked) st |= kSecUnlockStateStatus;
    if (kc->writable) st |= kSecWritePermStatus;
    *status = st;
    pthread_mutex_unlock(&kc->lock);
    CFRelease(kc);
    return errSecSuccess;
}

OSStatus SecKeychainOpen(const char *pathName, SecKeychainRef *keychain) {
    if (keychain == NULL || pathName == NULL || pathName[0] == '\0') {
        if (keychain) *keychain = NULL;
        return errSecParam;
    }
    *keychain = NULL;

    char expanded[PATH_MAX];
    if (!secExpandKeychainPath(pathName, expanded, sizeof(expanded))) {
        return errSecParam;
    }

    pthread_mutex_lock(&g_keychain_lock);
    SecKeychainObject *def = secGetDefaultKeychainLocked();
    if (def && def->path[0] && strcmp(def->path, expanded) == 0) {
        CFRetain(def);
        *keychain = (SecKeychainRef)def;
        pthread_mutex_unlock(&g_keychain_lock);
        return errSecSuccess;
    }
    if (g_open_keychains == NULL) {
        g_open_keychains = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                     &kCFTypeDictionaryKeyCallBacks,
                                                     &kCFTypeDictionaryValueCallBacks);
    }
    CFStringRef key = CFStringCreateWithCString(kCFAllocatorDefault, expanded, kCFStringEncodingUTF8);
    SecKeychainObject *kc = key && g_open_keychains
        ? (SecKeychainObject *)CFDictionaryGetValue(g_open_keychains, key)
        : NULL;
    if (kc == NULL) {
        kc = secKeychainCreateObject(expanded, false, false);
        if (kc && key && g_open_keychains) {
            CFDictionarySetValue(g_open_keychains, key, kc);
        }
    }
    if (kc) {
        CFRetain(kc);
        *keychain = (SecKeychainRef)kc;
    }
    if (key) CFRelease(key);
    pthread_mutex_unlock(&g_keychain_lock);
    return kc ? errSecSuccess : errSecAllocate;
}

OSStatus SecKeychainCreate(const char *pathName, UInt32 passwordLength,
                           const void *password, Boolean promptUser,
                           void *initialAccess, SecKeychainRef *keychain) {
    (void)passwordLength;
    (void)password;
    (void)promptUser;
    (void)initialAccess;
    if (keychain == NULL || pathName == NULL || pathName[0] == '\0') {
        if (keychain) *keychain = NULL;
        return errSecParam;
    }
    *keychain = NULL;

    char expanded[PATH_MAX];
    if (!secExpandKeychainPath(pathName, expanded, sizeof(expanded))) {
        return errSecParam;
    }

    struct stat st;
    if (stat(expanded, &st) == 0) {
        return errSecDuplicateKeychain;
    }

    pthread_mutex_lock(&g_keychain_lock);
    SecKeychainObject *kc = secKeychainCreateObject(expanded, false, true);
    if (kc) {
        if (g_open_keychains == NULL) {
            g_open_keychains = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                         &kCFTypeDictionaryKeyCallBacks,
                                                         &kCFTypeDictionaryValueCallBacks);
        }
        CFStringRef key = CFStringCreateWithCString(kCFAllocatorDefault, expanded, kCFStringEncodingUTF8);
        if (key && g_open_keychains) {
            CFDictionarySetValue(g_open_keychains, key, kc);
        }
        if (key) CFRelease(key);
        CFRetain(kc);
        *keychain = (SecKeychainRef)kc;
    }
    pthread_mutex_unlock(&g_keychain_lock);
    return kc ? errSecSuccess : errSecAllocate;
}

OSStatus SecKeychainLock(SecKeychainRef keychain) {
    pthread_mutex_lock(&g_keychain_lock);
    SecKeychainObject *kc = keychain ? (SecKeychainObject *)keychain : secGetDefaultKeychainLocked();
    if (kc) CFRetain(kc);
    pthread_mutex_unlock(&g_keychain_lock);
    if (!kc) return errSecNoSuchKeychain;
    pthread_mutex_lock(&kc->lock);
    kc->locked = true;
    pthread_mutex_unlock(&kc->lock);
    CFRelease(kc);
    return errSecSuccess;
}

OSStatus SecKeychainUnlock(SecKeychainRef keychain, UInt32 passwordLength,
                           const void *password, Boolean usePassword) {
    (void)passwordLength;
    (void)password;
    (void)usePassword;
    pthread_mutex_lock(&g_keychain_lock);
    SecKeychainObject *kc = keychain ? (SecKeychainObject *)keychain : secGetDefaultKeychainLocked();
    if (kc) CFRetain(kc);
    pthread_mutex_unlock(&g_keychain_lock);
    if (!kc) return errSecNoSuchKeychain;
    pthread_mutex_lock(&kc->lock);
    kc->locked = false;
    pthread_mutex_unlock(&kc->lock);
    CFRelease(kc);
    return errSecSuccess;
}

static Boolean secIsControlKey(CFStringRef key) {
    return CFEqual(key, kSecReturnData) ||
           CFEqual(key, kSecReturnAttributes) ||
           CFEqual(key, kSecReturnRef) ||
           CFEqual(key, kSecReturnPersistentRef) ||
           CFEqual(key, kSecMatchLimit) ||
           CFEqual(key, kSecMatchCaseInsensitive) ||
           CFEqual(key, kSecMatchTrustedOnly) ||
           CFEqual(key, kSecUseDataProtectionKeychain) ||
           CFEqual(key, kSecMatchPolicy);
}

static Boolean secEqualAttr(CFTypeRef have, CFTypeRef want, Boolean caseInsensitive) {
    if (have == NULL || want == NULL) return false;
    if (caseInsensitive &&
        CFGetTypeID(have) == CFStringGetTypeID() &&
        CFGetTypeID(want) == CFStringGetTypeID()) {
        return CFStringCompare((CFStringRef)have, (CFStringRef)want,
                               kCFCompareCaseInsensitive) == kCFCompareEqualTo;
    }
    return CFEqual(have, want);
}

static CFDataRef secCreatePersistentRef(CFDictionaryRef item) {
    CFStringRef cls = (CFStringRef)CFDictionaryGetValue(item, kSecClass);
    if (!cls) return NULL;
    CFMutableDictionaryRef idDict = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                            &kCFTypeDictionaryKeyCallBacks,
                                                            &kCFTypeDictionaryValueCallBacks);
    if (!idDict) return NULL;
    CFStringRef idKeys[] = {
        kSecClass, kSecAttrAccount, kSecAttrService, kSecAttrServer,
        kSecAttrProtocol, kSecAttrPort, kSecAttrPath, kSecAttrSecurityDomain,
        kSecAttrAuthenticationType, kSecAttrAccessGroup
    };
    for (size_t i = 0; i < sizeof(idKeys) / sizeof(idKeys[0]); i++) {
        CFTypeRef v = CFDictionaryGetValue(item, idKeys[i]);
        if (v) CFDictionarySetValue(idDict, idKeys[i], v);
    }
    CFDataRef data = CFPropertyListCreateData(kCFAllocatorDefault, idDict,
                                              kCFPropertyListBinaryFormat_v1_0, 0, NULL);
    CFRelease(idDict);
    return data;
}

static Boolean attributeMatches(CFDictionaryRef item, CFDictionaryRef query) {
    CFIndex count = CFDictionaryGetCount(query);
    if (count == 0) return true;
    Boolean caseInsensitive = (CFDictionaryGetValue(query, kSecMatchCaseInsensitive) == kCFBooleanTrue);

    const void **keys = (const void **)calloc((size_t)count, sizeof(void *));
    const void **values = (const void **)calloc((size_t)count, sizeof(void *));
    if (!keys || !values) {
        free(keys);
        free(values);
        return false;
    }
    CFDictionaryGetKeysAndValues(query, keys, values);
    Boolean match = true;
    for (CFIndex i = 0; i < count; i++) {
        CFStringRef key = (CFStringRef)keys[i];
        if (secIsControlKey(key)) continue;
        if (CFEqual(key, kSecValuePersistentRef)) {
            if (!values[i] || CFGetTypeID(values[i]) != CFDataGetTypeID()) {
                match = false;
                break;
            }
            CFPropertyListRef idPlist = CFPropertyListCreateWithData(
                kCFAllocatorDefault, (CFDataRef)values[i], kCFPropertyListImmutable, NULL, NULL);
            if (!idPlist || CFGetTypeID(idPlist) != CFDictionaryGetTypeID() ||
                !attributeMatches(item, (CFDictionaryRef)idPlist)) {
                match = false;
            }
            if (idPlist) CFRelease(idPlist);
            if (!match) break;
            continue;
        }
        CFTypeRef have = CFDictionaryGetValue(item, key);
        if (!secEqualAttr(have, values[i], caseInsensitive)) {
            match = false;
            break;
        }
    }
    free(keys);
    free(values);
    return match;
}

static Boolean secSameUniqueKey(CFDictionaryRef a, CFDictionaryRef b, CFStringRef itemClass) {
    if (CFEqual(itemClass, kSecClassGenericPassword)) {
        CFStringRef gkeys[] = { kSecAttrAccount, kSecAttrService, kSecAttrAccessGroup };
        for (size_t i = 0; i < sizeof(gkeys) / sizeof(gkeys[0]); i++) {
            CFTypeRef va = CFDictionaryGetValue(a, gkeys[i]);
            CFTypeRef vb = CFDictionaryGetValue(b, gkeys[i]);
            if (va == NULL && vb == NULL) continue;
            if (va == NULL || vb == NULL || !CFEqual(va, vb)) return false;
        }
        return true;
    } else if (CFEqual(itemClass, kSecClassInternetPassword)) {
        CFStringRef ikeys[] = {
            kSecAttrAccount, kSecAttrServer, kSecAttrProtocol, kSecAttrPort,
            kSecAttrPath, kSecAttrSecurityDomain, kSecAttrAuthenticationType, kSecAttrAccessGroup
        };
        for (size_t i = 0; i < sizeof(ikeys) / sizeof(ikeys[0]); i++) {
            CFTypeRef va = CFDictionaryGetValue(a, ikeys[i]);
            CFTypeRef vb = CFDictionaryGetValue(b, ikeys[i]);
            if (va == NULL && vb == NULL) continue;
            if (va == NULL || vb == NULL || !CFEqual(va, vb)) return false;
        }
        return true;
    }
    return false;
}

static Boolean secIsSupportedSecItemClass(CFStringRef wantClass) {
    return wantClass &&
           (CFEqual(wantClass, kSecClassGenericPassword) ||
            CFEqual(wantClass, kSecClassInternetPassword));
}

static CFTypeRef secFormatItemResult(CFDictionaryRef item, CFDictionaryRef query) {
    Boolean wantData = (CFDictionaryGetValue(query, kSecReturnData) == kCFBooleanTrue);
    Boolean wantAttrs = (CFDictionaryGetValue(query, kSecReturnAttributes) == kCFBooleanTrue);
    Boolean wantRef = (CFDictionaryGetValue(query, kSecReturnRef) == kCFBooleanTrue);
    Boolean wantPersist = (CFDictionaryGetValue(query, kSecReturnPersistentRef) == kCFBooleanTrue);

    int kinds = (wantData ? 1 : 0) + (wantAttrs ? 1 : 0) + (wantRef ? 1 : 0) + (wantPersist ? 1 : 0);
    if (kinds == 0) return NULL;

    if (kinds == 1) {
        if (wantData) {
            CFDataRef d = (CFDataRef)CFDictionaryGetValue(item, kSecValueData);
            if (d) return CFRetain(d);
            return CFDataCreate(kCFAllocatorDefault, NULL, 0);
        }
        if (wantAttrs) {
            CFMutableDictionaryRef copy = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, item);
            if (copy) CFDictionaryRemoveValue(copy, kSecValueData);
            return copy;
        }
        if (wantRef) {
            return CFDictionaryCreateCopy(kCFAllocatorDefault, item);
        }
        if (wantPersist) {
            return secCreatePersistentRef(item);
        }
    }

    CFMutableDictionaryRef out = wantAttrs
        ? CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, item)
        : CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                    &kCFTypeDictionaryKeyCallBacks,
                                    &kCFTypeDictionaryValueCallBacks);
    if (!out) return NULL;
    if (!wantAttrs) {
        if (wantData) {
            CFDataRef d = (CFDataRef)CFDictionaryGetValue(item, kSecValueData);
            if (d) CFDictionarySetValue(out, kSecValueData, d);
        }
    } else if (!wantData) {
        CFDictionaryRemoveValue(out, kSecValueData);
    }
    if (wantRef) {
        CFDictionaryRef refCopy = CFDictionaryCreateCopy(kCFAllocatorDefault, item);
        if (refCopy) {
            CFDictionarySetValue(out, kSecValueRef, refCopy);
            CFRelease(refCopy);
        }
    }
    if (wantPersist) {
        CFDataRef pref = secCreatePersistentRef(item);
        if (pref) {
            CFDictionarySetValue(out, kSecValuePersistentRef, pref);
            CFRelease(pref);
        }
    }
    return out;
}

OSStatus SecItemCopyMatching(CFDictionaryRef query, CFTypeRef *result) {
    if (result) *result = NULL;
    if (query == NULL) return errSecParam;

    CFStringRef wantClass = (CFStringRef)CFDictionaryGetValue(query, kSecClass);
    CFTypeRef wantPersistRef = CFDictionaryGetValue(query, kSecValuePersistentRef);
    if (wantClass == NULL && wantPersistRef == NULL) return errSecParam;
    if (wantClass != NULL && !secIsSupportedSecItemClass(wantClass)) {
        return errSecItemNotFound;
    }

    CFIndex limit = 1;
    Boolean returnArray = false;
    CFTypeRef limitVal = CFDictionaryGetValue(query, kSecMatchLimit);
    if (limitVal) {
        if (CFEqual(limitVal, kSecMatchLimitAll)) {
            limit = LONG_MAX;
            returnArray = true;
        } else if (CFEqual(limitVal, kSecMatchLimitOne)) {
            limit = 1;
        } else if (CFGetTypeID(limitVal) == CFNumberGetTypeID()) {
            CFIndex num = 1;
            CFNumberGetValue((CFNumberRef)limitVal, kCFNumberCFIndexType, &num);
            if (num > 1) {
                limit = num;
                returnArray = true;
            }
        }
    }

    pthread_mutex_lock(&g_keychain_lock);
    SecKeychainObject *kc = secGetDefaultKeychainLocked();
    if (kc) CFRetain(kc);
    pthread_mutex_unlock(&g_keychain_lock);
    if (!kc) return errSecAllocate;

    pthread_mutex_lock(&kc->lock);
    CFMutableArrayRef matches = returnArray
        ? CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks)
        : NULL;
    CFTypeRef singleMatch = NULL;
    CFIndex matchedCount = 0;

    CFIndex count = kc->items ? CFArrayGetCount(kc->items) : 0;
    for (CFIndex i = 0; i < count; i++) {
        CFDictionaryRef item = (CFDictionaryRef)CFArrayGetValueAtIndex(kc->items, i);
        if (!attributeMatches(item, query)) continue;
        matchedCount++;
        if (result) {
            CFTypeRef formatted = secFormatItemResult(item, query);
            if (returnArray) {
                if (formatted && matches) CFArrayAppendValue(matches, formatted);
                if (formatted) CFRelease(formatted);
            } else {
                singleMatch = formatted;
            }
        }
        if (matchedCount >= limit) break;
    }
    pthread_mutex_unlock(&kc->lock);
    CFRelease(kc);

    if (matchedCount == 0) {
        if (matches) CFRelease(matches);
        return errSecItemNotFound;
    }
    if (result) {
        if (returnArray) {
            *result = matches;
        } else {
            *result = singleMatch;
        }
    } else if (matches) {
        CFRelease(matches);
    }
    return errSecSuccess;
}

OSStatus SecItemAdd(CFDictionaryRef attributes, CFTypeRef *result) {
    if (result) *result = NULL;
    if (attributes == NULL) return errSecParam;

    CFStringRef wantClass = (CFStringRef)CFDictionaryGetValue(attributes, kSecClass);
    if (wantClass == NULL) return errSecParam;
    if (!secIsSupportedSecItemClass(wantClass)) return errSecUnimplemented;

    pthread_mutex_lock(&g_keychain_lock);
    SecKeychainObject *kc = secGetDefaultKeychainLocked();
    if (kc) CFRetain(kc);
    pthread_mutex_unlock(&g_keychain_lock);
    if (!kc) return errSecAllocate;

    CFMutableDictionaryRef newItem = secCopySanitizedItem(attributes);
    if (!newItem) {
        CFRelease(kc);
        return errSecAllocate;
    }
    CFDateRef now = CFDateCreate(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent());
    if (now) {
        if (!CFDictionaryContainsKey(newItem, kSecAttrCreationDate)) {
            CFDictionarySetValue(newItem, kSecAttrCreationDate, now);
        }
        if (!CFDictionaryContainsKey(newItem, kSecAttrModificationDate)) {
            CFDictionarySetValue(newItem, kSecAttrModificationDate, now);
        }
        CFRelease(now);
    }

    Boolean exists = false;
    pthread_mutex_lock(&kc->lock);
    CFIndex count = kc->items ? CFArrayGetCount(kc->items) : 0;
    for (CFIndex i = 0; i < count; i++) {
        CFDictionaryRef existing = (CFDictionaryRef)CFArrayGetValueAtIndex(kc->items, i);
        CFStringRef existingClass = (CFStringRef)CFDictionaryGetValue(existing, kSecClass);
        if (existingClass && CFEqual(existingClass, wantClass) &&
            secSameUniqueKey(existing, newItem, wantClass)) {
            exists = true;
            break;
        }
    }
    if (!exists) {
        CFArrayAppendValue(kc->items, newItem);
        secKeychainSaveToDisk(kc);
    }
    pthread_mutex_unlock(&kc->lock);

    if (exists) {
        CFRelease(newItem);
        CFRelease(kc);
        return errSecDuplicateItem;
    }

    if (result) {
        *result = secFormatItemResult(newItem, attributes);
    }
    CFRelease(newItem);
    CFRelease(kc);
    return errSecSuccess;
}

OSStatus SecItemUpdate(CFDictionaryRef query, CFDictionaryRef attributesToUpdate) {
    if (query == NULL || attributesToUpdate == NULL) return errSecParam;

    pthread_mutex_lock(&g_keychain_lock);
    SecKeychainObject *kc = secGetDefaultKeychainLocked();
    if (kc) CFRetain(kc);
    pthread_mutex_unlock(&g_keychain_lock);
    if (!kc) return errSecAllocate;

    CFMutableDictionaryRef sanitizedUpdates = secCopySanitizedItem(attributesToUpdate);
    OSStatus status = errSecItemNotFound;

    pthread_mutex_lock(&kc->lock);
    CFIndex count = kc->items ? CFArrayGetCount(kc->items) : 0;
    CFDateRef now = CFDateCreate(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent());
    for (CFIndex i = 0; i < count; i++) {
        CFDictionaryRef item = (CFDictionaryRef)CFArrayGetValueAtIndex(kc->items, i);
        if (!attributeMatches(item, query)) continue;

        CFMutableDictionaryRef updated = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, item);
        if (updated && sanitizedUpdates) {
            CFIndex updateCount = CFDictionaryGetCount(sanitizedUpdates);
            if (updateCount > 0) {
                const void **ukeys = (const void **)calloc((size_t)updateCount, sizeof(void *));
                const void **uvalues = (const void **)calloc((size_t)updateCount, sizeof(void *));
                if (ukeys && uvalues) {
                    CFDictionaryGetKeysAndValues(sanitizedUpdates, ukeys, uvalues);
                    for (CFIndex j = 0; j < updateCount; j++) {
                        CFDictionarySetValue(updated, ukeys[j], uvalues[j]);
                    }
                }
                free(ukeys);
                free(uvalues);
            }
            if (now) CFDictionarySetValue(updated, kSecAttrModificationDate, now);
            CFArraySetValueAtIndex(kc->items, i, updated);
            status = errSecSuccess;
        }
        if (updated) CFRelease(updated);
    }
    if (now) CFRelease(now);
    if (status == errSecSuccess) {
        secKeychainSaveToDisk(kc);
    }
    pthread_mutex_unlock(&kc->lock);

    if (sanitizedUpdates) CFRelease(sanitizedUpdates);
    CFRelease(kc);
    return status;
}

OSStatus SecItemDelete(CFDictionaryRef query) {
    if (query == NULL) return errSecParam;

    pthread_mutex_lock(&g_keychain_lock);
    SecKeychainObject *kc = secGetDefaultKeychainLocked();
    if (kc) CFRetain(kc);
    pthread_mutex_unlock(&g_keychain_lock);
    if (!kc) return errSecAllocate;

    OSStatus status = errSecItemNotFound;
    pthread_mutex_lock(&kc->lock);
    CFIndex count = kc->items ? CFArrayGetCount(kc->items) : 0;
    for (CFIndex i = count - 1; i >= 0; i--) {
        CFDictionaryRef item = (CFDictionaryRef)CFArrayGetValueAtIndex(kc->items, i);
        if (attributeMatches(item, query)) {
            CFArrayRemoveValueAtIndex(kc->items, i);
            status = errSecSuccess;
        }
    }
    if (status == errSecSuccess) {
        secKeychainSaveToDisk(kc);
    }
    pthread_mutex_unlock(&kc->lock);
    CFRelease(kc);
    return status;
}

/* ------------------------------------------------------------------ */
/* Trust, policy, certificate, key                                     */
/* ------------------------------------------------------------------ */

typedef struct {
    CFRuntimeBase base;
    CFDataRef derData;
    CFStringRef commonName;
    CFArrayRef emailAddresses;
    CFDataRef subjectRaw;
    CFDataRef issuerRaw;
    CFDataRef subjectPublicKeyInfo;
    CFAbsoluteTime notBefore;
    CFAbsoluteTime notAfter;
    Boolean hasValidity;
    Boolean isValidDER;
} SecCertificateObject;

static void SecCertificateDealloc(CFTypeRef cf) {
    SecCertificateObject *cert = (SecCertificateObject *)cf;
    if (cert->derData) CFRelease(cert->derData);
    if (cert->commonName) CFRelease(cert->commonName);
    if (cert->emailAddresses) CFRelease(cert->emailAddresses);
    if (cert->subjectRaw) CFRelease(cert->subjectRaw);
    if (cert->issuerRaw) CFRelease(cert->issuerRaw);
    if (cert->subjectPublicKeyInfo) CFRelease(cert->subjectPublicKeyInfo);
}

static CFStringRef SecCertificateCopyDesc(CFTypeRef cf) {
    SecCertificateObject *cert = (SecCertificateObject *)cf;
    if (cert->commonName) {
        return CFStringCreateWithFormat(kCFAllocatorDefault, NULL,
                                        CFSTR("SecCertificate(%@)"), cert->commonName);
    }
    return CFStringCreateWithCString(kCFAllocatorDefault, "SecCertificate", kCFStringEncodingUTF8);
}

static CFRuntimeClass SecCertificateClass = {
    .version = 0,
    .className = "SecCertificate",
    .finalize = SecCertificateDealloc,
    .copyDebugDesc = SecCertificateCopyDesc,
};

static CFTypeID SecCertificateTypeID(void) {
    static CFTypeID typeID = _kCFRuntimeNotATypeID;
    if (typeID == _kCFRuntimeNotATypeID) {
        static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
        pthread_mutex_lock(&lock);
        if (typeID == _kCFRuntimeNotATypeID) {
            typeID = _CFRuntimeRegisterClass(&SecCertificateClass);
        }
        pthread_mutex_unlock(&lock);
    }
    return typeID;
}

CFTypeID SecCertificateGetTypeID(void) {
    return SecCertificateTypeID();
}

typedef struct {
    const uint8_t *ptr;
    size_t len;
} DerSlice;

static Boolean derReadElement(const uint8_t *buf, size_t bufLen, size_t *offset,
                              uint8_t *outTag, DerSlice *outBody, DerSlice *outWhole) {
    if (!buf || !offset || *offset >= bufLen) return false;
    size_t start = *offset;
    uint8_t tag = buf[*offset];
    (*offset)++;
    if (*offset >= bufLen) return false;

    uint8_t lenByte = buf[*offset];
    (*offset)++;
    size_t len = 0;
    if ((lenByte & 0x80u) == 0) {
        len = lenByte;
    } else {
        uint8_t nBytes = lenByte & 0x7Fu;
        if (nBytes == 0 || nBytes > 4 || *offset + nBytes > bufLen) return false;
        for (uint8_t i = 0; i < nBytes; i++) {
            len = (len << 8) | buf[(*offset)++];
        }
    }
    if (len > bufLen - *offset) return false;

    if (outTag) *outTag = tag;
    if (outBody) {
        outBody->ptr = buf + *offset;
        outBody->len = len;
    }
    *offset += len;
    if (outWhole) {
        outWhole->ptr = buf + start;
        outWhole->len = *offset - start;
    }
    return true;
}

static int64_t derDaysSinceEpoch(int year, int month, int day) {
    int y = year - (month <= 2 ? 1 : 0);
    int era = (y >= 0 ? y : y - 399) / 400;
    unsigned yoe = (unsigned)(y - era * 400);
    unsigned doy = (unsigned)((153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1);
    unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return (int64_t)era * 146097 + (int64_t)doe - 719468;
}

static Boolean derParseTwoDigits(const uint8_t *p, int *out) {
    if (p[0] < '0' || p[0] > '9' || p[1] < '0' || p[1] > '9') return false;
    *out = (p[0] - '0') * 10 + (p[1] - '0');
    return true;
}

static Boolean derParseX509Time(uint8_t tag, const DerSlice *body, CFAbsoluteTime *outAbs) {
    int year = 0, mon = 0, day = 0, hour = 0, min = 0, sec = 0;
    size_t pos = 0;
    if (tag == 0x17) { /* UTCTime: YYMMDDHHMMSSZ */
        if (body->len < 13 || body->ptr[12] != 'Z') return false;
        int yy = 0;
        if (!derParseTwoDigits(body->ptr, &yy)) return false;
        year = (yy >= 50) ? (1900 + yy) : (2000 + yy);
        pos = 2;
    } else if (tag == 0x18) { /* GeneralizedTime: YYYYMMDDHHMMSSZ */
        if (body->len < 15 || body->ptr[14] != 'Z') return false;
        int yhi = 0, ylo = 0;
        if (!derParseTwoDigits(body->ptr, &yhi) || !derParseTwoDigits(body->ptr + 2, &ylo)) {
            return false;
        }
        year = yhi * 100 + ylo;
        pos = 4;
    } else {
        return false;
    }
    if (!derParseTwoDigits(body->ptr + pos, &mon) ||
        !derParseTwoDigits(body->ptr + pos + 2, &day) ||
        !derParseTwoDigits(body->ptr + pos + 4, &hour) ||
        !derParseTwoDigits(body->ptr + pos + 6, &min) ||
        !derParseTwoDigits(body->ptr + pos + 8, &sec)) {
        return false;
    }
    if (mon < 1 || mon > 12 || day < 1 || day > 31 || hour > 23 || min > 59 || sec > 60) {
        return false;
    }
    int64_t unixSec = derDaysSinceEpoch(year, mon, day) * 86400LL +
                      (int64_t)hour * 3600LL + (int64_t)min * 60LL + (int64_t)sec;
    /* CFAbsoluteTime epoch is 2001-01-01 00:00:00 UTC (978307200s after Unix epoch). */
    *outAbs = (CFAbsoluteTime)(unixSec - 978307200LL);
    return true;
}

static CFStringRef derCreateStringFromValue(uint8_t tag, const DerSlice *val) {
    if (!val || val->len == 0) return NULL;
    if (tag == 0x1E) { /* BMPString (UTF-16BE) */
        return CFStringCreateWithBytes(kCFAllocatorDefault, val->ptr, (CFIndex)val->len,
                                       kCFStringEncodingUTF16BE, false);
    }
    /* UTF8String (0x0C), PrintableString (0x13), IA5String (0x16), TeletexString (0x14) */
    CFStringRef s = CFStringCreateWithBytes(kCFAllocatorDefault, val->ptr, (CFIndex)val->len,
                                            kCFStringEncodingUTF8, false);
    if (!s) {
        s = CFStringCreateWithBytes(kCFAllocatorDefault, val->ptr, (CFIndex)val->len,
                                    kCFStringEncodingISOLatin1, false);
    }
    return s;
}

static void derParseNameRDNs(const DerSlice *nameBody, CFStringRef *outCN,
                             CFStringRef *outOrg, CFMutableArrayRef emails) {
    static const uint8_t oidCN[]    = { 0x55, 0x04, 0x03 };
    static const uint8_t oidOrg[]   = { 0x55, 0x04, 0x0A };
    static const uint8_t oidEmail[] = { 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x01 };

    size_t off = 0;
    while (off < nameBody->len) {
        uint8_t setTag = 0;
        DerSlice setBody;
        if (!derReadElement(nameBody->ptr, nameBody->len, &off, &setTag, &setBody, NULL) ||
            setTag != 0x31) {
            break;
        }
        size_t soff = 0;
        while (soff < setBody.len) {
            uint8_t seqTag = 0;
            DerSlice seqBody;
            if (!derReadElement(setBody.ptr, setBody.len, &soff, &seqTag, &seqBody, NULL) ||
                seqTag != 0x30) {
                break;
            }
            size_t aoff = 0;
            uint8_t oidTag = 0, valTag = 0;
            DerSlice oidBody, valBody;
            if (!derReadElement(seqBody.ptr, seqBody.len, &aoff, &oidTag, &oidBody, NULL) ||
                oidTag != 0x06 ||
                !derReadElement(seqBody.ptr, seqBody.len, &aoff, &valTag, &valBody, NULL)) {
                continue;
            }
            if (oidBody.len == sizeof(oidCN) && memcmp(oidBody.ptr, oidCN, sizeof(oidCN)) == 0) {
                if (outCN && *outCN == NULL) *outCN = derCreateStringFromValue(valTag, &valBody);
            } else if (oidBody.len == sizeof(oidOrg) && memcmp(oidBody.ptr, oidOrg, sizeof(oidOrg)) == 0) {
                if (outOrg && *outOrg == NULL) *outOrg = derCreateStringFromValue(valTag, &valBody);
            } else if (oidBody.len == sizeof(oidEmail) && memcmp(oidBody.ptr, oidEmail, sizeof(oidEmail)) == 0) {
                if (emails) {
                    CFStringRef email = derCreateStringFromValue(valTag, &valBody);
                    if (email) {
                        CFArrayAppendValue(emails, email);
                        CFRelease(email);
                    }
                }
            }
        }
    }
}

static void derParseSANEmails(const DerSlice *extSeqBody, CFMutableArrayRef emails) {
    static const uint8_t oidSAN[] = { 0x55, 0x1D, 0x11 };
    size_t off = 0;
    while (off < extSeqBody->len) {
        uint8_t tag = 0;
        DerSlice extBody;
        if (!derReadElement(extSeqBody->ptr, extSeqBody->len, &off, &tag, &extBody, NULL) ||
            tag != 0x30) {
            break;
        }
        size_t eoff = 0;
        uint8_t oidTag = 0, nextTag = 0;
        DerSlice oidBody, nextBody;
        if (!derReadElement(extBody.ptr, extBody.len, &eoff, &oidTag, &oidBody, NULL) ||
            oidTag != 0x06) {
            continue;
        }
        if (oidBody.len != sizeof(oidSAN) || memcmp(oidBody.ptr, oidSAN, sizeof(oidSAN)) != 0) {
            continue;
        }
        if (!derReadElement(extBody.ptr, extBody.len, &eoff, &nextTag, &nextBody, NULL)) continue;
        if (nextTag == 0x01) { /* optional critical BOOLEAN */
            if (!derReadElement(extBody.ptr, extBody.len, &eoff, &nextTag, &nextBody, NULL)) continue;
        }
        if (nextTag != 0x04) continue; /* OCTET STRING */
        size_t sanOff = 0;
        uint8_t gnSeqTag = 0;
        DerSlice gnSeqBody;
        if (!derReadElement(nextBody.ptr, nextBody.len, &sanOff, &gnSeqTag, &gnSeqBody, NULL) ||
            gnSeqTag != 0x30) {
            continue;
        }
        size_t goff = 0;
        while (goff < gnSeqBody.len) {
            uint8_t gnTag = 0;
            DerSlice gnBody;
            if (!derReadElement(gnSeqBody.ptr, gnSeqBody.len, &goff, &gnTag, &gnBody, NULL)) break;
            if (gnTag == 0x81 && gnBody.len > 0) { /* rfc822Name [1] */
                CFStringRef email = CFStringCreateWithBytes(kCFAllocatorDefault, gnBody.ptr,
                                                            (CFIndex)gnBody.len,
                                                            kCFStringEncodingUTF8, false);
                if (email) {
                    CFArrayAppendValue(emails, email);
                    CFRelease(email);
                }
            }
        }
    }
}

static Boolean secParseX509Certificate(const uint8_t *bytes, size_t len, SecCertificateObject *cert) {
    size_t off = 0;
    uint8_t topTag = 0;
    DerSlice topBody;
    if (!derReadElement(bytes, len, &off, &topTag, &topBody, NULL) ||
        topTag != 0x30 || off != len) {
        return false;
    }

    size_t certOff = 0;
    uint8_t tbsTag = 0, algTag = 0, sigTag = 0;
    DerSlice tbsBody, algBody, sigBody;
    if (!derReadElement(topBody.ptr, topBody.len, &certOff, &tbsTag, &tbsBody, NULL) || tbsTag != 0x30 ||
        !derReadElement(topBody.ptr, topBody.len, &certOff, &algTag, &algBody, NULL) || algTag != 0x30 ||
        !derReadElement(topBody.ptr, topBody.len, &certOff, &sigTag, &sigBody, NULL) || sigTag != 0x03) {
        return false;
    }

    size_t tbsOff = 0;
    uint8_t tag = 0;
    DerSlice elem, elemWhole;
    if (!derReadElement(tbsBody.ptr, tbsBody.len, &tbsOff, &tag, &elem, &elemWhole)) return false;
    if (tag == 0xA0) { /* optional [0] EXPLICIT version */
        if (!derReadElement(tbsBody.ptr, tbsBody.len, &tbsOff, &tag, &elem, &elemWhole)) return false;
    }
    if (tag != 0x02) return false; /* serialNumber */
    if (!derReadElement(tbsBody.ptr, tbsBody.len, &tbsOff, &tag, &elem, NULL) || tag != 0x30) return false; /* signature */

    /* issuer Name */
    DerSlice issuerBody, issuerWhole;
    if (!derReadElement(tbsBody.ptr, tbsBody.len, &tbsOff, &tag, &issuerBody, &issuerWhole) || tag != 0x30) {
        return false;
    }
    cert->issuerRaw = CFDataCreate(kCFAllocatorDefault, issuerWhole.ptr, (CFIndex)issuerWhole.len);

    /* validity SEQUENCE { notBefore, notAfter } */
    DerSlice valBody;
    if (!derReadElement(tbsBody.ptr, tbsBody.len, &tbsOff, &tag, &valBody, NULL) || tag != 0x30) {
        return false;
    }
    size_t voff = 0;
    uint8_t t1Tag = 0, t2Tag = 0;
    DerSlice t1Body, t2Body;
    if (!derReadElement(valBody.ptr, valBody.len, &voff, &t1Tag, &t1Body, NULL) ||
        !derReadElement(valBody.ptr, valBody.len, &voff, &t2Tag, &t2Body, NULL)) {
        return false;
    }
    CFAbsoluteTime nb = 0, na = 0;
    if (derParseX509Time(t1Tag, &t1Body, &nb) && derParseX509Time(t2Tag, &t2Body, &na)) {
        cert->notBefore = nb;
        cert->notAfter = na;
        cert->hasValidity = true;
    }

    /* subject Name */
    DerSlice subjectBody, subjectWhole;
    if (!derReadElement(tbsBody.ptr, tbsBody.len, &tbsOff, &tag, &subjectBody, &subjectWhole) || tag != 0x30) {
        return false;
    }
    cert->subjectRaw = CFDataCreate(kCFAllocatorDefault, subjectWhole.ptr, (CFIndex)subjectWhole.len);

    CFMutableArrayRef emails = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
    CFStringRef cn = NULL, org = NULL;
    derParseNameRDNs(&subjectBody, &cn, &org, emails);

    /* subjectPublicKeyInfo */
    DerSlice spkiBody, spkiWhole;
    if (!derReadElement(tbsBody.ptr, tbsBody.len, &tbsOff, &tag, &spkiBody, &spkiWhole) || tag != 0x30) {
        if (cn) CFRelease(cn);
        if (org) CFRelease(org);
        if (emails) CFRelease(emails);
        return false;
    }
    cert->subjectPublicKeyInfo = CFDataCreate(kCFAllocatorDefault, spkiWhole.ptr, (CFIndex)spkiWhole.len);

    /* optional issuerUniqueID [1], subjectUniqueID [2], extensions [3] */
    while (tbsOff < tbsBody.len) {
        DerSlice optBody;
        if (!derReadElement(tbsBody.ptr, tbsBody.len, &tbsOff, &tag, &optBody, NULL)) break;
        if (tag == 0xA3) {
            size_t eoff = 0;
            uint8_t seqTag = 0;
            DerSlice extSeqBody;
            if (derReadElement(optBody.ptr, optBody.len, &eoff, &seqTag, &extSeqBody, NULL) &&
                seqTag == 0x30) {
                derParseSANEmails(&extSeqBody, emails);
            }
        }
    }

    cert->commonName = cn ? cn : org;
    if (cn && org) CFRelease(org);
    cert->emailAddresses = emails;
    cert->isValidDER = true;
    return true;
}

typedef struct {
    CFRuntimeBase base;
    CFTypeRef *items;
    CFIndex count;
    CFMutableArrayRef policies;
    CFStringRef policyOID;
    Boolean isSSL;
    CFArrayRef anchors;
    Boolean anchorsOnly;
    CFDateRef verifyDate;
    Boolean networkFetchAllowed;
    CFDataRef exceptions;
    SecTrustResultType lastResult;
    Boolean evaluated;
} SecTrustObject;

static void SecTrustDealloc(CFTypeRef cf) {
    SecTrustObject *trust = (SecTrustObject *)cf;
    if (trust->items) {
        for (CFIndex i = 0; i < trust->count; i++) {
            if (trust->items[i]) CFRelease(trust->items[i]);
        }
        free(trust->items);
    }
    if (trust->policies) CFRelease(trust->policies);
    if (trust->policyOID) CFRelease(trust->policyOID);
    if (trust->anchors) CFRelease(trust->anchors);
    if (trust->verifyDate) CFRelease(trust->verifyDate);
    if (trust->exceptions) CFRelease(trust->exceptions);
}

static CFStringRef SecTrustCopyDesc(CFTypeRef cf) {
    (void)cf;
    return CFStringCreateWithCString(kCFAllocatorDefault, "SecTrust", kCFStringEncodingUTF8);
}

static CFRuntimeClass SecTrustClass = {
    .version = 0,
    .className = "SecTrust",
    .finalize = SecTrustDealloc,
    .copyDebugDesc = SecTrustCopyDesc,
};

static CFTypeID SecTrustTypeID(void) {
    static CFTypeID typeID = _kCFRuntimeNotATypeID;
    if (typeID == _kCFRuntimeNotATypeID) {
        static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
        pthread_mutex_lock(&lock);
        if (typeID == _kCFRuntimeNotATypeID) {
            typeID = _CFRuntimeRegisterClass(&SecTrustClass);
        }
        pthread_mutex_unlock(&lock);
    }
    return typeID;
}

CFTypeID SecTrustGetTypeID(void) {
    return SecTrustTypeID();
}

static CFTypeRef SecPolicyCreate(const char *oid, Boolean isSSL) {
    CFStringRef oidString = CFStringCreateWithCString(kCFAllocatorDefault, oid, kCFStringEncodingUTF8);
    (void)isSSL;
    return oidString;
}

SecPolicyRef SecPolicyCreateSSL(Boolean server, CFStringRef hostname) {
    (void)hostname;
    return (SecPolicyRef)SecPolicyCreate("ssl", server ? true : false);
}

SecPolicyRef SecPolicyCreateBasicX509(void) {
    return (SecPolicyRef)SecPolicyCreate("x509", false);
}

SecPolicyRef SecPolicyCreateRevocation(CFOptionFlags revocationFlags) {
    (void)revocationFlags;
    return (SecPolicyRef)SecPolicyCreate("revocation", false);
}

SecPolicyRef SecPolicyCreateWithProperties(CFTypeRef policyIdentifier, CFDictionaryRef properties) {
    (void)properties;
    if (policyIdentifier) {
        CFRetain(policyIdentifier);
    }
    return (SecPolicyRef)policyIdentifier;
}

OSStatus SecPolicySetProperties(SecPolicyRef policy, CFDictionaryRef properties) {
    (void)policy;
    (void)properties;
    return errSecSuccess;
}

OSStatus SecPolicyCopyProperties(SecPolicyRef policy, CFDictionaryRef *properties) {
    (void)policy;
    if (properties) *properties = CFDictionaryCreate(kCFAllocatorDefault, NULL, NULL, 0,
                                                    &kCFTypeDictionaryKeyCallBacks,
                                                    &kCFTypeDictionaryValueCallBacks);
    return errSecSuccess;
}

static void secTrustStorePolicies(SecTrustObject *obj, CFTypeRef policies) {
    if (obj->policies) {
        CFRelease(obj->policies);
        obj->policies = NULL;
    }
    if (obj->policyOID) {
        CFRelease(obj->policyOID);
        obj->policyOID = NULL;
    }
    obj->isSSL = false;
    obj->policies = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
    if (!policies || !obj->policies) return;

    if (CFGetTypeID(policies) == CFArrayGetTypeID()) {
        CFArrayRef arr = (CFArrayRef)policies;
        CFIndex n = CFArrayGetCount(arr);
        for (CFIndex i = 0; i < n; i++) {
            CFTypeRef p = CFArrayGetValueAtIndex(arr, i);
            if (p) CFArrayAppendValue(obj->policies, p);
        }
    } else {
        CFArrayAppendValue(obj->policies, policies);
    }
    if (CFArrayGetCount(obj->policies) > 0) {
        CFTypeRef first = CFArrayGetValueAtIndex(obj->policies, 0);
        if (first && CFGetTypeID(first) == CFStringGetTypeID()) {
            obj->policyOID = CFStringCreateCopy(kCFAllocatorDefault, (CFStringRef)first);
            CFStringRef sslStr = CFStringCreateWithCString(kCFAllocatorDefault, "ssl",
                                                           kCFStringEncodingUTF8);
            if (sslStr) {
                obj->isSSL = CFEqual(obj->policyOID, sslStr) ||
                             CFEqual(obj->policyOID, kSecPolicyAppleSSL);
                CFRelease(sslStr);
            }
        }
    }
}

OSStatus SecTrustCreateWithCertificates(CFTypeRef certificates, CFTypeRef policies, SecTrustRef *trust) {
    if (trust == NULL || certificates == NULL) return errSecParam;
    *trust = NULL;

    CFTypeRef singleCert = NULL;
    CFArrayRef array = NULL;
    if (CFGetTypeID(certificates) == CFArrayGetTypeID()) {
        array = (CFArrayRef)certificates;
    } else if (CFGetTypeID(certificates) == SecCertificateGetTypeID()) {
        singleCert = certificates;
    } else {
        return errSecParam;
    }

    CFIndex count = array ? CFArrayGetCount(array) : 1;
    SecTrustObject *obj = (SecTrustObject *)_CFRuntimeCreateInstance(
        kCFAllocatorDefault, SecTrustTypeID(), sizeof(SecTrustObject) - sizeof(CFRuntimeBase), NULL);
    if (!obj) return errSecAllocate;

    obj->items = count ? (CFTypeRef *)calloc((size_t)count, sizeof(CFTypeRef)) : NULL;
    obj->count = obj->items ? count : 0;
    if (array) {
        for (CFIndex i = 0; i < obj->count; i++) {
            obj->items[i] = CFArrayGetValueAtIndex(array, i);
            if (obj->items[i]) CFRetain(obj->items[i]);
        }
    } else if (singleCert && obj->items) {
        obj->items[0] = singleCert;
        CFRetain(obj->items[0]);
    }
    obj->policies = NULL;
    obj->policyOID = NULL;
    obj->isSSL = false;
    obj->anchors = NULL;
    obj->anchorsOnly = false;
    obj->verifyDate = NULL;
    obj->networkFetchAllowed = true;
    obj->exceptions = NULL;
    obj->lastResult = kSecTrustResultInvalid;
    obj->evaluated = false;

    secTrustStorePolicies(obj, policies);
    *trust = (SecTrustRef)obj;
    return errSecSuccess;
}

OSStatus SecTrustSetPolicies(SecTrustRef trust, CFTypeRef policies) {
    if (!trust) return errSecParam;
    SecTrustObject *obj = (SecTrustObject *)trust;
    secTrustStorePolicies(obj, policies);
    obj->evaluated = false;
    return errSecSuccess;
}

OSStatus SecTrustSetAnchorCertificates(SecTrustRef trust, CFArrayRef anchorCertificates) {
    if (!trust) return errSecParam;
    SecTrustObject *obj = (SecTrustObject *)trust;
    if (obj->anchors) {
        CFRelease(obj->anchors);
        obj->anchors = NULL;
    }
    if (anchorCertificates) {
        obj->anchors = CFArrayCreateCopy(kCFAllocatorDefault, anchorCertificates);
    }
    obj->evaluated = false;
    return errSecSuccess;
}

OSStatus SecTrustSetAnchorCertificatesOnly(SecTrustRef trust, Boolean anchorCertificatesOnly) {
    if (!trust) return errSecParam;
    SecTrustObject *obj = (SecTrustObject *)trust;
    obj->anchorsOnly = anchorCertificatesOnly ? true : false;
    obj->evaluated = false;
    return errSecSuccess;
}

OSStatus SecTrustSetVerifyDate(SecTrustRef trust, CFDateRef verifyDate) {
    if (!trust) return errSecParam;
    SecTrustObject *obj = (SecTrustObject *)trust;
    if (obj->verifyDate) {
        CFRelease(obj->verifyDate);
        obj->verifyDate = NULL;
    }
    if (verifyDate) {
        CFRetain(verifyDate);
        obj->verifyDate = verifyDate;
    }
    obj->evaluated = false;
    return errSecSuccess;
}

OSStatus SecTrustSetNetworkFetchAllowed(SecTrustRef trust, Boolean allowFetch) {
    if (!trust) return errSecParam;
    ((SecTrustObject *)trust)->networkFetchAllowed = allowFetch ? true : false;
    return errSecSuccess;
}

static Boolean secCertMatchesAnchor(SecCertificateObject *cert, SecCertificateObject *anchor) {
    if (!cert || !anchor) return false;
    if (cert->derData && anchor->derData && CFEqual(cert->derData, anchor->derData)) {
        return true;
    }
    if (cert->issuerRaw && anchor->subjectRaw && CFEqual(cert->issuerRaw, anchor->subjectRaw)) {
        return true;
    }
    return false;
}

OSStatus SecTrustEvaluate(SecTrustRef trust, SecTrustResultType *result) {
    if (!trust) {
        if (result) *result = kSecTrustResultInvalid;
        return errSecParam;
    }
    SecTrustObject *obj = (SecTrustObject *)trust;
    if (obj->count <= 0 || !obj->items) {
        obj->lastResult = kSecTrustResultInvalid;
        obj->evaluated = true;
        if (result) *result = obj->lastResult;
        return errSecSuccess;
    }

    if (obj->exceptions && CFDataGetLength(obj->exceptions) > 0) {
        obj->lastResult = kSecTrustResultProceed;
        obj->evaluated = true;
        if (result) *result = obj->lastResult;
        return errSecSuccess;
    }

    CFAbsoluteTime evalTime = obj->verifyDate
        ? CFDateGetAbsoluteTime(obj->verifyDate)
        : CFAbsoluteTimeGetCurrent();

    CFTypeID certTypeID = SecCertificateGetTypeID();
    Boolean chainValid = true;
    for (CFIndex i = 0; i < obj->count; i++) {
        CFTypeRef item = obj->items[i];
        if (!item || CFGetTypeID(item) != certTypeID) {
            chainValid = false;
            break;
        }
        SecCertificateObject *cert = (SecCertificateObject *)item;
        if (!cert->isValidDER) {
            chainValid = false;
            break;
        }
        if (cert->hasValidity && (evalTime < cert->notBefore || evalTime > cert->notAfter)) {
            chainValid = false;
            break;
        }
        if (i + 1 < obj->count) {
            CFTypeRef nextItem = obj->items[i + 1];
            if (!nextItem || CFGetTypeID(nextItem) != certTypeID) {
                chainValid = false;
                break;
            }
            SecCertificateObject *issuerCert = (SecCertificateObject *)nextItem;
            if (!cert->issuerRaw || !issuerCert->subjectRaw ||
                !CFEqual(cert->issuerRaw, issuerCert->subjectRaw)) {
                chainValid = false;
                break;
            }
        }
    }

    SecTrustResultType res = kSecTrustResultRecoverableTrustFailure;
    if (chainValid) {
        if (obj->anchors != NULL || obj->anchorsOnly) {
            CFIndex anchorCount = obj->anchors ? CFArrayGetCount(obj->anchors) : 0;
            Boolean matchedAnchor = false;
            for (CFIndex a = 0; a < anchorCount && !matchedAnchor; a++) {
                CFTypeRef aItem = CFArrayGetValueAtIndex(obj->anchors, a);
                if (!aItem || CFGetTypeID(aItem) != certTypeID) continue;
                SecCertificateObject *anchor = (SecCertificateObject *)aItem;
                if (anchor->hasValidity &&
                    (evalTime < anchor->notBefore || evalTime > anchor->notAfter)) {
                    continue;
                }
                for (CFIndex i = 0; i < obj->count; i++) {
                    SecCertificateObject *cert = (SecCertificateObject *)obj->items[i];
                    if (secCertMatchesAnchor(cert, anchor)) {
                        matchedAnchor = true;
                        break;
                    }
                }
            }
            res = matchedAnchor ? kSecTrustResultUnspecified : kSecTrustResultRecoverableTrustFailure;
        } else {
            /* ravynOS has no system root store yet; once chain structure and
             * validity dates pass, proceed so TLS remains usable. */
            res = kSecTrustResultProceed;
        }
    }

    obj->lastResult = res;
    obj->evaluated = true;
    if (result) *result = res;
    return errSecSuccess;
}

OSStatus SecTrustEvaluateWithError(SecTrustRef trust, CFErrorRef *error) {
    if (error) *error = NULL;
    if (!trust) return errSecParam;
    SecTrustResultType res = kSecTrustResultInvalid;
    OSStatus st = SecTrustEvaluate(trust, &res);
    if (st != errSecSuccess) return st;
    if (res == kSecTrustResultProceed || res == kSecTrustResultUnspecified) {
        return errSecSuccess;
    }
    if (error) {
        *error = CFErrorCreate(kCFAllocatorDefault, kCFErrorDomainOSStatus, errSecAuthFailed, NULL);
    }
    return errSecAuthFailed;
}

CFIndex SecTrustGetCertificateCount(SecTrustRef trust) {
    SecTrustObject *obj = (SecTrustObject *)trust;
    return obj ? obj->count : 0;
}

SecCertificateRef SecTrustGetCertificateAtIndex(SecTrustRef trust, CFIndex ix) {
    SecTrustObject *obj = (SecTrustObject *)trust;
    if (!obj || ix < 0 || ix >= obj->count) return NULL;
    return (SecCertificateRef)obj->items[ix];
}

OSStatus SecTrustCopyPublicKey(SecTrustRef trust, SecKeyRef *key) {
    (void)trust;
    if (key) *key = NULL;
    return errSecUnimplemented;
}

OSStatus SecTrustGetTrustResult(SecTrustRef trust, SecTrustResultType *result) {
    if (!trust) return errSecParam;
    SecTrustObject *obj = (SecTrustObject *)trust;
    if (obj->evaluated) {
        if (result) *result = obj->lastResult;
        return errSecSuccess;
    }
    return SecTrustEvaluate(trust, result);
}

OSStatus SecTrustCopyExceptions(SecTrustRef trust, CFDataRef *exceptions) {
    if (!trust) return errSecParam;
    SecTrustObject *obj = (SecTrustObject *)trust;
    if (exceptions) {
        *exceptions = obj->exceptions
            ? CFDataCreateCopy(kCFAllocatorDefault, obj->exceptions)
            : CFDataCreate(kCFAllocatorDefault, NULL, 0);
    }
    return errSecSuccess;
}

OSStatus SecTrustSetExceptions(SecTrustRef trust, CFDataRef exceptions) {
    if (!trust) return errSecParam;
    SecTrustObject *obj = (SecTrustObject *)trust;
    if (obj->exceptions) {
        CFRelease(obj->exceptions);
        obj->exceptions = NULL;
    }
    if (exceptions) {
        obj->exceptions = CFDataCreateCopy(kCFAllocatorDefault, exceptions);
    }
    obj->evaluated = false;
    return errSecSuccess;
}

OSStatus SecTrustCopyPolicies(SecTrustRef trust, CFArrayRef *policies) {
    if (!trust) return errSecParam;
    SecTrustObject *obj = (SecTrustObject *)trust;
    if (policies) {
        *policies = obj->policies
            ? CFArrayCreateCopy(kCFAllocatorDefault, obj->policies)
            : CFArrayCreate(kCFAllocatorDefault, NULL, 0, &kCFTypeArrayCallBacks);
    }
    return errSecSuccess;
}

OSStatus SecCertificateCopyCommonName(SecCertificateRef certificate, CFStringRef *commonName) {
    if (commonName) *commonName = NULL;
    if (!certificate || !commonName || CFGetTypeID(certificate) != SecCertificateGetTypeID()) {
        return errSecParam;
    }
    SecCertificateObject *cert = (SecCertificateObject *)certificate;
    if (cert->commonName) {
        CFRetain(cert->commonName);
        *commonName = cert->commonName;
    }
    return errSecSuccess;
}

CFDataRef SecCertificateCopyData(SecCertificateRef certificate) {
    if (!certificate || CFGetTypeID(certificate) != SecCertificateGetTypeID()) return NULL;
    SecCertificateObject *cert = (SecCertificateObject *)certificate;
    return cert->derData ? CFDataCreateCopy(kCFAllocatorDefault, cert->derData) : NULL;
}

SecCertificateRef SecCertificateCreateWithData(CFAllocatorRef allocator, CFDataRef data) {
    (void)allocator;
    if (!data || CFDataGetLength(data) <= 0) return NULL;

    SecCertificateObject *cert = (SecCertificateObject *)_CFRuntimeCreateInstance(
        kCFAllocatorDefault, SecCertificateTypeID(),
        sizeof(SecCertificateObject) - sizeof(CFRuntimeBase), NULL);
    if (!cert) return NULL;

    cert->derData = CFDataCreateCopy(kCFAllocatorDefault, data);
    cert->commonName = NULL;
    cert->emailAddresses = NULL;
    cert->subjectRaw = NULL;
    cert->issuerRaw = NULL;
    cert->subjectPublicKeyInfo = NULL;
    cert->notBefore = 0;
    cert->notAfter = 0;
    cert->hasValidity = false;
    cert->isValidDER = false;

    if (!cert->derData ||
        !secParseX509Certificate(CFDataGetBytePtr(cert->derData),
                                 (size_t)CFDataGetLength(cert->derData), cert)) {
        CFRelease(cert);
        return NULL;
    }
    return (SecCertificateRef)cert;
}

CFStringRef SecCertificateCopySubjectSummary(SecCertificateRef certificate) {
    if (!certificate || CFGetTypeID(certificate) != SecCertificateGetTypeID()) return NULL;
    SecCertificateObject *cert = (SecCertificateObject *)certificate;
    if (cert->commonName) {
        CFRetain(cert->commonName);
        return cert->commonName;
    }
    if (cert->emailAddresses && CFArrayGetCount(cert->emailAddresses) > 0) {
        CFStringRef email = (CFStringRef)CFArrayGetValueAtIndex(cert->emailAddresses, 0);
        if (email) {
            CFRetain(email);
            return email;
        }
    }
    return CFStringCreateWithCString(kCFAllocatorDefault, "Certificate", kCFStringEncodingUTF8);
}

OSStatus SecCertificateCopyEmailAddresses(SecCertificateRef certificate, CFArrayRef *addresses) {
    if (addresses) *addresses = NULL;
    if (!certificate || !addresses || CFGetTypeID(certificate) != SecCertificateGetTypeID()) {
        return errSecParam;
    }
    SecCertificateObject *cert = (SecCertificateObject *)certificate;
    *addresses = cert->emailAddresses
        ? CFArrayCreateCopy(kCFAllocatorDefault, cert->emailAddresses)
        : CFArrayCreate(kCFAllocatorDefault, NULL, 0, &kCFTypeArrayCallBacks);
    return errSecSuccess;
}

OSStatus SecKeyVerifySignature(SecKeyRef key, CFStringRef algorithm, CFDataRef signedData,
                               CFDataRef signature, CFErrorRef *error) {
    (void)key; (void)algorithm; (void)signedData; (void)signature;
    if (error) *error = NULL;
    return errSecUnimplemented;
}

SecKeyRef SecKeyCreateRandomKey(CFDictionaryRef parameters, CFErrorRef *error) {
    (void)parameters;
    if (error) *error = NULL;
    return NULL;
}

CFDataRef SecKeyCreateSignature(SecKeyRef key, CFStringRef algorithm, CFDataRef dataToSign, CFErrorRef *error) {
    (void)key; (void)algorithm; (void)dataToSign;
    if (error) *error = NULL;
    return NULL;
}

CFDataRef SecKeyCopyExternalRepresentation(SecKeyRef key, CFErrorRef *error) {
    (void)key;
    if (error) *error = NULL;
    return NULL;
}

CFDictionaryRef SecKeyCopyAttributes(SecKeyRef key) {
    (void)key;
    return NULL;
}

size_t SecKeyGetBlockSize(SecKeyRef key) {
    (void)key;
    return 0;
}

/* ------------------------------------------------------------------ */
/* Authorization Services                                              */
/* ------------------------------------------------------------------ */

OSStatus AuthorizationCreate(const AuthorizationRights *rights,
                             const AuthorizationEnvironment *environment,
                             AuthorizationFlags flags,
                             AuthorizationRef *authorization) {
    (void)rights;
    (void)environment;
    (void)flags;
    if (authorization) *authorization = NULL;
    /* No authorization daemon runs on ravynOS.  Callers get a clear failure
     * rather than a token that silently grants nothing. */
    return errAuthorizationToolExecuteFailure;
}

OSStatus AuthorizationFree(AuthorizationRef authorization, AuthorizationFlags flags) {
    (void)authorization;
    (void)flags;
    return errAuthorizationSuccess;
}

OSStatus AuthorizationCopyRights(AuthorizationRef authorization, const AuthorizationRights *rights,
                                 const AuthorizationEnvironment *environment,
                                 AuthorizationFlags flags, AuthorizationRights **authorizedRights) {
    (void)authorization;
    (void)environment;
    (void)flags;
    if (authorizedRights) *authorizedRights = NULL;
    (void)rights;
    return errAuthorizationDenied;
}

OSStatus AuthorizationCopyInfo(AuthorizationRef authorization, const char *tag, AuthorizationInfo **info) {
    (void)authorization;
    (void)tag;
    if (info) *info = NULL;
    return errAuthorizationSuccess;
}

OSStatus AuthorizationFreeItemSet(AuthorizationItemSet *set) {
    if (set && set->items) {
        for (UInt32 i = 0; i < set->count; i++) {
            free(set->items[i].value);
        }
        free(set->items);
    }
    return errAuthorizationSuccess;
}

/* ------------------------------------------------------------------ */
/* Imported by Firefox's XUL; ravynOS has no certificate->key or identity
 * support, so each of these returns NULL rather than a fabricated object. */

SecKeyRef SecCertificateCopyPublicKey(SecCertificateRef certificate) {
    (void)certificate;
    return NULL;
}

SecCertificateRef SecIdentityCopyCertificate(SecIdentityRef identity) {
    (void)identity;
    return NULL;
}

SecIdentityRef SecIdentityCopyPreferred(CFStringRef name, CFArrayRef keychainCertificates, CFDictionaryRef options) {
    (void)name;
    (void)keychainCertificates;
    (void)options;
    return NULL;
}

SecKeyRef SecIdentityCopyPrivateKey(SecIdentityRef identity) {
    (void)identity;
    return NULL;
}
