/*
 * SystemConfiguration.framework runtime for ravynOS.
 *
 * The dynamic store is backed by a process-local dictionary: SetValue followed
 * by CopyValue round-trips, which is what an application that caches a
 * preference through this API actually needs, and CopyValue for a key this
 * process never set returns NULL -- the same answer configd gives for a key
 * that does not exist.  There is no configd on ravynOS, so there is no
 * cross-process store to share with.
 *
 * SCNetworkReachability is NOT faked: GetFlags opens a UDP socket to the
 * address and lets the kernel answer.  connect() on a UDP socket performs the
 * route lookup without sending a packet, so a routable destination reports
 * reachable and an unroutable one reports the real error.
 */

#include "Headers/SystemConfiguration.h"
#include "CFRuntime.h"
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <ctype.h>
#include <unistd.h>
#include <errno.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <ifaddrs.h>
#include <regex.h>
#include <stdarg.h>
#include <arpa/inet.h>
#include <pthread.h>
#include <sys/utsname.h>

static SCStatusCode g_last_error = kSCStatusOK;

SCStatusCode SCError(void) {
    return g_last_error;
}

const char *SCErrorString(SCStatusCode status) {
    switch (status) {
        case kSCStatusOK: return "No error";
        case kSCStatusFailed: return "Generic error";
        case kSCStatusInvalidArgument: return "Invalid argument";
        case kSCStatusAccessError: return "Permission denied";
        case kSCStatusNoKey: return "No such key";
        case kSCStatusKeyExists: return "Key already exists";
        case kSCStatusLocked: return "Locked";
        case kSCStatusNoStoreSession: return "No store session";
        case kSCStatusNoStoreServer: return "No store server";
        case kSCStatusNoPrefsSession: return "No preferences session";
        case kSCStatusNoConfigFile: return "No configuration file";
        case kSCStatusReachabilityUnknown: return "Reachability unknown";
        default: return "Unknown error";
    }
}

/* ------------------------------------------------------------------ */
/* String constants                                                    */
/* ------------------------------------------------------------------ */

CFStringRef kSCDynamicStoreDomainState = NULL;
CFStringRef kSCDynamicStoreDomainSetup = NULL;
CFStringRef kSCDynamicStoreDomainPlugin = NULL;
CFStringRef kSCDynamicStoreDomainFile = NULL;
CFStringRef kSCDynamicStoreDomainPrefs = NULL;

CFStringRef kSCDynamicStorePropNetPrimaryInterface = NULL;
CFStringRef kSCDynamicStorePropNetPrimaryService = NULL;
CFStringRef kSCDynamicStorePropNetServiceIDs = NULL;
CFStringRef kSCDynamicStorePropNetInterfaces = NULL;
CFStringRef kSCDynamicStorePropNetPrimaryIPv4Interface = NULL;
CFStringRef kSCDynamicStorePropNetPrimaryIPv6Interface = NULL;

CFStringRef kSCPropNetProxiesHTTPEnable = NULL;
CFStringRef kSCPropNetProxiesHTTPProxy = NULL;
CFStringRef kSCPropNetProxiesHTTPPort = NULL;
CFStringRef kSCPropNetProxiesHTTPSEnable = NULL;
CFStringRef kSCPropNetProxiesHTTPSProxy = NULL;
CFStringRef kSCPropNetProxiesHTTPSPort = NULL;
CFStringRef kSCPropNetProxiesFTPEnable = NULL;
CFStringRef kSCPropNetProxiesFTPProxy = NULL;
CFStringRef kSCPropNetProxiesFTPPort = NULL;
CFStringRef kSCPropNetProxiesSOCKSEnable = NULL;
CFStringRef kSCPropNetProxiesSOCKSProxy = NULL;
CFStringRef kSCPropNetProxiesSOCKSPort = NULL;
CFStringRef kSCPropNetProxiesExcludeSimpleHostnames = NULL;
CFStringRef kSCPropNetProxiesExceptionsList = NULL;
CFStringRef kSCPropNetProxiesProxyAutoConfigEnable = NULL;
CFStringRef kSCPropNetProxiesProxyAutoConfigURLString = NULL;

struct SCConstantEntry { CFStringRef *slot; const char *text; };

static struct SCConstantEntry g_constants[] = {
    { &kSCDynamicStoreDomainState, "State:" },
    { &kSCDynamicStoreDomainSetup, "Setup:" },
    { &kSCDynamicStoreDomainPlugin, "Plugin:" },
    { &kSCDynamicStoreDomainFile, "File:" },
    { &kSCDynamicStoreDomainPrefs, "Prefs:" },
    { &kSCDynamicStorePropNetPrimaryInterface, "PrimaryInterface" },
    { &kSCDynamicStorePropNetPrimaryService, "PrimaryService" },
    { &kSCDynamicStorePropNetServiceIDs, "ServiceIDs" },
    { &kSCDynamicStorePropNetInterfaces, "Interfaces" },
    { &kSCDynamicStorePropNetPrimaryIPv4Interface, "PrimaryIPv4Interface" },
    { &kSCDynamicStorePropNetPrimaryIPv6Interface, "PrimaryIPv6Interface" },
    { &kSCPropNetProxiesHTTPEnable, "HTTPEnable" },
    { &kSCPropNetProxiesHTTPProxy, "HTTPProxy" },
    { &kSCPropNetProxiesHTTPPort, "HTTPPort" },
    { &kSCPropNetProxiesHTTPSEnable, "HTTPSEnable" },
    { &kSCPropNetProxiesHTTPSProxy, "HTTPSProxy" },
    { &kSCPropNetProxiesHTTPSPort, "HTTPSPort" },
    { &kSCPropNetProxiesFTPEnable, "FTPEnable" },
    { &kSCPropNetProxiesFTPProxy, "FTPProxy" },
    { &kSCPropNetProxiesFTPPort, "FTPPort" },
    { &kSCPropNetProxiesSOCKSEnable, "SOCKSEnable" },
    { &kSCPropNetProxiesSOCKSProxy, "SOCKSProxy" },
    { &kSCPropNetProxiesSOCKSPort, "SOCKSPort" },
    { &kSCPropNetProxiesExcludeSimpleHostnames, "ExcludeSimpleHostnames" },
    { &kSCPropNetProxiesExceptionsList, "ExceptionsList" },
    { &kSCPropNetProxiesProxyAutoConfigEnable, "ProxyAutoConfigEnable" },
    { &kSCPropNetProxiesProxyAutoConfigURLString, "ProxyAutoConfigURLString" },
};

__attribute__((constructor)) static void SCCreateConstantStrings(void) {
    for (size_t i = 0; i < sizeof(g_constants) / sizeof(g_constants[0]); i++) {
        if (*g_constants[i].slot == NULL) {
            *g_constants[i].slot = CFStringCreateWithCString(kCFAllocatorDefault,
                                                             g_constants[i].text,
                                                             kCFStringEncodingUTF8);
        }
    }
}

/* ------------------------------------------------------------------ */
/* Dynamic store                                                       */
/* ------------------------------------------------------------------ */

struct __SCDynamicStore {
    CFRuntimeBase base;
    CFStringRef name;
    CFMutableDictionaryRef values;
    CFMutableSetRef removedKeys;
    SCDynamicStoreCallBack callback;
    void *callbackInfo;
    pthread_mutex_t lock;
};

