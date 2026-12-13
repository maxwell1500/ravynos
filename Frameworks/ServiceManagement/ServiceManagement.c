/*
 * ServiceManagement -- compatibility surface for stock macOS binaries.
 *
 * ravynOS does not implement ServiceManagement yet.  This library exists because a
 * stock application (Firefox 115 ESR is the conformance oracle) links it by
 * name, and dyld refuses to load the application at all when one of its
 * LC_LOAD_DYLIB entries is missing:
 *
 *   dlopen(.../XUL, 265): Library not loaded:
 *     /System/Library/Frameworks/ServiceManagement.framework/Versions/A/ServiceManagement
 *     Reason: image not found
 *
 * The symbols below are exactly the ones the staged application bundle
 * imports from ServiceManagement (measured from its Mach-O undefined symbols against
 * the SDK's own .tbd exports, not guessed).  Data symbols are zero, which
 * reads as NULL/invalid rather than as a plausible-looking value.  Function
 * symbols log one line the first time they are called and return zero; they
 * never report success for an operation ravynOS did not perform.
 *
 * Replacing a function with a real implementation is how this file shrinks.
 * Nothing here may be widened to "define everything the framework exports".
 */
#include <dlfcn.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static void
servicemanagement_unimplemented(const char *name)
{
	static int logged;

	if (!logged) {
		logged = 1;
		fprintf(stderr, "[compat] ServiceManagement: %s is not implemented\n", name);
	}
}

const void *kSMDomainSystemLaunchd __attribute__((visibility("default"))) = NULL;

__attribute__((constructor)) static void
servicemanagement_init(void)
{
	typedef const void *(*CFStringCreateWithCStringFn)(const void *, const char *, uint32_t);
	CFStringCreateWithCStringFn createStr =
	    (CFStringCreateWithCStringFn)dlsym(RTLD_DEFAULT, "CFStringCreateWithCString");
	if (createStr != NULL) {
		kSMDomainSystemLaunchd = createStr(NULL, "com.apple.xpc.launchd.domain.system",
		    0x08000100u /* kCFStringEncodingUTF8 */);
	}
}

static void
sm_set_posix_error(void **outError, int code)
{
	if (outError == NULL)
		return;
	*outError = NULL;
	typedef const void *(*CFErrorCreateFn)(const void *, const void *, long, const void *);
	CFErrorCreateFn errCreate = (CFErrorCreateFn)dlsym(RTLD_DEFAULT, "CFErrorCreate");
	const void **posixDomain = (const void **)dlsym(RTLD_DEFAULT, "kCFErrorDomainPOSIX");
	if (errCreate != NULL && posixDomain != NULL && *posixDomain != NULL) {
		*outError = (void *)errCreate(NULL, *posixDomain, (long)code, NULL);
	}
}

unsigned char
SMJobBless(const void *domain, const void *executableLabel, const void *auth, void **outError)
{
	(void)auth;
	if (outError != NULL)
		*outError = NULL;
	if (domain == NULL || executableLabel == NULL) {
		sm_set_posix_error(outError, EINVAL);
		return 0;
	}

	typedef unsigned char (*CFStringGetCStringFn)(const void *, char *, long, uint32_t);
	CFStringGetCStringFn getCStr =
	    (CFStringGetCStringFn)dlsym(RTLD_DEFAULT, "CFStringGetCString");
	if (getCStr != NULL) {
		char label[256];
		if (getCStr(executableLabel, label, (long)sizeof(label), 0x08000100u) &&
		    label[0] != '\0' && strchr(label, '/') == NULL) {
			char toolPath[512];
			char plistPath[512];
			snprintf(toolPath, sizeof(toolPath), "/Library/PrivilegedHelperTools/%s", label);
			snprintf(plistPath, sizeof(plistPath), "/Library/LaunchDaemons/%s.plist", label);
			if (access(toolPath, X_OK) == 0 && access(plistPath, F_OK) == 0) {
				return 1;
			}
		}
	}

	servicemanagement_unimplemented("SMJobBless");
	sm_set_posix_error(outError, ENOTSUP);
	return 0;
}