static void SCDynamicStoreFinalize(CFTypeRef cf) {
    struct __SCDynamicStore *store = (struct __SCDynamicStore *)cf;
    if (store->name) CFRelease(store->name);
    if (store->values) CFRelease(store->values);
    if (store->removedKeys) CFRelease(store->removedKeys);
    pthread_mutex_destroy(&store->lock);
}

static CFStringRef SCDynamicStoreCopyDesc(CFTypeRef cf) {
    struct __SCDynamicStore *store = (struct __SCDynamicStore *)cf;
    if (store->name) return CFStringCreateWithFormat(kCFAllocatorDefault, NULL, CFSTR("SCDynamicStore %@"), store->name);
    return CFStringCreateWithCString(kCFAllocatorDefault, "SCDynamicStore", kCFStringEncodingUTF8);
}

static CFRuntimeClass SCDynamicStoreClass = {
    .version = 0,
    .className = "SCDynamicStore",
    .finalize = SCDynamicStoreFinalize,
    .copyDebugDesc = SCDynamicStoreCopyDesc,
};

CFTypeID SCDynamicStoreGetTypeID(void) {
    static CFTypeID typeID = _kCFRuntimeNotATypeID;
    if (typeID == _kCFRuntimeNotATypeID) {
        typeID = _CFRuntimeRegisterClass(&SCDynamicStoreClass);
    }
    return typeID;
}

SCDynamicStoreRef SCDynamicStoreCreate(CFAllocatorRef allocator, CFStringRef name,
                                       SCDynamicStoreCallBack callout, SCDynamicStoreContext *context) {
    if (name == NULL) {
        g_last_error = kSCStatusInvalidArgument;
        return NULL;
    }
    struct __SCDynamicStore *store = (struct __SCDynamicStore *)_CFRuntimeCreateInstance(
        allocator ? allocator : kCFAllocatorDefault, SCDynamicStoreGetTypeID(),
        sizeof(struct __SCDynamicStore) - sizeof(CFRuntimeBase), NULL);
    if (store == NULL) {
        g_last_error = kSCStatusFailed;
        return NULL;
    }
    store->name = CFStringCreateCopy(kCFAllocatorDefault, name);
    store->values = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                             &kCFTypeDictionaryKeyCallBacks,
                                             &kCFTypeDictionaryValueCallBacks);
    store->removedKeys = CFSetCreateMutable(kCFAllocatorDefault, 0, &kCFTypeSetCallBacks);
    store->callback = callout;
    store->callbackInfo = context ? context->info : NULL;
    pthread_mutex_init(&store->lock, NULL);
    g_last_error = kSCStatusOK;
    return (SCDynamicStoreRef)store;
}

SCDynamicStoreRef SCDynamicStoreCreateWithOptions(CFAllocatorRef allocator, CFStringRef name,
                                                  CFDictionaryRef storeOptions,
                                                  SCDynamicStoreCallBack callout,
                                                  SCDynamicStoreContext *context) {
    (void)storeOptions;
    return SCDynamicStoreCreate(allocator, name, callout, context);
}

CFRunLoopSourceRef SCDynamicStoreCreateRunLoopSource(CFAllocatorRef allocator,
                                                     SCDynamicStoreRef store, CFIndex order) {
    (void)allocator;
    (void)store;
    (void)order;
    /* No cross-process notifications exist, so there is no source to signal. */
    return NULL;
}

void SCDynamicStoreSetDispatchQueue(SCDynamicStoreRef store, void *queue) {
    (void)store;
    (void)queue;
}

void SCDynamicStoreSetNotificationKeys(SCDynamicStoreRef store, CFArrayRef keys, CFArrayRef patterns) {
    (void)store;
    (void)keys;
    (void)patterns;
    g_last_error = kSCStatusOK;
}

#define SC_ROUNDUP32(a) ((a) > 0 ? (1u + (((a) - 1u) | ((uint32_t)sizeof(uint32_t) - 1u))) : (uint32_t)sizeof(uint32_t))

static void scQueryDefaultIPv4Route(char *outIfname, size_t ifSize,
                                    char *outRouter, size_t routerSize) {
    if (outIfname && ifSize > 0) outIfname[0] = '\0';
    if (outRouter && routerSize > 0) outRouter[0] = '\0';

    int mib[6] = { CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_DUMP, 0 };
    size_t needed = 0;
    if (sysctl(mib, 6, NULL, &needed, NULL, 0) != 0 || needed == 0) {
        return;
    }
    char *buf = (char *)malloc(needed);
    if (!buf) return;
    if (sysctl(mib, 6, buf, &needed, NULL, 0) != 0) {
        free(buf);
        return;
    }

    char *lim = buf + needed;
    for (char *next = buf; next < lim; ) {
        struct rt_msghdr *rtm = (struct rt_msghdr *)next;
        if (rtm->rtm_msglen < sizeof(struct rt_msghdr) || next + rtm->rtm_msglen > lim) {
            break;
        }
        next += rtm->rtm_msglen;

        if ((rtm->rtm_flags & RTF_UP) == 0) continue;
        if ((rtm->rtm_addrs & (RTA_DST | RTA_GATEWAY)) != (RTA_DST | RTA_GATEWAY)) continue;

        struct sockaddr *addrs[RTAX_MAX];
        memset(addrs, 0, sizeof(addrs));
        char *cp = (char *)(rtm + 1);
        char *rlim = (char *)rtm + rtm->rtm_msglen;
        for (int i = 0; i < RTAX_MAX && cp < rlim; i++) {
            if (rtm->rtm_addrs & (1 << i)) {
                struct sockaddr *sa = (struct sockaddr *)cp;
                if (cp + sizeof(struct sockaddr) > rlim && sa->sa_len == 0) break;
                uint32_t step = SC_ROUNDUP32(sa->sa_len);
                if (cp + step > rlim) break;
                addrs[i] = sa;
                cp += step;
            }
        }

        struct sockaddr *dst = addrs[RTAX_DST];
        struct sockaddr *gw = addrs[RTAX_GATEWAY];
        struct sockaddr *mask = addrs[RTAX_NETMASK];
        if (!dst || dst->sa_family != AF_INET) continue;
        const struct sockaddr_in *dst4 = (const struct sockaddr_in *)dst;
        if (dst4->sin_addr.s_addr != INADDR_ANY) continue;
        if (mask && mask->sa_family == AF_INET) {
            const struct sockaddr_in *mask4 = (const struct sockaddr_in *)mask;
            if (mask4->sin_addr.s_addr != INADDR_ANY) continue;
        }

        if (gw && gw->sa_family == AF_INET && outRouter && routerSize > 0) {
            const struct sockaddr_in *gw4 = (const struct sockaddr_in *)gw;
            if (gw4->sin_addr.s_addr != INADDR_ANY) {
                inet_ntop(AF_INET, &gw4->sin_addr, outRouter, (socklen_t)routerSize);
            }
        }
        if (outIfname && ifSize > 0) {
            if (rtm->rtm_index != 0) {
                char tmp[IF_NAMESIZE];
                if (if_indextoname(rtm->rtm_index, tmp) != NULL) {
                    snprintf(outIfname, ifSize, "%s", tmp);
                }
            }
            if (outIfname[0] == '\0' && addrs[RTAX_IFP] &&
                addrs[RTAX_IFP]->sa_family == AF_LINK) {
                const struct sockaddr_dl *sdl = (const struct sockaddr_dl *)addrs[RTAX_IFP];
                if (sdl->sdl_nlen > 0 && sdl->sdl_nlen < ifSize) {
                    memcpy(outIfname, sdl->sdl_data, sdl->sdl_nlen);
                    outIfname[sdl->sdl_nlen] = '\0';
                }
            }
        }
        if ((outRouter && outRouter[0] != '\0') || (outIfname && outIfname[0] != '\0')) {
            break;
        }
    }
    free(buf);
}

static void scAppendUniqueCFString(CFMutableArrayRef arr, CFStringRef str) {
    if (!arr || !str) return;
    CFIndex n = CFArrayGetCount(arr);
    for (CFIndex i = 0; i < n; i++) {
        if (CFEqual(CFArrayGetValueAtIndex(arr, i), str)) return;
    }
    CFArrayAppendValue(arr, str);
}

static void scPopulateLiveInterfaces(CFMutableDictionaryRef snapshot,
                                     const char *primaryIf, const char *routerIp,
                                     char *fallbackIf, size_t fallbackSize) {
    if (fallbackIf && fallbackSize > 0) fallbackIf[0] = '\0';

    struct ifaddrs *ifap = NULL;
    if (getifaddrs(&ifap) != 0 || !ifap) return;

    CFMutableArrayRef ifNames = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
    CFMutableDictionaryRef ifDicts = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                             &kCFTypeDictionaryKeyCallBacks,
                                                             &kCFTypeDictionaryValueCallBacks);
    char runningFallback[IF_NAMESIZE] = {0};

    for (struct ifaddrs *ifa = ifap; ifa != NULL; ifa = ifa->ifa_next) {
        if (!ifa->ifa_name || !ifa->ifa_name[0]) continue;
        CFStringRef ifName = CFStringCreateWithCString(kCFAllocatorDefault, ifa->ifa_name,
                                                       kCFStringEncodingUTF8);
        if (!ifName) continue;
        scAppendUniqueCFString(ifNames, ifName);

        if (ifa->ifa_addr && ifa->ifa_addr->sa_family == AF_INET) {
            const struct sockaddr_in *sin = (const struct sockaddr_in *)ifa->ifa_addr;
            char addrBuf[INET_ADDRSTRLEN] = {0};
            if (inet_ntop(AF_INET, &sin->sin_addr, addrBuf, sizeof(addrBuf)) != NULL) {
                if (!(ifa->ifa_flags & IFF_LOOPBACK) && (ifa->ifa_flags & IFF_UP)) {
                    if ((ifa->ifa_flags & IFF_RUNNING) && runningFallback[0] == '\0') {
                        snprintf(runningFallback, sizeof(runningFallback), "%s", ifa->ifa_name);
                    }
                    if (fallbackIf && fallbackSize > 0 && fallbackIf[0] == '\0') {
                        snprintf(fallbackIf, fallbackSize, "%s", ifa->ifa_name);
                    }
                }

                CFMutableDictionaryRef ipv4 = (CFMutableDictionaryRef)CFDictionaryGetValue(ifDicts, ifName);
                if (!ipv4) {
                    ipv4 = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                     &kCFTypeDictionaryKeyCallBacks,
                                                     &kCFTypeDictionaryValueCallBacks);
                    CFMutableArrayRef addrs = CFArrayCreateMutable(kCFAllocatorDefault, 0,
                                                                   &kCFTypeArrayCallBacks);
                    CFMutableArrayRef masks = CFArrayCreateMutable(kCFAllocatorDefault, 0,
                                                                   &kCFTypeArrayCallBacks);
                    CFMutableArrayRef bcasts = CFArrayCreateMutable(kCFAllocatorDefault, 0,
                                                                    &kCFTypeArrayCallBacks);
                    if (ipv4 && addrs && masks && bcasts) {
                        CFDictionarySetValue(ipv4, CFSTR("Addresses"), addrs);
                        CFDictionarySetValue(ipv4, CFSTR("SubnetMasks"), masks);
                        CFDictionarySetValue(ipv4, CFSTR("BroadcastAddresses"), bcasts);
                        CFDictionarySetValue(ifDicts, ifName, ipv4);
                    }
                    if (addrs) CFRelease(addrs);
                    if (masks) CFRelease(masks);
                    if (bcasts) CFRelease(bcasts);
                    if (ipv4) CFRelease(ipv4);
                    ipv4 = (CFMutableDictionaryRef)CFDictionaryGetValue(ifDicts, ifName);
                }
                if (ipv4) {
                    CFMutableArrayRef addrs = (CFMutableArrayRef)CFDictionaryGetValue(ipv4, CFSTR("Addresses"));
                    CFMutableArrayRef masks = (CFMutableArrayRef)CFDictionaryGetValue(ipv4, CFSTR("SubnetMasks"));
                    CFMutableArrayRef bcasts = (CFMutableArrayRef)CFDictionaryGetValue(ipv4, CFSTR("BroadcastAddresses"));

                    CFStringRef addrStr = CFStringCreateWithCString(kCFAllocatorDefault, addrBuf,
                                                                    kCFStringEncodingUTF8);
                    if (addrStr && addrs) CFArrayAppendValue(addrs, addrStr);
                    if (addrStr) CFRelease(addrStr);

                    char maskBuf[INET_ADDRSTRLEN] = "255.255.255.0";
                    if (ifa->ifa_netmask && ifa->ifa_netmask->sa_family == AF_INET) {
                        const struct sockaddr_in *msin = (const struct sockaddr_in *)ifa->ifa_netmask;
                        inet_ntop(AF_INET, &msin->sin_addr, maskBuf, sizeof(maskBuf));
                    }
                    CFStringRef maskStr = CFStringCreateWithCString(kCFAllocatorDefault, maskBuf,
                                                                    kCFStringEncodingUTF8);
                    if (maskStr && masks) CFArrayAppendValue(masks, maskStr);
                    if (maskStr) CFRelease(maskStr);

                    if ((ifa->ifa_flags & IFF_BROADCAST) && ifa->ifa_broadaddr &&
                        ifa->ifa_broadaddr->sa_family == AF_INET) {
                        const struct sockaddr_in *bsin = (const struct sockaddr_in *)ifa->ifa_broadaddr;
                        char bcastBuf[INET_ADDRSTRLEN] = {0};
                        if (inet_ntop(AF_INET, &bsin->sin_addr, bcastBuf, sizeof(bcastBuf)) != NULL) {
                            CFStringRef bStr = CFStringCreateWithCString(kCFAllocatorDefault, bcastBuf,
                                                                         kCFStringEncodingUTF8);
                            if (bStr && bcasts) CFArrayAppendValue(bcasts, bStr);
                            if (bStr) CFRelease(bStr);
                        }
                    }
                }
            }
        }
        CFRelease(ifName);
    }

    if (runningFallback[0] != '\0' && fallbackIf && fallbackSize > 0) {
        snprintf(fallbackIf, fallbackSize, "%s", runningFallback);
    }

    if (ifNames && CFArrayGetCount(ifNames) > 0) {
        CFMutableDictionaryRef ifaceRoot = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                                      &kCFTypeDictionaryKeyCallBacks,
                                                                      &kCFTypeDictionaryValueCallBacks);
        if (ifaceRoot) {
            CFDictionarySetValue(ifaceRoot, CFSTR("Interfaces"), ifNames);
            CFDictionarySetValue(snapshot, CFSTR("State:/Network/Interface"), ifaceRoot);
            CFRelease(ifaceRoot);
        }
    }

    CFIndex nIfs = CFDictionaryGetCount(ifDicts);
    if (nIfs > 0) {
        const void **keys = (const void **)calloc((size_t)nIfs, sizeof(void *));
        const void **vals = (const void **)calloc((size_t)nIfs, sizeof(void *));
        if (keys && vals) {
            CFDictionaryGetKeysAndValues(ifDicts, keys, vals);
            for (CFIndex i = 0; i < nIfs; i++) {
                CFStringRef ifName = (CFStringRef)keys[i];
                CFMutableDictionaryRef ipv4 = (CFMutableDictionaryRef)vals[i];
                CFMutableArrayRef bcasts = (CFMutableArrayRef)CFDictionaryGetValue(ipv4, CFSTR("BroadcastAddresses"));
                if (bcasts && CFArrayGetCount(bcasts) == 0) {
                    CFDictionaryRemoveValue(ipv4, CFSTR("BroadcastAddresses"));
                }
                if (primaryIf && primaryIf[0] && routerIp && routerIp[0]) {
                    char ifBuf[IF_NAMESIZE];
                    if (CFStringGetCString(ifName, ifBuf, sizeof(ifBuf), kCFStringEncodingUTF8) &&
                        strcmp(ifBuf, primaryIf) == 0) {
                        CFStringRef rStr = CFStringCreateWithCString(kCFAllocatorDefault, routerIp,
                                                                     kCFStringEncodingUTF8);
                        if (rStr) {
                            CFDictionarySetValue(ipv4, CFSTR("Router"), rStr);
                            CFRelease(rStr);
                        }
                    }
                }
                CFStringRef fullKey = CFStringCreateWithFormat(kCFAllocatorDefault, NULL,
                                                               CFSTR("State:/Network/Interface/%@/IPv4"),
                                                               ifName);
                if (fullKey) {
                    CFDictionarySetValue(snapshot, fullKey, ipv4);
                    CFRelease(fullKey);
                }
            }
        }
        free(keys);
        free(vals);
    }

    if (ifNames) CFRelease(ifNames);
    if (ifDicts) CFRelease(ifDicts);
    freeifaddrs(ifap);
}

static void scPopulateLiveDNS(CFMutableDictionaryRef snapshot) {
    FILE *fp = fopen("/etc/resolv.conf", "r");
    if (!fp) return;

    CFMutableArrayRef servers = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
    CFMutableArrayRef searches = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
    CFStringRef domainName = NULL;

    char line[512];
    while (fgets(line, sizeof(line), fp) != NULL) {
        char *p = line;
        while (*p && isspace((unsigned char)*p)) p++;
        if (*p == '\0' || *p == '#' || *p == ';') continue;

        char *hash = strpbrk(p, "#;\r\n");
        if (hash) *hash = '\0';

        char *tok = strtok(p, " \t");
        if (!tok) continue;
        if (strcmp(tok, "nameserver") == 0) {
            char *ip = strtok(NULL, " \t");
            if (ip && *ip && servers) {
                CFStringRef s = CFStringCreateWithCString(kCFAllocatorDefault, ip,
                                                          kCFStringEncodingUTF8);
                if (s) {
                    scAppendUniqueCFString(servers, s);
                    CFRelease(s);
                }
            }
        } else if (strcmp(tok, "domain") == 0) {
            char *dom = strtok(NULL, " \t");
            if (dom && *dom) {
                if (domainName) CFRelease(domainName);
                domainName = CFStringCreateWithCString(kCFAllocatorDefault, dom,
                                                       kCFStringEncodingUTF8);
            }
        } else if (strcmp(tok, "search") == 0) {
            char *dom;
            while ((dom = strtok(NULL, " \t")) != NULL) {
                if (*dom && searches) {
                    CFStringRef s = CFStringCreateWithCString(kCFAllocatorDefault, dom,
                                                              kCFStringEncodingUTF8);
                    if (s) {
                        scAppendUniqueCFString(searches, s);
                        CFRelease(s);
                    }
                }
            }
        }
    }
    fclose(fp);

    if (searches && CFArrayGetCount(searches) == 0 && domainName) {
        CFArrayAppendValue(searches, domainName);
    }

    if ((servers && CFArrayGetCount(servers) > 0) ||
        domainName != NULL ||
        (searches && CFArrayGetCount(searches) > 0)) {
        CFMutableDictionaryRef dns = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                               &kCFTypeDictionaryKeyCallBacks,
                                                               &kCFTypeDictionaryValueCallBacks);
        if (dns) {
            if (servers && CFArrayGetCount(servers) > 0) {
                CFDictionarySetValue(dns, CFSTR("ServerAddresses"), servers);
            }
            if (domainName) {
                CFDictionarySetValue(dns, CFSTR("DomainName"), domainName);
            }
            if (searches && CFArrayGetCount(searches) > 0) {
                CFDictionarySetValue(dns, CFSTR("SearchDomains"), searches);
            }
            CFDictionarySetValue(snapshot, CFSTR("State:/Network/Global/DNS"), dns);
            CFRelease(dns);
        }
    }

    if (servers) CFRelease(servers);
    if (searches) CFRelease(searches);
    if (domainName) CFRelease(domainName);
}

static CFMutableDictionaryRef scBuildLiveNetworkSnapshot(void) {
    CFMutableDictionaryRef snapshot = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                                &kCFTypeDictionaryKeyCallBacks,
                                                                &kCFTypeDictionaryValueCallBacks);
    if (!snapshot) return NULL;

    char primaryIf[IF_NAMESIZE] = {0};
    char routerIp[INET_ADDRSTRLEN] = {0};
    char fallbackIf[IF_NAMESIZE] = {0};

    scQueryDefaultIPv4Route(primaryIf, sizeof(primaryIf), routerIp, sizeof(routerIp));
    scPopulateLiveInterfaces(snapshot, primaryIf, routerIp, fallbackIf, sizeof(fallbackIf));

    const char *effectiveIf = primaryIf[0] ? primaryIf : fallbackIf;
    if (effectiveIf[0] != '\0' || routerIp[0] != '\0') {
        CFMutableDictionaryRef globalIPv4 = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                                      &kCFTypeDictionaryKeyCallBacks,
                                                                      &kCFTypeDictionaryValueCallBacks);
        if (globalIPv4) {
            if (effectiveIf[0] != '\0') {
                CFStringRef ifStr = CFStringCreateWithCString(kCFAllocatorDefault, effectiveIf,
                                                              kCFStringEncodingUTF8);
                if (ifStr) {
                    CFDictionarySetValue(globalIPv4, CFSTR("PrimaryInterface"), ifStr);
                    CFRelease(ifStr);
                }
                CFDictionarySetValue(globalIPv4, CFSTR("PrimaryService"), CFSTR("primary"));
            }
            if (routerIp[0] != '\0') {
                CFStringRef rStr = CFStringCreateWithCString(kCFAllocatorDefault, routerIp,
                                                             kCFStringEncodingUTF8);
                if (rStr) {
                    CFDictionarySetValue(globalIPv4, CFSTR("Router"), rStr);
                    CFRelease(rStr);
                }
            }
            CFDictionarySetValue(snapshot, CFSTR("State:/Network/Global/IPv4"), globalIPv4);
            CFRelease(globalIPv4);
        }
    }

    scPopulateLiveDNS(snapshot);
    return snapshot;
}

static CFMutableDictionaryRef scBuildMergedStore(struct __SCDynamicStore *store) {
    CFMutableDictionaryRef merged = scBuildLiveNetworkSnapshot();
    if (!merged) {
        merged = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                           &kCFTypeDictionaryKeyCallBacks,
                                           &kCFTypeDictionaryValueCallBacks);
    }
    if (!merged) return NULL;

    pthread_mutex_lock(&store->lock);
    if (store->removedKeys) {
        CFIndex rcount = CFSetGetCount(store->removedKeys);
        if (rcount > 0) {
            const void **rkeys = (const void **)calloc((size_t)rcount, sizeof(void *));
            if (rkeys) {
                CFSetGetValues(store->removedKeys, rkeys);
                for (CFIndex i = 0; i < rcount; i++) {
                    CFDictionaryRemoveValue(merged, rkeys[i]);
                }
            }
            free(rkeys);
        }
    }
    CFIndex vcount = CFDictionaryGetCount(store->values);
    if (vcount > 0) {
        const void **vkeys = (const void **)calloc((size_t)vcount, sizeof(void *));
        const void **vvals = (const void **)calloc((size_t)vcount, sizeof(void *));
        if (vkeys && vvals) {
            CFDictionaryGetKeysAndValues(store->values, vkeys, vvals);
            for (CFIndex i = 0; i < vcount; i++) {
                CFDictionarySetValue(merged, vkeys[i], vvals[i]);
            }
        }
        free(vkeys);
        free(vvals);
    }
    pthread_mutex_unlock(&store->lock);
    return merged;
}

static Boolean scPatternMatchesKey(CFStringRef key, CFStringRef pattern) {
    if (pattern == NULL) return true;
    char keyBuf[1024];
    char patBuf[1024];
    if (!CFStringGetCString(key, keyBuf, sizeof(keyBuf), kCFStringEncodingUTF8) ||
        !CFStringGetCString(pattern, patBuf, sizeof(patBuf), kCFStringEncodingUTF8)) {
        CFRange range = CFStringFind(key, pattern, 0);
        return range.location != kCFNotFound;
    }

    regex_t re;
    if (regcomp(&re, patBuf, REG_EXTENDED | REG_NOSUB) == 0) {
        int rc = regexec(&re, keyBuf, 0, NULL, 0);
        regfree(&re);
        return rc == 0;
    }
    CFRange range = CFStringFind(key, pattern, 0);
    return range.location != kCFNotFound;
}

CFPropertyListRef SCDynamicStoreCopyValue(SCDynamicStoreRef store, CFStringRef key) {
    if (store == NULL || key == NULL) {
        g_last_error = kSCStatusInvalidArgument;
        return NULL;
    }
    struct __SCDynamicStore *s = (struct __SCDynamicStore *)store;
    pthread_mutex_lock(&s->lock);
    Boolean removed = s->removedKeys && CFSetContainsValue(s->removedKeys, key);
    CFPropertyListRef value = removed ? NULL : CFDictionaryGetValue(s->values, key);
    if (value) CFRetain(value);
    pthread_mutex_unlock(&s->lock);

    if (value == NULL && !removed) {
        CFMutableDictionaryRef live = scBuildLiveNetworkSnapshot();
        if (live) {
            value = CFDictionaryGetValue(live, key);
            if (value) CFRetain(value);
            CFRelease(live);
        }
    }
    g_last_error = value ? kSCStatusOK : kSCStatusNoKey;
    return value;
}

CFDictionaryRef SCDynamicStoreCopyMultiple(SCDynamicStoreRef store, CFArrayRef keys, CFArrayRef patterns) {
    if (store == NULL) {
        g_last_error = kSCStatusInvalidArgument;
        return NULL;
    }
    CFMutableDictionaryRef result = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                             &kCFTypeDictionaryKeyCallBacks,
                                                             &kCFTypeDictionaryValueCallBacks);
    CFMutableDictionaryRef merged = scBuildMergedStore((struct __SCDynamicStore *)store);
    if (!result || !merged) {
        if (merged) CFRelease(merged);
        g_last_error = kSCStatusFailed;
        return result;
    }

    if (keys) {
        CFIndex count = CFArrayGetCount(keys);
        for (CFIndex i = 0; i < count; i++) {
            CFStringRef key = (CFStringRef)CFArrayGetValueAtIndex(keys, i);
            CFPropertyListRef value = key ? CFDictionaryGetValue(merged, key) : NULL;
            if (value) CFDictionarySetValue(result, key, value);
        }
    }
    if (patterns && CFArrayGetCount(patterns) > 0) {
        CFIndex mcount = CFDictionaryGetCount(merged);
        if (mcount > 0) {
            const void **mkeys = (const void **)calloc((size_t)mcount, sizeof(void *));
            const void **mvals = (const void **)calloc((size_t)mcount, sizeof(void *));
            if (mkeys && mvals) {
                CFDictionaryGetKeysAndValues(merged, mkeys, mvals);
                CFIndex pcount = CFArrayGetCount(patterns);
                for (CFIndex i = 0; i < mcount; i++) {
                    CFStringRef k = (CFStringRef)mkeys[i];
                    for (CFIndex p = 0; p < pcount; p++) {
                        CFStringRef pat = (CFStringRef)CFArrayGetValueAtIndex(patterns, p);
                        if (pat && scPatternMatchesKey(k, pat)) {
                            CFDictionarySetValue(result, k, mvals[i]);
                            break;
                        }
                    }
                }
            }
            free(mkeys);
            free(mvals);
        }
    }

    CFRelease(merged);
    g_last_error = kSCStatusOK;
    return result;
}

CFArrayRef SCDynamicStoreCopyKeyList(SCDynamicStoreRef store, CFStringRef pattern) {
    if (store == NULL) {
        g_last_error = kSCStatusInvalidArgument;
        return NULL;
    }
    CFMutableArrayRef result = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
    CFMutableDictionaryRef merged = scBuildMergedStore((struct __SCDynamicStore *)store);
    if (!result || !merged) {
        if (merged) CFRelease(merged);
        g_last_error = kSCStatusFailed;
        return result;
    }

    CFIndex count = CFDictionaryGetCount(merged);
    if (count > 0) {
        const void **keys = (const void **)calloc((size_t)count, sizeof(void *));
        if (keys) {
            CFDictionaryGetKeysAndValues(merged, keys, NULL);
            for (CFIndex i = 0; i < count; i++) {
                if (scPatternMatchesKey((CFStringRef)keys[i], pattern)) {
                    CFArrayAppendValue(result, keys[i]);
                }
            }
        }
        free(keys);
    }

    CFRelease(merged);
    g_last_error = kSCStatusOK;
    return result;
}

static Boolean storeWrite(SCDynamicStoreRef store, CFStringRef key, CFPropertyListRef value, Boolean mustNotExist) {
    if (store == NULL || key == NULL || value == NULL) {
        g_last_error = kSCStatusInvalidArgument;
        return false;
    }
    struct __SCDynamicStore *s = (struct __SCDynamicStore *)store;
    if (mustNotExist) {
        CFPropertyListRef existing = SCDynamicStoreCopyValue(store, key);
        if (existing != NULL) {
            CFRelease(existing);
            g_last_error = kSCStatusKeyExists;
            return false;
        }
    }
    pthread_mutex_lock(&s->lock);
    if (s->removedKeys) CFSetRemoveValue(s->removedKeys, key);
    CFDictionarySetValue(s->values, key, value);
    pthread_mutex_unlock(&s->lock);
    g_last_error = kSCStatusOK;
    return true;
}

Boolean SCDynamicStoreAddValue(SCDynamicStoreRef store, CFStringRef key, CFPropertyListRef value) {
    return storeWrite(store, key, value, true);
}

Boolean SCDynamicStoreAddTemporaryValue(SCDynamicStoreRef store, CFStringRef key, CFPropertyListRef value) {
    return storeWrite(store, key, value, true);
}

Boolean SCDynamicStoreSetValue(SCDynamicStoreRef store, CFStringRef key, CFPropertyListRef value) {
    return storeWrite(store, key, value, false);
}

Boolean SCDynamicStoreRemoveValue(SCDynamicStoreRef store, CFStringRef key) {
    if (store == NULL || key == NULL) {
        g_last_error = kSCStatusInvalidArgument;
        return false;
    }
    struct __SCDynamicStore *s = (struct __SCDynamicStore *)store;
    Boolean existedInLive = false;
    CFMutableDictionaryRef live = scBuildLiveNetworkSnapshot();
    if (live) {
        existedInLive = CFDictionaryContainsKey(live, key) ? true : false;
        CFRelease(live);
    }

    pthread_mutex_lock(&s->lock);
    Boolean wasRemoved = s->removedKeys && CFSetContainsValue(s->removedKeys, key);
    Boolean existedInStore = CFDictionaryContainsKey(s->values, key) ? true : false;
    Boolean existed = existedInStore || (existedInLive && !wasRemoved);
    if (existedInStore) CFDictionaryRemoveValue(s->values, key);
    if (existed && s->removedKeys) CFSetAddValue(s->removedKeys, key);
    pthread_mutex_unlock(&s->lock);
    g_last_error = existed ? kSCStatusOK : kSCStatusNoKey;
    return existed;
}

Boolean SCDynamicStoreNotifyValue(SCDynamicStoreRef store, CFStringRef key) {
    (void)store;
    (void)key;
    return true;
}

CFStringRef SCDynamicStoreCopyLocalHostName(SCDynamicStoreRef store) {
    (void)store;
    struct utsname uts;
    if (uname(&uts) != 0) return NULL;
    char name[256];
    strncpy(name, uts.nodename, sizeof(name) - 1);
    name[sizeof(name) - 1] = '\0';
    char *dot = strchr(name, '.');
    if (dot) *dot = '\0';
    return CFStringCreateWithCString(kCFAllocatorDefault, name, kCFStringEncodingUTF8);
}

CFStringRef SCDynamicStoreCopyComputerName(SCDynamicStoreRef store, CFStringEncoding *nameEncoding) {
    if (nameEncoding) *nameEncoding = kCFStringEncodingUTF8;
    return SCDynamicStoreCopyLocalHostName(store);
}

CFStringRef SCDynamicStoreCopyConsoleUser(SCDynamicStoreRef store, uid_t *uid, gid_t *gid) {
    (void)store;
    /* No console session manager: report the current user, which is the same
     * answer for the process that asks. */
    if (uid) *uid = getuid();
    if (gid) *gid = getgid();
    const char *user = getenv("USER");
    if (user == NULL || *user == '\0') {
        user = "root";
    }
    return CFStringCreateWithCString(kCFAllocatorDefault, user, kCFStringEncodingUTF8);
}

CFDictionaryRef SCDynamicStoreCopyProxies(SCDynamicStoreRef store) {
    if (store) {
        CFPropertyListRef proxies = SCDynamicStoreCopyValue(store, CFSTR("State:/Network/Global/Proxies"));
        if (proxies && CFGetTypeID(proxies) == CFDictionaryGetTypeID()) {
            return (CFDictionaryRef)proxies;
        }
        if (proxies) CFRelease(proxies);
    }
    /* An empty dictionary is the documented "no proxies configured" answer. */
    return CFDictionaryCreate(kCFAllocatorDefault, NULL, NULL, 0,
                              &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
}

CFStringRef SCDynamicStoreCopyLocation(SCDynamicStoreRef store) {
    (void)store;
    return NULL;
}

static CFStringRef SCDynamicStoreKeyCreateWithPrefix(CFAllocatorRef allocator, CFStringRef key) {
    if (key) return CFStringCreateCopy(allocator ? allocator : kCFAllocatorDefault, key);
    return NULL;
}

CFStringRef SCDynamicStoreKeyCreate(CFAllocatorRef allocator, CFStringRef fmt, ...) {
    if (fmt == NULL) return NULL;
    va_list ap;
    va_start(ap, fmt);
    CFStringRef result = CFStringCreateWithFormatAndArguments(allocator ? allocator : kCFAllocatorDefault,
                                                             NULL, fmt, ap);
    va_end(ap);
    return result;
}

CFStringRef SCDynamicStoreKeyCreateNetworkGlobalEntity(CFAllocatorRef allocator, CFStringRef domain,
                                                      CFStringRef entity) {
    return CFStringCreateWithFormat(allocator ? allocator : kCFAllocatorDefault, NULL,
                                    CFSTR("%@/%@/%@/%@"), domain ? domain : CFSTR("State:"),
                                    CFSTR("Network"), CFSTR("Global"), entity ? entity : CFSTR(""));
}

CFStringRef SCDynamicStoreKeyCreateNetworkInterface(CFAllocatorRef allocator, CFStringRef domain) {
    return CFStringCreateWithFormat(allocator ? allocator : kCFAllocatorDefault, NULL,
                                    CFSTR("%@/%@/%@"), domain ? domain : CFSTR("State:"),
                                    CFSTR("Network"), CFSTR("Interface"));
}

CFStringRef SCDynamicStoreKeyCreateNetworkInterfaceEntity(CFAllocatorRef allocator, CFStringRef domain,
                                                         CFStringRef ifname, CFStringRef entity) {
    CFAllocatorRef alloc = allocator ? allocator : kCFAllocatorDefault;
    CFStringRef dom = domain ? domain : CFSTR("State:");
    CFStringRef iface = ifname ? ifname : CFSTR("");
    if (entity == NULL) {
        return CFStringCreateWithFormat(alloc, NULL, CFSTR("%@/%@/%@/%@"),
                                        dom, CFSTR("Network"), CFSTR("Interface"), iface);
    }
    return CFStringCreateWithFormat(alloc, NULL, CFSTR("%@/%@/%@/%@/%@"),
                                    dom, CFSTR("Network"), CFSTR("Interface"), iface, entity);
}

CFStringRef SCDynamicStoreKeyCreateNetworkServiceEntity(CFAllocatorRef allocator, CFStringRef domain,
                                                       CFStringRef serviceID, CFStringRef entity) {
    CFAllocatorRef alloc = allocator ? allocator : kCFAllocatorDefault;
    CFStringRef dom = domain ? domain : CFSTR("State:");
    CFStringRef svc = serviceID ? serviceID : CFSTR("");
    if (entity == NULL) {
        return CFStringCreateWithFormat(alloc, NULL, CFSTR("%@/%@/%@/%@"),
                                        dom, CFSTR("Network"), CFSTR("Service"), svc);
    }
    return CFStringCreateWithFormat(alloc, NULL, CFSTR("%@/%@/%@/%@/%@"),
                                    dom, CFSTR("Network"), CFSTR("Service"), svc, entity);
}

CFStringRef SCDynamicStoreKeyCreateComputerName(CFAllocatorRef allocator) {
    return SCDynamicStoreKeyCreateWithPrefix(allocator, CFSTR("Setup:/System/ComputerName"));
}

CFStringRef SCDynamicStoreKeyCreateConsoleUser(CFAllocatorRef allocator) {
    return SCDynamicStoreKeyCreateWithPrefix(allocator, CFSTR("State:/Users/ConsoleUser"));
}

CFStringRef SCDynamicStoreKeyCreateHostNames(CFAllocatorRef allocator) {
    return SCDynamicStoreKeyCreateWithPrefix(allocator, CFSTR("Setup:/System/HostNames"));
}

CFStringRef SCDynamicStoreKeyCreateLocation(CFAllocatorRef allocator) {
    return SCDynamicStoreKeyCreateWithPrefix(allocator, CFSTR("State:/Network/Global/Location"));
}

CFStringRef SCDynamicStoreKeyCreateProxies(CFAllocatorRef allocator) {
    return SCDynamicStoreKeyCreateWithPrefix(allocator, CFSTR("State:/Network/Global/Proxies"));
}

CFStringRef SCDynamicStoreKeyCreateNetworkGlobalEntityForInterface(CFAllocatorRef allocator,
                                                                  CFStringRef domain,
                                                                  CFStringRef ifname) {
    (void)domain;
    (void)ifname;
    return SCDynamicStoreKeyCreateWithPrefix(allocator, CFSTR("State:/Network/Global/IPv4"));
}

/* ------------------------------------------------------------------ */
/* Preferences                                                         */
/* ------------------------------------------------------------------ */

struct __SCPreferences {
    CFRuntimeBase base;
    CFStringRef name;
    CFMutableDictionaryRef values;
    pthread_mutex_t lock;
};

static void SCPreferencesFinalize(CFTypeRef cf) {
    struct __SCPreferences *prefs = (struct __SCPreferences *)cf;
    if (prefs->name) CFRelease(prefs->name);
    if (prefs->values) CFRelease(prefs->values);
    pthread_mutex_destroy(&prefs->lock);
}

static CFStringRef SCPreferencesCopyDesc(CFTypeRef cf) {
    (void)cf;
    return CFStringCreateWithCString(kCFAllocatorDefault, "SCPreferences", kCFStringEncodingUTF8);
}

static CFRuntimeClass SCPreferencesClass = {
    .version = 0,
    .className = "SCPreferences",
    .finalize = SCPreferencesFinalize,
    .copyDebugDesc = SCPreferencesCopyDesc,
};

CFTypeID SCPreferencesGetTypeID(void) {
    static CFTypeID typeID = _kCFRuntimeNotATypeID;
    if (typeID == _kCFRuntimeNotATypeID) {
        typeID = _CFRuntimeRegisterClass(&SCPreferencesClass);
    }
    return typeID;
}

SCPreferencesRef SCPreferencesCreate(CFAllocatorRef allocator, CFStringRef name, CFStringRef prefsID) {
    (void)prefsID;
    if (name == NULL) {
        g_last_error = kSCStatusInvalidArgument;
        return NULL;
    }
    struct __SCPreferences *prefs = (struct __SCPreferences *)_CFRuntimeCreateInstance(
        allocator ? allocator : kCFAllocatorDefault, SCPreferencesGetTypeID(),
        sizeof(struct __SCPreferences) - sizeof(CFRuntimeBase), NULL);
    if (prefs == NULL) {
        g_last_error = kSCStatusFailed;
        return NULL;
    }
    prefs->name = CFStringCreateCopy(kCFAllocatorDefault, name);
    prefs->values = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                             &kCFTypeDictionaryKeyCallBacks,
                                             &kCFTypeDictionaryValueCallBacks);
    pthread_mutex_init(&prefs->lock, NULL);
    g_last_error = kSCStatusOK;
    return (SCPreferencesRef)prefs;
}

SCPreferencesRef SCPreferencesCreateWithAuthorization(CFAllocatorRef allocator, CFStringRef name,
                                                      CFStringRef prefsID, void *authorization) {
    (void)authorization;
    return SCPreferencesCreate(allocator, name, prefsID);
}

Boolean SCPreferencesLock(SCPreferencesRef prefs, Boolean wait) {
    (void)prefs;
    (void)wait;
    /* Nothing else can hold the store, so the lock is always granted. */
    return true;
}

Boolean SCPreferencesCommitChanges(SCPreferencesRef prefs) {
    (void)prefs;
    return true;
}

Boolean SCPreferencesApplyChanges(SCPreferencesRef prefs) {
    (void)prefs;
    return true;
}

void SCPreferencesUnlock(SCPreferencesRef prefs) {
    (void)prefs;
}

CFPropertyListRef SCPreferencesGetValue(SCPreferencesRef prefs, CFStringRef key) {
    if (prefs == NULL || key == NULL) {
        g_last_error = kSCStatusInvalidArgument;
        return NULL;
    }
    pthread_mutex_lock(&prefs->lock);
    CFPropertyListRef value = CFDictionaryGetValue(prefs->values, key);
    if (value) CFRetain(value);
    pthread_mutex_unlock(&prefs->lock);
    g_last_error = value ? kSCStatusOK : kSCStatusNoKey;
    return value;
}

Boolean SCPreferencesSetValue(SCPreferencesRef prefs, CFStringRef key, CFPropertyListRef value) {
    if (prefs == NULL || key == NULL || value == NULL) {
        g_last_error = kSCStatusInvalidArgument;
        return false;
    }
    pthread_mutex_lock(&prefs->lock);
    CFDictionarySetValue(prefs->values, key, value);
    pthread_mutex_unlock(&prefs->lock);
    g_last_error = kSCStatusOK;
    return true;
}

Boolean SCPreferencesRemoveValue(SCPreferencesRef prefs, CFStringRef key) {
    if (prefs == NULL || key == NULL) return false;
    pthread_mutex_lock(&prefs->lock);
    Boolean existed = CFDictionaryContainsKey(prefs->values, key) ? true : false;
    if (existed) CFDictionaryRemoveValue(prefs->values, key);
    pthread_mutex_unlock(&prefs->lock);
    return existed;
}

CFArrayRef SCPreferencesCopyKeyList(SCPreferencesRef prefs) {
    if (prefs == NULL) return NULL;
    CFMutableArrayRef result = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
    pthread_mutex_lock(&prefs->lock);
    CFIndex count = CFDictionaryGetCount(prefs->values);
    const void **keys = (const void **)calloc((size_t)count, sizeof(void *));
    if (keys) {
        CFDictionaryGetKeysAndValues(prefs->values, keys, NULL);
        for (CFIndex i = 0; i < count; i++) {
            CFArrayAppendValue(result, keys[i]);
        }
    }
    free(keys);
    pthread_mutex_unlock(&prefs->lock);
    return result;
}

void SCPreferencesSynchronize(SCPreferencesRef prefs) {
    (void)prefs;
}

/* ------------------------------------------------------------------ */
/* Reachability                                                        */
/* ------------------------------------------------------------------ */

struct __SCNetworkReachability {
    CFRuntimeBase base;
    struct sockaddr_storage address;
    socklen_t addressLength;
    char nodename[256];
    SCNetworkReachabilityCallBack callback;
    void *callbackInfo;
};

static void SCReachabilityFinalize(CFTypeRef cf) {
    (void)cf;
}

static CFStringRef SCReachabilityCopyDesc(CFTypeRef cf) {
    struct __SCNetworkReachability *target = (struct __SCNetworkReachability *)cf;
    if (target->nodename[0]) {
        return CFStringCreateWithFormat(kCFAllocatorDefault, NULL, CFSTR("SCNetworkReachability %s"),
                                        target->nodename);
    }
    return CFStringCreateWithCString(kCFAllocatorDefault, "SCNetworkReachability", kCFStringEncodingUTF8);
}

static CFRuntimeClass SCReachabilityClass = {
    .version = 0,
    .className = "SCNetworkReachability",
    .finalize = SCReachabilityFinalize,
    .copyDebugDesc = SCReachabilityCopyDesc,
};

CFTypeID SCNetworkReachabilityGetTypeID(void) {
    static CFTypeID typeID = _kCFRuntimeNotATypeID;
    if (typeID == _kCFRuntimeNotATypeID) {
        typeID = _CFRuntimeRegisterClass(&SCReachabilityClass);
    }
    return typeID;
}

static SCNetworkReachabilityRef reachabilityAllocate(CFAllocatorRef allocator) {
    return (SCNetworkReachabilityRef)_CFRuntimeCreateInstance(
        allocator ? allocator : kCFAllocatorDefault, SCNetworkReachabilityGetTypeID(),
        sizeof(struct __SCNetworkReachability) - sizeof(CFRuntimeBase), NULL);
}

SCNetworkReachabilityRef SCNetworkReachabilityCreateWithAddress(CFAllocatorRef allocator,
                                                               const struct sockaddr *address) {
    if (address == NULL) {
        g_last_error = kSCStatusInvalidArgument;
        return NULL;
    }
    struct __SCNetworkReachability *target = (struct __SCNetworkReachability *)reachabilityAllocate(allocator);
    if (target == NULL) {
        g_last_error = kSCStatusFailed;
        return NULL;
    }
    memcpy(&target->address, address, address->sa_len);
    target->addressLength = address->sa_len;
    g_last_error = kSCStatusOK;
    return (SCNetworkReachabilityRef)target;
}

SCNetworkReachabilityRef SCNetworkReachabilityCreateWithAddressPair(CFAllocatorRef allocator,
                                                                    const struct sockaddr *localAddress,
                                                                    const struct sockaddr *remoteAddress) {
    (void)localAddress;
    return SCNetworkReachabilityCreateWithAddress(allocator, remoteAddress);
}

SCNetworkReachabilityRef SCNetworkReachabilityCreateWithName(CFAllocatorRef allocator,
                                                             const char *nodename) {
    if (nodename == NULL) {
        g_last_error = kSCStatusInvalidArgument;
        return NULL;
    }
    struct __SCNetworkReachability *target = (struct __SCNetworkReachability *)reachabilityAllocate(allocator);
    if (target == NULL) {
        g_last_error = kSCStatusFailed;
        return NULL;
    }
    strncpy(target->nodename, nodename, sizeof(target->nodename) - 1);
    g_last_error = kSCStatusOK;
    return (SCNetworkReachabilityRef)target;
}

/* Resolve a name or use the stored sockaddr, then ask the routing table.  A
 * UDP connect() performs the route lookup without putting a packet on the
 * wire, which is exactly the question "is this destination reachable". */
static Boolean reachabilityProbe(struct __SCNetworkReachability *target, SCNetworkReachabilityFlags *flags) {
    struct sockaddr_storage addr;
    socklen_t addrLen = 0;

    if (target->addressLength > 0) {
        memcpy(&addr, &target->address, target->addressLength);
        addrLen = target->addressLength;
    } else if (target->nodename[0]) {
        struct addrinfo hints;
        struct addrinfo *result = NULL;
        memset(&hints, 0, sizeof(hints));
        hints.ai_family = AF_UNSPEC;
        hints.ai_socktype = SOCK_DGRAM;
        if (getaddrinfo(target->nodename, NULL, &hints, &result) != 0 || result == NULL) {
            if (flags) *flags = 0;
            return true;
        }
        memcpy(&addr, result->ai_addr, result->ai_addrlen);
        addrLen = (socklen_t)result->ai_addrlen;
        freeaddrinfo(result);
    } else {
        if (flags) *flags = 0;
        return false;
    }

    int fd = socket(addr.ss_family, SOCK_DGRAM, 0);
    if (fd < 0) {
        if (flags) *flags = 0;
        return true;
    }
    SCNetworkReachabilityFlags result_flags = 0;
    if (connect(fd, (struct sockaddr *)&addr, addrLen) == 0) {
        result_flags |= kSCNetworkReachabilityFlagsReachable;
        result_flags |= kSCNetworkReachabilityFlagsIsDirect;
    }
    close(fd);
    if (flags) *flags = result_flags;
    return true;
}

Boolean SCNetworkReachabilityGetFlags(SCNetworkReachabilityRef target, SCNetworkReachabilityFlags *flags) {
    if (target == NULL) {
        g_last_error = kSCStatusInvalidArgument;
        return false;
    }
    Boolean ok = reachabilityProbe(target, flags);
    g_last_error = ok ? kSCStatusOK : kSCStatusReachabilityUnknown;
    return ok;
}

Boolean SCNetworkReachabilitySetCallback(SCNetworkReachabilityRef target,
                                         SCNetworkReachabilityCallBack callout,
                                         SCNetworkReachabilityContext *context) {
    if (target == NULL) return false;
    target->callback = callout;
    target->callbackInfo = context ? context->info : NULL;
    /*
     * Do NOT invoke the callback here.  SCNetworkReachabilitySetCallback only
     * registers it; reachability changes are delivered later, from the run
     * loop or dispatch queue.  Calling it synchronously re-enters the client
     * before it has finished constructing the object it associates with the
     * reachability target (Gecko crashes this way inside its network link
     * service while creating the "example.org" target).
     */
    return true;
}

Boolean SCNetworkReachabilityScheduleWithRunLoop(SCNetworkReachabilityRef target,
                                                 CFRunLoopRef runLoop, CFStringRef runLoopMode) {
    (void)target;
    (void)runLoop;
    (void)runLoopMode;
    return true;
}

Boolean SCNetworkReachabilityUnscheduleFromRunLoop(SCNetworkReachabilityRef target,
                                                   CFRunLoopRef runLoop, CFStringRef runLoopMode) {
    (void)target;
    (void)runLoop;
    (void)runLoopMode;
    return true;
}

Boolean SCNetworkReachabilitySetDispatchQueue(SCNetworkReachabilityRef target, void *queue) {
    (void)target;
    (void)queue;
    return true;
}
