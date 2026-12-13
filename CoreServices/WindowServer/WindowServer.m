/*
 * Copyright (C) 2022-2025 Zoe Knox <zoe@pixin.net>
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

#define WINDOWSERVER 1

#import <Onyx2D/O2Context.h>
#import <Onyx2D/O2Surface.h>
#import <Onyx2D/O2Image.h>
#import <Onyx2D/O2ImageSource.h>
#import <AppKit/NSAttributedString.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSWindow.h>
#import <AppKit/NSProgressIndicator.h>
#import <AppKit/NSImageView.h>
#import <AppKit/NSGraphicsContext.h>
#import <objc/runtime.h>
#include <time.h>
#include <sys/stat.h>
#import "common.h"
#import "WindowServer.h"

#undef direction // defined in mach.h
#if defined(__linux__)
 #include <linux/input.h>
#endif
#include <poll.h>
extern void bootstrap_init(void);
#include <sys/param.h>
#include <sys/sysctl.h>
#include <sys/user.h>
#include <sys/proc_info.h>
/* proc_pidpath is provided by libsystem_kernel but not declared in this
 * SDK's sys/proc_info.h. */
int proc_pidpath(pid_t pid, char *buf, uint32_t buffersize);
#include <sys/shm.h>
#include <sys/ipc.h>
#include <signal.h>
#include <sys/wait.h>
#include <sys/time.h>
#include <sys/resource.h>

#include <launch.h>
#include <servers/bootstrap.h>

#import "rpc.h"
/* WindowServer RPC entry point, provided by libWindowServer on ravynOS. */
kern_return_t _windowServerRPC(void *data, size_t len, void *replyBuf, int *replyLen);
#include <errno.h>
/* Cross-process "this window has painted content" channel: WindowServer's
 * stderr only reaches the serial log, so dailydrivertest polls this file to
 * learn when a launched bundle is on screen before launching the next one. */
static void wsPaintedMarker(const char *bundleID) {
    if(bundleID == NULL || bundleID[0] == 0 || strcmp(bundleID, "unknown") == 0)
        return;
    int fd = open("/var/log/ws-painted.log", O_WRONLY | O_CREAT | O_APPEND, 0644);
    if(fd < 0) {
        char errbuf[96];
        int m = snprintf(errbuf, sizeof(errbuf), "[WS] painted-marker open failed errno %d\n", errno);
        if(m > 0)
            write(2, errbuf, (size_t)m);
        return;
    }
    char line[128];
    int n = snprintf(line, sizeof(line), "PAINTED %s\n", bundleID);
    ssize_t wr = write(fd, line, (size_t)n);
    if(wr < 0) {
        char errbuf[96];
        int m = snprintf(errbuf, sizeof(errbuf), "[WS] painted-marker write failed errno %d\n", errno);
        if(m > 0)
            write(2, errbuf, (size_t)m);
    } else
        fprintf(stderr, "[WS] MARK wrote %s\n", bundleID);
    close(fd);
}

/* Launch and activation bookkeeping in the same cross-process file channel as
 * the painted marker.  "The canonical macOS path is the same application" is
 * a claim about processes, not about paths: opening Filer.app and then
 * Finder.app must activate one process, never fork a second copy.  The guest
 * self test can only see that if WindowServer writes it down. */
static void wsAppMarker(const char *verb, const char *bundleID, pid_t pid) {
    if(bundleID == NULL || bundleID[0] == 0 || strcmp(bundleID, "unknown") == 0)
        return;
    int fd = open("/var/log/ws-apps.log", O_WRONLY | O_CREAT | O_APPEND, 0644);
    if(fd < 0)
        return;
    char line[160];
    int n = snprintf(line, sizeof(line), "%s %s %d\n", verb, bundleID, (int)pid);
    if(n > 0 && write(fd, line, (size_t)n) > 0)
        fprintf(stderr, "[WS] %s app=%s pid=%d\n", verb, bundleID, (int)pid);
    close(fd);
}

/* FreeBSD mmap hint flags the ravynOS sys/mman.h does not define. Both are
 * hints only, so 0 is the correct no-op value. */
#ifndef MAP_NOCORE
#define MAP_NOCORE 0
#endif
#ifndef MAP_NOSYNC
#define MAP_NOSYNC 0
#endif


/* This lock prevents other threads from messing with the graphics context while we
 * are in the rendering loop
 */
pthread_mutex_t renderLock;

/* Guards _sceneDirty/_damageRect: the mach service thread marks damage while the
 * render thread snapshots and clears it.  Never taken while renderLock is held in
 * the other order -- the render thread drops this lock before compositing.
 */
static pthread_mutex_t damageLock = PTHREAD_MUTEX_INITIALIZER;

/* Last menu archive received per bundle ID.  At login an app usually sends its
 * menu before SystemUIServer has registered, and the relay below drops it (the
 * NSLog is the only trace and NSLog never reaches the serial console).  The
 * menus are replayed from here when SUI registers -- see MSG_ID_PORT.  Only the
 * mach receive thread touches this, so it needs no lock. */
static NSMutableDictionary *stashedMenus = nil;

/* The apps dictionary is shared between the mach service thread (lookups on
 * every RPC), the kqueue thread (removeObjectForKey when a child exits) and
 * the shell thread (registration).  Concurrent NSMutableDictionary mutation
 * returns dangling pointers, so every access is serialised.  Held for the
 * whole RPC dispatch, because the handler uses the record after the lookup. */
static pthread_mutex_t appsLock;

/* Recursive: an RPC handler holds this across helpers (windowModify ->
 * updateClientWindowState -> notifyDock) that also take it. */
static void appsLockInit(void) {
    pthread_mutexattr_t attr;
    pthread_mutexattr_init(&attr);
    pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&appsLock, &attr);
    pthread_mutexattr_destroy(&attr);
}
static BOOL sInDrag = NO;
static WSWindowRecord *sDragWindow = nil;
/* The window the user is interactively resizing, if any.  A client that
 * re-sends its own (stale) frame while the user drags an edge must not be
 * allowed to fight the resize: the pointer owns the geometry until release. */
static WSWindowRecord *sResizeWindow = nil;

/* Paint bookkeeping.  A window announces itself with "[WS] PAINTED" once its
 * surface holds real content, so the screenshot harness can wait for the
 * window instead of guessing.  Window numbers are per app, so the key is
 * (pid, window number).  "flushed" means the client sent its window state
 * while the window was NORMAL, which happens right after it drew. */
#define WS_PAINT_MAX 128
typedef struct {
    pid_t pid;
    unsigned number;
    int flushed;
    int announced;
} WSPaintEntry;

static WSPaintEntry sPaintTable[WS_PAINT_MAX];
static int sPaintCount = 0;
static pthread_mutex_t sPaintLock = PTHREAD_MUTEX_INITIALIZER;

/* A window with real content has non-zero bytes somewhere.  Sampling a few
 * spots is enough and scanning the whole buffer every frame is not
 * affordable on a single-vCPU guest. */
static BOOL WSSurfaceHasContent(void *buf, size_t size) {
    unsigned char *px = (unsigned char *)buf;
    const int samples = 32;
    if(px == NULL || size < 4)
        return NO;
    size_t step = size / (size_t)samples;
    for(int i = 0; i < samples; i++) {
        size_t off = step * (size_t)i;
        if(off + 4 > size)
            off = size - 4;
        if(px[off] || px[off+1] || px[off+2] || px[off+3])
            return YES;
    }
    return NO;
}

/* The client flushed this window while it was NORMAL. */
static void WSPaintMarkFlushed(pid_t pid, unsigned number) {
    pthread_mutex_lock(&sPaintLock);
    for(int i = 0; i < sPaintCount; i++) {
        if(sPaintTable[i].pid == pid && sPaintTable[i].number == number) {
            sPaintTable[i].flushed = 1;
            pthread_mutex_unlock(&sPaintLock);
            return;
        }
    }
    if(sPaintCount < WS_PAINT_MAX) {
        sPaintTable[sPaintCount].pid = pid;
        sPaintTable[sPaintCount].number = number;
        sPaintTable[sPaintCount].flushed = 1;
        sPaintTable[sPaintCount].announced = 0;
        sPaintCount++;
    }
    pthread_mutex_unlock(&sPaintLock);
}

/* Did the client already flush this window while it was NORMAL? */
static BOOL WSPaintWasFlushed(pid_t pid, unsigned number) {
    BOOL flushed = NO;
    pthread_mutex_lock(&sPaintLock);
    for(int i = 0; i < sPaintCount; i++) {
        if(sPaintTable[i].pid == pid && sPaintTable[i].number == number) {
            flushed = sPaintTable[i].flushed ? YES : NO;
            break;
        }
    }
    pthread_mutex_unlock(&sPaintLock);
    return flushed;
}

/* Sticky version: has this window ever been announced as painted?  Activating
 * a window puts the frame the client last drew back on the screen, so an idle
 * client is not evidence that there is nothing to show.  Without this, a
 * second activation of an app that painted once and then went quiet (Filer,
 * whose window never repaints while it is behind others) announced nothing,
 * and the self test's wait for a fresh paint timed out for 180 s. */
static BOOL WSPaintWasAnnounced(pid_t pid, unsigned number) {
    BOOL announced = NO;
    pthread_mutex_lock(&sPaintLock);
    for(int i = 0; i < sPaintCount; i++) {
        if(sPaintTable[i].pid == pid && sPaintTable[i].number == number) {
            announced = sPaintTable[i].announced ? YES : NO;
            break;
        }
    }
    pthread_mutex_unlock(&sPaintLock);
    return announced;
}

static inline void WSAddRoundRectPath(O2ContextRef ctx, NSRect r, float radius) {
    float x = r.origin.x;
    float y = r.origin.y;
    float w = r.size.width;
    float h = r.size.height;
    if(radius * 2.0f > w) radius = w / 2.0f;
    if(radius * 2.0f > h) radius = h / 2.0f;
    O2ContextBeginPath(ctx);
    O2ContextMoveToPoint(ctx, x + radius, y);
    O2ContextAddArcToPoint(ctx, x + w, y, x + w, y + h, radius);
    O2ContextAddArcToPoint(ctx, x + w, y + h, x, y + h, radius);
    O2ContextAddArcToPoint(ctx, x, y + h, x, y, radius);
    O2ContextAddArcToPoint(ctx, x, y, x + w, y, radius);
    O2ContextClosePath(ctx);
}

static void WSDrawArrowCursor(O2ContextRef ctx, float x, float y) {
    O2ContextSaveGState(ctx);
    // Outer black outline: classic macOS arrow
    O2ContextBeginPath(ctx);
    O2ContextMoveToPoint(ctx, x, y);
    O2ContextAddLineToPoint(ctx, x, y - 17.0f);
    O2ContextAddLineToPoint(ctx, x + 4.5f, y - 13.0f);
    O2ContextAddLineToPoint(ctx, x + 7.5f, y - 19.0f);
    O2ContextAddLineToPoint(ctx, x + 10.0f, y - 18.0f);
    O2ContextAddLineToPoint(ctx, x + 7.0f, y - 12.0f);
    O2ContextAddLineToPoint(ctx, x + 12.0f, y - 12.0f);
    O2ContextClosePath(ctx);
    O2ContextSetRGBFillColor(ctx, 0.0f, 0.0f, 0.0f, 1.0f);
    O2ContextFillPath(ctx);

    // Inner crisp white arrow
    O2ContextBeginPath(ctx);
    O2ContextMoveToPoint(ctx, x + 1.0f, y - 2.0f);
    O2ContextAddLineToPoint(ctx, x + 1.0f, y - 14.5f);
    O2ContextAddLineToPoint(ctx, x + 4.5f, y - 11.5f);
    O2ContextAddLineToPoint(ctx, x + 7.5f, y - 17.5f);
    O2ContextAddLineToPoint(ctx, x + 8.5f, y - 16.5f);
    O2ContextAddLineToPoint(ctx, x + 5.5f, y - 11.0f);
    O2ContextAddLineToPoint(ctx, x + 10.0f, y - 11.0f);
    O2ContextClosePath(ctx);
    O2ContextSetRGBFillColor(ctx, 1.0f, 1.0f, 1.0f, 1.0f);
    O2ContextFillPath(ctx);
    O2ContextRestoreGState(ctx);
}

/* Damage box for the vector arrow above: its tip is at (x,y) and the body
 * extends +x and -y, so a box that only grew upward from the tip (which is
 * what the cursor used to be clipped to) erased the whole arrow. */
static NSRect WSCursorDamageRect(float x, float y) {
    return NSMakeRect(x - 1.0f, y - 21.0f, 15.0f, 23.0f);
}
@implementation WindowServer

static void notifyAppExited(mach_port_t port, pid_t pid, const char *bundleID, const char *path) {
    Message msg = {0};
    msg.header.msgh_remote_port = port;
    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    msg.header.msgh_id = MSG_ID_INLINE;
    msg.header.msgh_size = sizeof(msg) - sizeof(mach_msg_trailer_t);
    msg.code = CODE_APP_EXITED;
    msg.pid = pid;
    msg.len = strlen(path);
    strncpy(msg.data, path, PATH_MAX);
    strncpy(msg.bundleID, bundleID, sizeof(msg.bundleID));
    mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
            sizeof(msg) - sizeof(mach_msg_trailer_t),
            0, MACH_PORT_NULL, 100 /* ms timeout */, MACH_PORT_NULL);
}

/* Darwin's KERN_PROC_PATHNAME is a sysctl only the kernel exports; the
 * userspace equivalent is PROC_PIDPATHINFO under the same KERN_PROC root. */
static NSString *_pathForPID(pid_t pid) {
    char buf[PROC_PIDPATHINFO_MAXSIZE + 1];
    memset(buf, 0, sizeof(buf));
    int n = proc_pidpath(pid, buf, sizeof(buf) - 1);
    if(n <= 0) {
        NSLog(@"proc_pidpath(%d): failed (n=%d errno=%d)", pid, n, errno);
        /* An app that registers its port and then exits before we look it up
         * (ESRCH) is ordinary here, and every consumer of this path sends it as
         * a C string: -[NSString UTF8String] is NULL for nil, and that NULL
         * went straight into strncpy(msg.data, path, PATH_MAX) when a launched
         * app was announced to the Dock -- strnlen(NULL, PATH_MAX) killed the
         * WindowServer and took the Dock and the menu bar down with it.  An
         * unknown path is an empty path, not a NULL one. */
        return @"";
    }
    buf[n] = '\0';
    return [NSString stringWithCString:buf];
}

/* The kvm(3) equivalent of kvm_getprocs(kvm, KERN_PROC_PID, pid, &count):
 * sysctl() under the same root returns exactly one kinfo_proc for the pid. */
static struct kinfo_proc *_procForPID(pid_t pid) {
    static struct kinfo_proc kp;
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, pid };
    size_t len = sizeof(kp);

    memset(&kp, 0, sizeof(kp));
    if(sysctl(mib, 4, &kp, &len, NULL, 0) < 0 || len == 0)
        return NULL;
    if(kp.kp_proc.p_pid != pid)
        return NULL;
    return &kp;
}

/* Millisecond clock on the trace.  The console is shared and lagging, so the
 * only way to relate a server-side record to a click, or to a client-side
 * [NSLEVEL] line, is a stamp both sides print. */
static long WSNow_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long)ts.tv_sec * 1000L + ts.tv_nsec / 1000000L;
}

-init {
    ready = NO;
    logLevel = WS_ERROR;
    envp = NULL;
    curShell = LOADING;
    curApp = nil;
    curWindow = nil;
    pthread_mutex_init(&renderLock, NULL);
    appsLockInit();
    cursorHideCount = 0;

    write(2, "[WS] init starting\n", 19);
    if(bootstrap_port == MACH_PORT_NULL)
        bootstrap_init();
    kern_return_t kr;
    if((kr = bootstrap_check_in(bootstrap_port, WINDOWSERVER_SVC_NAME, &_servicePort)) != KERN_SUCCESS) {
        char errbuf[64];
        int n = snprintf(errbuf, sizeof(errbuf), "[WS] bootstrap_check_in failed: %d\n", kr);
        write(2, errbuf, n);
        mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &_servicePort);
        mach_port_insert_right(mach_task_self(), _servicePort, _servicePort, MACH_MSG_TYPE_MAKE_SEND);
    } else {
        write(2, "[WS] bootstrap_check_in OK\n", 27);
        /* check_in hands us the receive right only.  Add a send right under the
         * same name so that children forked from WindowServer inherit something
         * usable as RAVYN_WS_PORT (see CODE_OPEN_BUNDLE). */
        mach_port_insert_right(mach_task_self(), _servicePort, _servicePort, MACH_MSG_TYPE_MAKE_SEND);
    }
    mach_port_limits_t qlimits = {0};
    qlimits.mpl_qlimit = 128;
    mach_port_set_attributes(mach_task_self(), _servicePort, MACH_PORT_LIMITS_INFO,
                             (mach_port_info_t)&qlimits, sizeof(qlimits));

    _kq = kqueue();
    if(_kq < 0) {
        perror("kqueue");
        return nil;
    }


    displays = [NSMutableArray new];
    apps = [NSMutableDictionary new];
    pidApps = [NSMutableDictionary new];

    for(int i = 0; i < kCGNumReservedWindowLevels; ++i)
        _windows[i] = [NSMutableArray new];

    write(2, "[WS] creating WSInput\n", 22);
    input = [WSInput new];
    [input setLogLevel:logLevel];

    // Open the kernel's framebuffer character device, NOT /dev/console.
    //
    // /dev/console on ravynOS is the serial multiplexer (`makedev(0,0)`, see
    // the devfs console node): it accepts writes and carries them to the COM
    // port, but it implements no FBIOGTYPE/FBIO_GETLINEWIDTH ioctl and it is
    // not the GOP scanout memory.  The real framebuffer is published as
    // /dev/fb0 by `devfs_make_node(makedev(fb_major, FB0_MINOR), ...,
    // "fb0")` in bsd/dev/fb0.c, and tools/bootlab/init/fb_probe.c exists to
    // measure exactly that device (open, FBIOGTYPE, FBIO_GETLINEWIDTH, mmap,
    // and a store that QEMU's screendump can see).
    //
    // Opening /dev/console here meant the compositor could never be handed a
    // real scanout, which is why every boot produced an all-black 1024x768
    // screendump regardless of how far WindowServer got.
    write(2, "[WS] creating BSDFramebuffer\n", 29);
    fb = [BSDFramebuffer new];
    write(2, "[WS] calling openFramebuffer /dev/fb0\n", 38);
    if([fb openFramebuffer:"/dev/fb0"] < 0) {
        write(2, "[WS] openFramebuffer failed\n", 28);
        return nil;
    }
    write(2, "[WS] openFramebuffer returned OK\n", 33);
    _geometry = [fb geometry];
    [displays addObject:fb];

    write(2, "[WS] calling fb clear\n", 22);
    [fb clear];
    write(2, "[WS] fb clear returned\n", 23);
    // this is to keep our X,Y from leaving the screen bounds and eventually can be used to find
    // edges when there are multiple screens
    if(input) {
        [input setGeometry:_geometry];
        [input setPointerPos:NSMakePoint(_geometry.size.width / 2, _geometry.size.height / 2)];
    }

    ready = YES;
    return self;
}

-(void)dealloc {
    curShell = NONE;
    fb = nil;
    input = nil;
}

-(void)setLogLevel:(int)level {
    logLevel = level;
    if(input)
        [input setLogLevel:level];
}

-(void)setDebugLevel:(int)level subsystem:(char)sys {
    id obj = nil;
    switch(sys) {
        case 'i': obj = input; break;
    }
#if defined(__linux__)
     if(obj)
         [obj setDebugLevel:level];
#endif
}

-(BOOL)isReady {
    return ready;
}

-(O2BitmapContext *)context {
    return [fb context];
}

-(NSRect)geometry {
    return _geometry;
}

-(void)draw {
    return [fb draw];
}

-(WSDisplay *)displayWithID:(uint32_t)ID {
    for(int i = 0; i < [displays count]; ++i) {
        WSDisplay *d = [displays objectAtIndex:i];
        if([d getDisplayID] == ID)
            return d;
    }
    return nil;
}

-(BOOL)setUpEnviron:(uid_t)uid {
    struct passwd *pw = getpwuid(uid);
    if(!pw)
        return NO;
    int entries = 7;
    envp = malloc(sizeof(char *) * entries);
    asprintf(&envp[0], "HOME=%s", pw->pw_dir);
    asprintf(&envp[1], "SHELL=%s", pw->pw_shell);
    asprintf(&envp[2], "USER=%s", pw->pw_name);
    asprintf(&envp[3], "LOGNAME=%s", pw->pw_name);
    asprintf(&envp[4], "PATH=/opt/local/bin:/opt/local/sbin:/bin:/sbin:/usr/bin:/usr/sbin:/usr/local/bin:/usr/local/sbin");
    asprintf(&envp[6], "TERM=xterm");
    envp[entries - 1] = NULL;
    return YES;
}

-(void)freeEnviron {
    if(envp == NULL)
        return;

    while(*envp != NULL)
        free(*envp++);
    free(envp);
}

-(uint32_t)windowCreate:(struct wsRPCWindow *)data forApp:(WSAppRecord *)app {
    /* The style mask is what tells a 100x100 scratch window from a browser
     * window that failed to grow: same frame, very different mask. */
    fprintf(stderr, "[WS] t=%ld CREATE app=%s win=%u level=%d style=0x%x frame=%d,%d %dx%d\n",
        WSNow_ms(),
        ([[app bundleID] UTF8String] != NULL) ? (const char *)[[app bundleID] UTF8String] : "(nil)",
        (unsigned)data->windowID, (int)data->level, (unsigned)data->style,
        (int)data->x, (int)data->y, (int)data->w, (int)data->h);
    struct kinfo_proc *kp;

    if(data->state < 0 || data->state >= WIN_STATE_MAX) {
        NSLog(@"windowCreate called with invalid state");
        data->state = NORMAL;
    }

    if([app windowWithID:data->windowID] != nil) {
        /* Re-sent create after a lost reply: the window already exists, so
         * report it instead of failing the RPC, which would leave AppKit
         * with a nil window over a live server record that never paints. */
        return data->windowID;
    }

    WSWindowRecord *winrec = [WSWindowRecord new];
    winrec.app = app;
    winrec.number = data->windowID;
    winrec.state = data->state;
    winrec.styleMask = data->style;
    winrec.geometry = NSMakeRect(data->x, data->y, data->w, data->h); // FIXME: bounds check?
    if([app.bundleID isEqualToString:@"com.ravynos.LoginWindow"])
        winrec.level = kCGOverlayWindowLevelKey;
    else if(data->level >= kCGMinimumWindowLevelKey && data->level <= kCGMaximumWindowLevelKey)
        winrec.level = data->level;
    int len = 0;
    while(len < (int)sizeof(data->title) && data->title[len] != '\0') ++len;
    winrec.title = [NSString stringWithCString:data->title length:len];
    winrec.icon = nil;

    /* A client that computes its frame from a not-yet-laid-out view can ask
     * for a nonsense size; mapping hundreds of MB of zeroed shm (and wrapping
     * it in an O2Surface) then hangs the server under TCG.  Treat such a
     * request as the smallest legal frame. */
    if(data->w <= 0 || data->h <= 0 || data->w > 8192 || data->h > 8192) {
        data->w = (data->w <= 0 || data->w > 8192) ? 1 : data->w;
        data->h = (data->h <= 0 || data->h > 8192) ? 1 : data->h;
        winrec.geometry = NSMakeRect(data->x, data->y, data->w, data->h);
    }
    winrec.shmPath = [NSString stringWithFormat:@"/win_%u_%u", [app pid], winrec.number];
    winrec.bufSize = (size_t)4 * data->w * data->h;

    int shmfd = shm_open([winrec.shmPath cString], O_RDWR|O_CREAT, 0666);
    if(shmfd < 0) {
        NSLog(@"Cannot open shm fd: %s", strerror(errno));
        return 0;
    }

    if(ftruncate(shmfd, winrec.bufSize) < 0)
        NSLog(@"shmfd ftruncate failed: %s", strerror(errno));

    /* shm is already 0666, no need for fchown via failing sysctl */

    winrec.surfaceBuf = mmap(NULL, winrec.bufSize, PROT_WRITE|PROT_READ, MAP_SHARED|MAP_NOCORE, shmfd, 0);
    close(shmfd);

    if(winrec.surfaceBuf == MAP_FAILED) {
        winrec.bufSize = 0;
        NSLog(@"Cannot alloc surface memory! %s", strerror(errno));
        return 0;
    }
    winrec.surface = [[O2Surface alloc] initWithBytes:winrec.surfaceBuf width:data->w
            height:data->h bitsPerComponent:8 bytesPerRow:4*(data->w)
            colorSpace:[fb colorSpace]
            bitmapInfo:kCGBitmapByteOrderDefault|kCGImageAlphaPremultipliedFirst];
    winrec.frame = winrec.geometry;

    [app addWindow:winrec];
    [self addWindowByLevel:winrec];
    /* The app that creates a window becomes the active one so key events have
     * a destination; without this curApp stays nil until the Dock activates it.
     * Switching records alone is not enough: the app must be told it is
     * active (CODE_ACTIVATION_STATE), or Cocoa apps such as Gecko treat the
     * keyboard as belonging to an inactive window and drop every key. */
    if((curApp != app || curWindow != winrec) && winrec.state == NORMAL) {
        WSAppRecord *oldApp = curApp;
        curApp = app;
        curWindow = winrec;
        [self switchFromApp:oldApp toWindow:winrec];
    }
    if(logLevel >= WS_INFO)
        NSLog(@"windowCreate: success! %@", winrec);
    return winrec.number;
}

-(void)windowModify:(struct wsRPCWindow *)data forApp:(WSAppRecord *)app {
    fprintf(stderr, "[WS] t=%ld MODIFY app=%s win=%u level=%d state=%d frame=%d,%d %dx%d\n",
        WSNow_ms(),
        ([[app bundleID] UTF8String] != NULL) ? (const char *)[[app bundleID] UTF8String] : "(nil)",
        (unsigned)data->windowID, (int)data->level, (int)data->state,
        (int)data->x, (int)data->y, (int)data->w, (int)data->h);
    if(data->state < 0 || data->state >= WIN_STATE_MAX) {
        NSLog(@"windowModify called with invalid state");
        data->state = NORMAL;
    }

    WSWindowRecord *winrec = [app windowWithID:data->windowID];
    if(winrec == nil) {
        NSLog(@"windowModify: winrec is nil for windowID %llu", data->windowID);
        return;
    }
    int oldState = winrec.state;
    /* A client sends w==h==0 to mean "state/level/title changed, geometry did
     * not".  It cannot mean a real frame: windowCreate clamps to at least 1x1
     * and a MODIFY with a genuine zero size was always rejected here.  Honouring
     * the sentinel is what stops a state-only update from undoing a user drag. */
    BOOL geometryChanged = (data->w > 0 && data->h > 0);
    if(geometryChanged && (data->w > 8192 || data->h > 8192)) {
        /* Same bound as windowCreate: 4*w*h is computed below and an
         * overflowing or absurd frame used to shrink or wrap the mapping
         * while the geometry kept claiming the larger surface.  Reject
         * before touching state so a bad size cannot half-apply. */
        fprintf(stderr, "[WS] MODIFY-REJECT win=%u invalid size %dx%d\n",
            (unsigned)data->windowID, (int)data->w, (int)data->h);
        return;
    }
    winrec.state = data->state;
    winrec.styleMask = data->style;
    NSRect oldFrame = winrec.geometry;
    if(geometryChanged && (!sInDrag || winrec != sDragWindow) &&
       (sResizeWindow == nil || winrec != sResizeWindow)) {
        winrec.geometry = NSMakeRect(data->x, data->y, data->w, data->h);
    }
    if(!NSEqualSizes(winrec.geometry.size, oldFrame.size)) {
        /* The window resized, so its shared surface buffer has to be rebuilt at the
         * new size. Two things used to go wrong here and both left a live window
         * pointing at memory that was no longer mapped -- Onyx2D then faulted in the
         * middle of a drawImage span read:
         *   1) munmap() was called with the NEW bufSize (it had already been
         *      overwritten above), so shrinking only unmapped part of the old
         *      mapping and growing failed with EINVAL, leaking the old mapping.
         *   2) when the remap failed we bailed out early while winrec.surface still
         *      wrapped the buffer we had just unmapped; the next frame drew it.
         * So remember the OLD size for munmap(), and on any remap failure drop the
         * surface (NULL means "not drawable", which the draw loop already honours). */
        size_t oldBufSize = winrec.bufSize;
        int oldW = (int)oldFrame.size.width, oldH = (int)oldFrame.size.height;

        pthread_mutex_lock(&renderLock);
        winrec.bufSize = (size_t)4 * data->w * data->h;

        shm_unlink([winrec.shmPath cString]);
        int shmfd = shm_open([winrec.shmPath cString], O_RDWR|O_CREAT|O_EXCL, 0666);
        if(shmfd < 0)
            shmfd = shm_open([winrec.shmPath cString], O_RDWR|O_CREAT, 0666);
        if(shmfd < 0) {
            int err = errno;
            /* The old mapping is still live; put the size back so the next
             * unmap uses the allocation it was created with, and put the
             * frame back so drawing does not index the old surface with the
             * rejected geometry. */
            winrec.geometry = oldFrame;
            winrec.bufSize = oldBufSize;
            pthread_mutex_unlock(&renderLock);
            fprintf(stderr, "[WS] REMAP-FAIL win=%u %dx%d->%dx%d open errno=%d\n",
                (unsigned)data->windowID, oldW, oldH, (int)data->w, (int)data->h, err);
            NSLog(@"Cannot open shm fd: %s", strerror(errno));
            return;
        }

        if(ftruncate(shmfd, winrec.bufSize) < 0) {
            int err = errno;
            close(shmfd);
            /* The new mapping does not exist: the old surface wrapped memory we are
             * about to unmap, so it has to stop being reachable before that happens. */
            munmap(winrec.surfaceBuf, oldBufSize);
            winrec.surfaceBuf = NULL;
            winrec.surface = NULL;
            winrec.bufSize = 0;
            pthread_mutex_unlock(&renderLock);
            fprintf(stderr, "[WS] REMAP-FAIL win=%u %dx%d->%dx%d ftrunc errno=%d\n",
                (unsigned)data->windowID, oldW, oldH, (int)data->w, (int)data->h, err);
            NSLog(@"shmfd ftruncate failed: %s", strerror(errno));
            return;
        }

        if(winrec.surfaceBuf != NULL)
            munmap(winrec.surfaceBuf, oldBufSize);

        winrec.surfaceBuf = mmap(NULL, winrec.bufSize, PROT_WRITE|PROT_READ,
                MAP_SHARED|MAP_NOCORE, shmfd, 0);
        int mapErr = (winrec.surfaceBuf == MAP_FAILED) ? errno : 0;
        close(shmfd);

        if(winrec.surfaceBuf == MAP_FAILED) {
            /* No mapping: the OLD surface wrapped the region we just unmapped, so it
             * must not stay reachable -- drawing it is what faulted before. */
            winrec.surface = NULL;
            winrec.bufSize = 0;
            pthread_mutex_unlock(&renderLock);
            fprintf(stderr, "[WS] REMAP-FAIL win=%u %dx%d->%dx%d mmap errno=%d\n",
                (unsigned)data->windowID, oldW, oldH, (int)data->w, (int)data->h, mapErr);
            NSLog(@"Cannot alloc surface memory! %s", strerror(errno));
            return;
        }

        if(logLevel < WS_INFO)
            fprintf(stderr, "[WS] REMAP win=%u %dx%d->%dx%d buf=%llx size=%llx\n",
                (unsigned)data->windowID, oldW, oldH, (int)data->w, (int)data->h,
                (unsigned long long)(uintptr_t)winrec.surfaceBuf,
                (unsigned long long)winrec.bufSize);

        winrec.surface = [[O2Surface alloc] initWithBytes:winrec.surfaceBuf width:data->w
            height:data->h bitsPerComponent:8 bytesPerRow:4*(data->w)
            colorSpace:[fb colorSpace]
            bitmapInfo:kCGBitmapByteOrderDefault|kCGImageAlphaPremultipliedFirst];
        pthread_mutex_unlock(&renderLock);

        /* The surface is new memory of a new size: the previous frame holds
         * nothing usable for this rectangle, and a window that resizes
         * without a visibility transition (zoom, programmatic setFrame) does
         * not mark the scene dirty otherwise -- the zoomed window stayed
         * blank because the compositor kept its old damage. */
        if(oldW != (int)data->w || oldH != (int)data->h)
            [self markFullSceneDirty];
    }

    int len = 0;
    while(data->title[len] != '\0' && len < sizeof(data->title)) ++len;
    winrec.title = [NSString stringWithCString:data->title length:len];
    winrec.icon = nil;
    winrec.frame = winrec.geometry;

    if(![app.bundleID isEqualToString:@"com.ravynos.LoginWindow"]) {
        if(data->level >= kCGMinimumWindowLevelKey && data->level <= kCGMaximumWindowLevelKey
            && data->level != winrec.level) {
            [self removeWindowByLevel:winrec];
            winrec.level = data->level;
            [self addWindowByLevel:winrec];
        }
    }

    if(logLevel >= WS_INFO)
        NSLog(@"windowModify %@ win %@", app, winrec);

    /* A window that becomes visible again goes in front of the others: the
     * compositor draws the windows of a level in array order, so the last one
     * is the frontmost.  Only a window that just became visible (or one of
     * the active app) is moved: a background app that merely repaints must
     * not jump in front of the app the user is looking at. */
    if(winrec.state == NORMAL && oldState != NORMAL) {
        [self bringWindowToFront:winrec];
        if(app != nil && ![app skipSwitcher]) {
            WSAppRecord *oldApp = curApp;
            curApp = app;
            curWindow = winrec;
            [self switchFromApp:oldApp toWindow:winrec];
        }
        /* A hidden window has nothing in the scanout.  The per-window damage
         * rect is in AppKit's bottom-left coordinate space; when the window is
         * shown after a resize or a move, relying on that rect can leave the
         * entire window out of the composited frame.  Repaint the whole scene
         * on a visibility transition: it happens once per show, not per frame. */
        [self markFullSceneDirty];
    }
    /* A popup that stole curWindow on create (e.g. context menu) is going away:
     * restore focus to the frontmost visible normal-level window (nil if none)
     * so key routing survives menu dismissal. */
    if(winrec == curWindow && winrec.state != NORMAL) {
        WSWindowRecord *front = nil;
        for(int lvl = kCGNormalWindowLevelKey; lvl >= kCGNormalWindowLevelKey && front == nil; --lvl) {
            NSMutableArray *list = _windows[lvl];
            for(NSInteger i = (NSInteger)[list count] - 1; i >= 0; --i) {
                WSWindowRecord *w = [list objectAtIndex:i];
                if(w != winrec && w.state == NORMAL && w.app != nil) { front = w; break; }
            }
        }
        curWindow = front;
        if(front != nil) {
            WSAppRecord *oldApp = curApp;
            curApp = (WSAppRecord *)[front app];
            [self switchFromApp:oldApp toWindow:front];
        }
    }

    /* The client flushes its window (this very RPC) right after it drew, so
     * the window holds content even if every pixel is black. */
    if(winrec.state == NORMAL)
        WSPaintMarkFlushed((pid_t)[app pid], (unsigned)winrec.number);

    /* Anything a client can change through here (frame, level, state) changes
     * what the compositor must paint; without this mark a client repaint that
     * only moved/resized its window would leave the old pixels on screen. */
    [self markDamageRect:NSInsetRect(NSUnionRect(oldFrame, winrec.geometry), -16, -16)];

    if(oldState == MINIMIZED && winrec.state != MINIMIZED)
        [self notifyDock:data length:sizeof(struct wsRPCWindow) 
                withCode:CODE_WINDOW_STATE forApp:app];
}

-(void)addWindowByLevel:(WSWindowRecord *)window {
    if(window == nil) return;
    if(logLevel < WS_INFO) fprintf(stderr,"[WS] ADD win=%u lvl=%d frame=%d,%d %dx%d\n",
        (unsigned)window.number,(int)window.level,
        (int)window.frame.origin.x,(int)window.frame.origin.y,
        (int)window.frame.size.width,(int)window.frame.size.height);

    if(window.level < 0 || window.level >= kCGNumReservedWindowLevels) {
        /* A level outside the table means the window is invisible to hit-testing AND
         * drawing -- a silent no-op that is very hard to diagnose from the app side. */
        fprintf(stderr,"[WS] DROPPED window level=%d (table size %d)\n",
            (int)window.level, kCGNumReservedWindowLevels);
        return;
    }
    pthread_mutex_lock(&renderLock);
    [_windows[window.level] addObject:window];
    pthread_mutex_unlock(&renderLock);
    if(window.level == kCGNormalWindowLevelKey && window.app != nil) {
        const char *bid = [[window.app bundleID] UTF8String];
        fprintf(stderr, "[WS] t=%ld FRONT app=%s win=%u\n", WSNow_ms(), bid ? bid : "unknown", (unsigned)window.number);
        fflush(stderr);
    }
    [self markDamageRect:NSInsetRect(window.geometry, -16, -16)];
}

-(void)removeWindowByLevel:(WSWindowRecord *)window {
    if(window == nil) return;
    fprintf(stderr,"[WS] REM win=%u lvl=%d frame=%d,%d %dx%d\n",
        (unsigned)window.number,(int)window.level,
        (int)window.frame.origin.x,(int)window.frame.origin.y,
        (int)window.frame.size.width,(int)window.frame.size.height);

    if(window.level < 0 || window.level >= kCGNumReservedWindowLevels) {
        /* A level outside the table means the window is invisible to hit-testing AND
         * drawing -- a silent no-op that is very hard to diagnose from the app side. */
        fprintf(stderr,"[WS] DROPPED window level=%d (table size %d)\n",
            (int)window.level, kCGNumReservedWindowLevels);
        return;
    }
    pthread_mutex_lock(&renderLock);
    [_windows[window.level] removeObject:window];
    pthread_mutex_unlock(&renderLock);
    [self markDamageRect:NSInsetRect(window.geometry, -16, -16)];
}

-(void)removeWindowFromAllLevels:(WSWindowRecord *)window {
    const char *bid = (window.app && [window.app bundleID]) ? [[window.app bundleID] UTF8String] : "(nil)";
    fprintf(stderr,"[WS] DESTROY win=%u app=%s lvl=%d frame=%d,%d %dx%d\n",
        (unsigned)window.number, bid, (int)window.level,
        (int)window.frame.origin.x,(int)window.frame.origin.y,
        (int)window.frame.size.width,(int)window.frame.size.height);
    if(logLevel >= WS_INFO)
        NSLog(@"removeWindowFromAllLevels %@", window);
    fprintf(stderr,"[WS] REMALL win=%u app=%s lvl=%d\n",
        (unsigned)window.number, bid, (int)window.level);
    pthread_mutex_lock(&renderLock);
    for(int i = 0; i < kCGNumReservedWindowLevels; ++i)
        [_windows[i] removeObject:window];
    pthread_mutex_unlock(&renderLock);
    if(window != nil)
        [self markDamageRect:NSInsetRect(window.geometry, -16, -16)];
}

-(void)setShell:(int)shell {
    curShell = shell;
}

static void *shellSvcLoop(void *arg) {
    WindowServer *ws = (__bridge WindowServer *)arg;
    [ws launchShell:nil];
    return NULL;
}

-(void)launchShell:(id)object {
    int status;
    siginfo_t siginfo = {0};
    NSString *lwPath = nil;
    uid_t uid = 0;
    gid_t gid = 0;

    write(2, "[WS] launchShell entered\n", 25);
    while(curShell != NONE) {
        switch(curShell) {
            case LOADING: {
                static const char *candidates[] = {
                    "/System/Library/CoreServices/WindowServer.app/Contents/Resources/LoadingWindow.app/Contents/ravynOS/LoadingWindow",
                    "/System/Library/CoreServices/WindowServer.app/Contents/Resources/LoadingWindow.app/LoadingWindow",
                    NULL
                };
                const char *exec_path = NULL;
                for(int i = 0; candidates[i] != NULL; ++i) {
                    if(access(candidates[i], X_OK) == 0) {
                        exec_path = candidates[i];
                        break;
                    }
                }
                if(exec_path == NULL) {
                    write(2, "[WS] LoadingWindow not found\n", 29);
                    curShell = LOGINWINDOW;
                    break;
                }

                char msgbuf[256];
                int n = snprintf(msgbuf, sizeof(msgbuf), "[WS] spawning LoadingWindow at %s\n", exec_path);
                write(2, msgbuf, n);

                pid_t pid = fork();
                if(!pid) { // child
                    // Keep root permissions during early boot so Mach IPC succeeds
                    execl(exec_path, "LoadingWindow", (char *)0);
                    write(2, "[WS] execl LoadingWindow failed\n", 32);
                    exit(1);
                } else if(pid < 0) {
                    write(2, "[WS] LoadingWindow fork() failed\n", 33);
                    break;
                }

                n = snprintf(msgbuf, sizeof(msgbuf), "[WS] LoadingWindow spawned as PID %d, waiting\n", pid);
                write(2, msgbuf, n);
                int wret;
                while((wret = waitpid(pid, &status, 0)) < 0 && errno == EINTR) {}
                n = snprintf(msgbuf, sizeof(msgbuf), "[WS] LoadingWindow exited ret=%d status=%d errno=%d\n", wret, status, errno);
                write(2, msgbuf, n);
                if(WIFEXITED(status) && WEXITSTATUS(status) == 0)
                    curShell = LOGINWINDOW;
                break;
            }
            case LOGINWINDOW:
                // FIXME: can we use load_launchd_jobs_at_loginwindow_prompt() here?
                lwPath = [[NSBundle mainBundle] pathForResource:@"LoginWindow" ofType:@"app"];
                if(!lwPath) {
                    NSLog(@"missing LoginWindow.app!");
                    sleep(1);
                    break;
                }
                lwPath = [[NSBundle bundleWithPath:lwPath] executablePath];
                if(!lwPath) {
                    NSLog(@"missing LoginWindow.app!");
                    sleep(1);
                    break;
                }

                int fds[2];
                pipe(fds);
                pid_t pid = fork();
                if(!pid) { // child
                    close(fds[0]);
                    char fdbuf[12];
                    sprintf(fdbuf, "%d", fds[1]);
                    setuid(65534); // nobody
                    execle([lwPath UTF8String], [[lwPath lastPathComponent] UTF8String], fdbuf, NULL, NULL);
                    exit(1);
                } else {
                    /* While it's running, try to read creds from the pipe. Validate them and
                     * set uid if correct. Return error if not and continue
                     */
                    close(fds[1]);

                    fd_set readfds;
                    FD_ZERO(&readfds);
                    FD_SET(fds[0], &readfds);
                    struct timeval tv = {0, 100000};
                    char credbuf[64];
                    BOOL loggedIn = NO;

                    while(!loggedIn && waitpid(pid, &status, WEXITED|WNOHANG) == 0) {
                        FD_SET(fds[0], &readfds);
                        int ret = select(fds[0] + 1, &readfds, NULL, NULL, &tv);
                        switch(ret) {
                            case -1: perror("select");
                                     kill(pid, SIGTERM);
                                     close(fds[0]);
                                     break;
                            case 0: continue;
                        }
                        int bytes = read(fds[0], credbuf, sizeof(credbuf)); 
                        if(bytes <= 0) {
                            if(bytes == 0) {
                                kill(pid, SIGTERM);
                                close(fds[0]);
                                loggedIn = YES; /* fall through to cleanup */
                            }
                            continue;
                        }
                        credbuf[bytes - 1] = 0;
                        char *pass = &credbuf[strlen(credbuf) + 1];
                        if(pass > (credbuf + bytes)) {
                            NSLog(@"Malformed auth input");
                            continue;
                        }

                        struct passwd *pw = getpwnam(credbuf);
                        if(!pw) {
                            if(logLevel >= WS_WARNING)
                                NSLog(@"Bad username or password (%s)", credbuf);
                            write(fds[0], "FAIL", 5);
                            continue;
                        }
                        /* crypt() returns NULL for a setting it cannot use --
                         * notably "*" (locked) and the "!" prefix -- and
                         * strcmp(NULL, ...) would crash the login window. */
                        char *enc = NULL;
                        if(pw->pw_passwd != NULL && pw->pw_passwd[0] != 0 &&
                           pw->pw_passwd[0] != '*' && pw->pw_passwd[0] != '!')
                            enc = crypt(pass, pw->pw_passwd);
                        if(enc == NULL || strcmp(enc, pw->pw_passwd) != 0) {
                            if(logLevel >= WS_WARNING)
                                NSLog(@"Bad username or password (%s)", credbuf);
                            write(fds[0], "FAIL", 5);
                            continue;
                        }

                        // it must be valid since we got here!
                        uid = pw->pw_uid;
                        gid = pw->pw_gid;
                        write(fds[0], "AUTH", 5);
                        close(fds[0]);
                        close(fds[1]);
                        kill(pid, SIGTERM);
                        loggedIn = YES;
                    }

                    if(loggedIn && uid != 0) {
                        if(logLevel >= WS_WARNING)
                            NSLog(@"Logged in user %u:%u", uid, gid);
                        curShell = DESKTOP;
                    } else
                        NSLog(@"LoginWindow exited without authenticating");
                    break;
                }
                break;
            case DESKTOP: {
                static BOOL desktopLaunched = NO;
                if(!desktopLaunched) {
                    desktopLaunched = YES;
                    // Launch Filer
                    if(fork() == 0) {
                        char *argv[] = { "Filer", NULL };
                        char *envp[] = { "RAVYN_BUNDLE_ID=com.ravynos.Filer", NULL };
                        execve("/System/Library/CoreServices/Filer.app/Contents/ravynOS/Filer", argv, envp);
                        _exit(1);
                    }
                    // Launch Dock
                    if(fork() == 0) {
                        char *argv[] = { "Dock", NULL };
                        char *envp[] = { "RAVYN_BUNDLE_ID=com.ravynos.Dock", NULL };
                        execve("/System/Library/CoreServices/Dock.app/Contents/ravynOS/Dock", argv, envp);
                        _exit(1);
                    }
                    // Launch SystemUIServer
                    if(fork() == 0) {
                        char *argv[] = { "SystemUIServer", NULL };
                        char *envp[] = { "RAVYN_BUNDLE_ID=com.ravynos.SystemUIServer", NULL };
                        execve("/System/Library/CoreServices/WindowServer.app/Contents/Resources/SystemUIServer.app/Contents/ravynOS/SystemUIServer", argv, envp);
                        execve("/System/Library/CoreServices/WindowServer.app/Contents/Resources/SystemUIServer.app/SystemUIServer", argv, envp);
                        execve("/System/Library/CoreServices/SystemUIServer.app/Contents/ravynOS/SystemUIServer", argv, envp);
                        _exit(1);
                    }
                }
                sleep(60);
                continue;

            }
            break;
        }

    }
    [[NSThread currentThread] cancel];
}

-(void)performLogout:(uid_t)uid {
      WSAppRecord *app;

      NSString *cmd = [NSString stringWithFormat:
          @"/bin/launchctl remove com.apple.launchd.peruser.%d", uid];
      system([cmd UTF8String]);

      NSEnumerator *appEnum = [apps objectEnumerator];
      while((app = [appEnum nextObject]) != nil)
          kill(app.pid, SIGTERM);
}

/*
 * KEEP THIS RUN LOOP EFFICIENT! It is called every frame to render the entire screen contents.
 */
#define _cursor_height 24
/* Pending bundle launches.  Several clients ask for apps at once (the Dock,
 * the self test, Filer) and the single slot that used to hold the request
 * dropped all but the last one, so those apps never launched.  A small FIFO
 * keeps every request.  The spawn itself happens in the main loop with no
 * lock held: a child forked from a locked section inherits the locked mutex
 * and never completes its launch handshake. */
typedef struct {
    char path[1024];
    char name[256];
    char bundleID[256];
    char args[16][256];
    int argc;
} PendingBundleItem;

#define WS_PENDING_QUEUE_SIZE 32
static PendingBundleItem _pendingQueue[WS_PENDING_QUEUE_SIZE];
static int _pendingHead = 0;
static int _pendingTail = 0;
static int _pendingCount = 0;
static pthread_mutex_t _pendingLock = PTHREAD_MUTEX_INITIALIZER;

/* Resolve a bundle's executable the way the desktop stage does:
 * Contents/ravynOS/<name>, Contents/MacOS/<name> or <bundle>/<name>. */
-(BOOL)resolveBundleExecutable:(NSString *)bundlePath into:(char *)out size:(size_t)size {
    NSBundle *bundle = [NSBundle bundleWithPath:bundlePath];
    NSString *exeName = [bundle objectForInfoDictionaryKey:@"CFBundleExecutable"];
    if(exeName == nil || [exeName length] == 0)
        exeName = [[bundlePath lastPathComponent] stringByDeletingPathExtension];
    if([exeName hasSuffix:@".app"])
        exeName = [exeName stringByDeletingPathExtension];

    NSMutableArray *names = [NSMutableArray arrayWithObject:exeName];
    NSString *underscore = [exeName stringByReplacingOccurrencesOfString:@" " withString:@"_"];
    if(![names containsObject:underscore]) [names addObject:underscore];
    NSString *spaced = [exeName stringByReplacingOccurrencesOfString:@"_" withString:@" "];
    if(![names containsObject:spaced]) [names addObject:spaced];

    for(NSString *name in names) {
        NSString *cands[3] = {
            [NSString stringWithFormat:@"%@/Contents/ravynOS/%@", bundlePath, name],
            [NSString stringWithFormat:@"%@/Contents/MacOS/%@", bundlePath, name],
            [NSString stringWithFormat:@"%@/%@", bundlePath, name]
        };
        for(int i = 0; i < 3; i++) {
            const char *c = [cands[i] UTF8String];
            if(c != NULL && access(c, X_OK) == 0) {
                snprintf(out, size, "%s", c);
                return YES;
            }
        }
    }
    return NO;
}

/* Move a window to the top of its level's stack.  The compositor draws the
 * windows of a level in array order, so the last one is the frontmost. */
-(void)bringWindowToFront:(WSWindowRecord *)winrec {
    if(winrec == nil)
        return;
    if(winrec.level < 0 || winrec.level >= kCGNumReservedWindowLevels)
        return;
    pthread_mutex_lock(&renderLock);
    NSMutableArray *list = _windows[winrec.level];
    if([list containsObject:winrec]) {
        [list removeObject:winrec];
        [list addObject:winrec];
        if(winrec.level == kCGNormalWindowLevelKey && winrec.app != nil) {
            const char *bid = [[winrec.app bundleID] UTF8String];
            fprintf(stderr, "[WS] t=%ld FRONT app=%s win=%u\n", WSNow_ms(), bid ? bid : "unknown", (unsigned)winrec.number);
            fflush(stderr);
        }
    }
    pthread_mutex_unlock(&renderLock);
    /* The window now covers whatever was in front of it: repaint its area. */
    [self markDamageRect:NSInsetRect(winrec.geometry, -16, -16)];
}

/* An app that is already running must not be forked a second time: the Dock
 * and the self test both "open" apps that launchd already started, and the
 * duplicate instance built a second desktop window and a second Filer window.
 * Activate the existing instance instead (same effect as clicking its Dock
 * tile), and only fork when nothing is registered under that bundle id. */
-(BOOL)activateRunningAppWithBundleID:(NSString *)bundleID {
    if(bundleID == nil)
        return NO;
    pthread_mutex_lock(&appsLock);
    WSAppRecord *app = [apps objectForKey:bundleID];
    if(app == nil || ![app isKindOfClass:[WSAppRecord class]]) {
        pthread_mutex_unlock(&appsLock);
        return NO;
    }
    /* Do not probe with kill(pid, 0): on this libc the empty signal op is not
     * dependable.  The task-death notifier already drops dead app records, and
     * a record without a reply port cannot receive events, so those are the
     * only conditions worth treating as "not running". */
    if([app port] == MACH_PORT_NULL) {
        [apps removeObjectForKey:bundleID];
        pthread_mutex_unlock(&appsLock);
        return NO;
    }
    NSArray *wins = [app windows];
    WSWindowRecord *winrec = nil, *restore = nil;
    for(unsigned x = 0; x < [wins count]; ++x) {
        WSWindowRecord *w = [wins objectAtIndex:x];
        if(w.state != MINIMIZED && w.state != HIDDEN && w.state != CLOSED) { winrec = w; break; }
        if(w.state == MINIMIZED) restore = w;
    }
    if(winrec == nil && restore != nil) {
        restore.state = restore.prevState;
        winrec = restore;
    }
    /* Activating an app shows its windows and puts them in front of the
     * others, otherwise the launch request looks like it did nothing. */
    for(unsigned x = 0; x < [wins count]; ++x) {
        WSWindowRecord *w = [wins objectAtIndex:x];
        if(w.state == CLOSED || w.state == HIDDEN)
            continue;
        if(w.state == MINIMIZED)
            w.state = (w.prevState != MINIMIZED) ? w.prevState : NORMAL;
        w.state = NORMAL;
        [self bringWindowToFront:w];
        /* The window was painted before the request (the app is running), so
         * say so again: whoever asked for the app waits for this line to
         * know the window is on screen. */
        if(w.surfaceBuf != NULL &&
           (WSPaintWasFlushed((pid_t)[app pid], (unsigned)w.number) ||
            WSPaintWasAnnounced((pid_t)[app pid], (unsigned)w.number) ||
            WSSurfaceHasContent(w.surfaceBuf, w.bufSize))) {
            const char *bid = [[app bundleID] UTF8String];
            fprintf(stderr, "[WS] PAINTED app=%s win=%u\n",
                    bid != NULL ? bid : "unknown", (unsigned)w.number);
            fflush(stderr);
            wsPaintedMarker(bid);
        }
    }
    WSAppRecord *oldApp = curApp;
    curApp = app;
    [self switchFromApp:oldApp toWindow:winrec];
    if(winrec != nil)
        [self updateClientWindowState:winrec];
    struct wsRPCWindow data;
    memset(&data, 0, sizeof(data));
    data.windowID = winrec != nil ? winrec.number : 0;
    data.state = winrec != nil ? winrec.state : 0;
    [self notifyDock:&data length:sizeof(data) withCode:CODE_WINDOW_STATE forApp:app];
    pthread_mutex_unlock(&appsLock);
    fprintf(stderr, "[WS] open bundle: %s already running pid %d, activated\n",
            [bundleID UTF8String], (int)[app pid]);
    wsAppMarker("ACTIVATE", [bundleID UTF8String], (pid_t)[app pid]);
    return YES;
}

/* WindowServer runs as root, so a client-supplied bundle path is untrusted
 * input: any app could otherwise ask the root server to exec an arbitrary
 * file.  Only root-owned, non-group/world-writable executables inside
 * /Applications or /System/Library may be spawned. */
static BOOL trustedLaunchPath(const char *exe) {
    if(!(strncmp(exe, "/Applications/", 14) == 0 ||
         strncmp(exe, "/System/Library/", 16) == 0))
        return NO;
    struct stat st;
    if(stat(exe, &st) != 0)
        return NO;
    if(st.st_uid != 0)
        return NO;
    if(st.st_mode & (S_IWGRP | S_IWOTH))
        return NO;
    return YES;
}

/* Queue a bundle launch.  The spawn itself happens in the main loop, with
 * no registry lock held: a child forked from a locked section inherits the
 * locked mutex and never completes its launch handshake. */
-(void)queueBundleLaunch:(NSString *)bundlePath bundleID:(NSString *)bundleID args:(NSArray *)args {
    char exe[1024];
    unsigned i;
    PendingBundleItem item;

    if(bundlePath == nil)
        return;
    /* An app that is already running is activated, not forked again. */
    if(bundleID != nil && [bundleID length] > 0) {
        if([self activateRunningAppWithBundleID:bundleID])
            return;
    }
    if(![self resolveBundleExecutable:bundlePath into:exe size:sizeof(exe)]) {
        fprintf(stderr, "[WS] open bundle: no executable for %s\n", [bundlePath UTF8String]);
        return;
    }
    if(!trustedLaunchPath(exe)) {
        fprintf(stderr, "[WS] open bundle: REFUSED untrusted path %s\n", exe);
        return;
    }

    memset(&item, 0, sizeof(item));
    snprintf(item.path, sizeof(item.path), "%s", exe);
    const char *slash = strrchr(exe, '/');
    snprintf(item.name, sizeof(item.name), "%s", slash ? slash + 1 : exe);
    snprintf(item.bundleID, sizeof(item.bundleID), "%s",
             bundleID != nil ? [bundleID UTF8String] : "com.ravynos.unknown");
    for(i = 0; args != nil && i < [args count]; i++) {
        NSString *a = [args objectAtIndex:i];
        if(item.argc >= 16)
            break;
        if([a isKindOfClass:[NSString class]])
            snprintf(item.args[item.argc], sizeof(item.args[0]), "%s", [a UTF8String]);
        item.argc++;
    }

    pthread_mutex_lock(&_pendingLock);
    if(_pendingCount >= WS_PENDING_QUEUE_SIZE) {
        pthread_mutex_unlock(&_pendingLock);
        fprintf(stderr, "[WS] open bundle: launch queue full, dropping %s\n", item.path);
        return;
    }
    _pendingQueue[_pendingTail] = item;
    _pendingTail = (_pendingTail + 1) % WS_PENDING_QUEUE_SIZE;
    _pendingCount++;
    pthread_mutex_unlock(&_pendingLock);
    fprintf(stderr, "[WS] open bundle: queued %s\n", item.path);
}

/* Global screen capture shortcut (Cmd+Shift+3/4/5): launch Screenshot.app
 * with the requested mode.  0 = whole display, 1 = drag a portion, 2 = HUD.
 * The two input paths already disagreed about this (the libinput path passed
 * 0/1/2 and the legacy path passed 3/4/5), and the mapping only understood
 * 3/4/5 - so every libinput chord opened the HUD whatever was pressed. */
-(void)captureScreenshotWithMode:(int)mode {
    NSString *bundlePath = @"/Applications/Utilities/Screenshot.app";
    NSString *modeArg = mode == 0 ? @"full" : (mode == 1 ? @"rect" : @"hud");
    [self queueBundleLaunch:bundlePath bundleID:@"com.ravynos.Screenshot"
                        args:[NSArray arrayWithObjects:@"--mode", modeArg, nil]];
}

/* Launch a capture on request, through exactly the path the global shortcuts
 * use.  Without it the shortcuts can only be tested by pressing keys, which
 * the guest self test cannot do; with it the launch, the capture and the file
 * the app writes are all exercised, and only the chord matching itself is
 * left untested. */
-(void)rpcRequestCapture:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kWSRequestCapture, 4}, 0, 0, 0, 0 };

    [self captureScreenshotWithMode:(int)args->val1];
    reply.val1 = 1;
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

/* Runs from the main loop, i.e. with no registry lock held, exactly like the
 * DESKTOP stage that spawns Filer/Dock/SystemUIServer.  One queued launch is
 * taken from the FIFO per call, so a burst of requests all get their app. */
-(void)_spawnPendingBundle {
    PendingBundleItem item;

    pthread_mutex_lock(&_pendingLock);
    if(_pendingCount == 0) {
        pthread_mutex_unlock(&_pendingLock);
        return;
    }
    item = _pendingQueue[_pendingHead];
    _pendingHead = (_pendingHead + 1) % WS_PENDING_QUEUE_SIZE;
    _pendingCount--;
    pthread_mutex_unlock(&_pendingLock);

    pid_t pid = fork();
    if(pid != 0) {
        fprintf(stderr, "[WS] open bundle: forked pid %d (%s)\n", (int)pid, item.path);
        if(pid > 0) {
            wsAppMarker("SPAWN", item.bundleID, pid);
            /* Watch it even though it has not registered yet, so a child that
             * dies before registering still yields a kevent and gets reaped. */
            [self watchForProcessExit:(unsigned)pid];
        }
        return;
    }
    /* In child: give the application its own log file.
     *
     * This used to point stdout and stderr at /dev/console, which meant every
     * application shared one channel with the WindowServer's own trace and
     * with the login shell.  A browser makes that channel useless: the console
     * fills with its output, diagnostics that are written later are dropped,
     * and a blocking write to a console nobody is draining stalls the writer.
     * One file per bundle keeps the console for the system. */
    {
        char logpath[256];
        const char *bid = item.bundleID[0] ? item.bundleID : "unknown";
        int fd = -1;
        /* In-tree applications keep the console: they *are* the system under
         * test and their traces are how it is observed.  A bundled foreign
         * application (a browser) makes the console useless -- thousands of
         * lines a second -- so it gets a file of its own instead. */
        if(strncmp(bid, "com.ravynos.", 12) != 0) {
            mkdir("/var/log/apps", 0755);
            snprintf(logpath, sizeof(logpath), "/var/log/apps/%s.log", bid);
            fd = open(logpath, O_WRONLY | O_CREAT | O_APPEND, 0644);
        }
        if(fd < 0)
            fd = open("/dev/console", O_WRONLY);
        if(fd < 0)
            fd = open("/dev/null", O_WRONLY);
        if(fd >= 0) {
            dup2(fd, 1);
            dup2(fd, 2);
            if(fd > 2)
                close(fd);
        }
    }
    fprintf(stderr, "[WS child %d] execve %s\n", (int)getpid(), item.path);

    char idbuf[192];
    snprintf(idbuf, sizeof(idbuf), "RAVYN_BUNDLE_ID=%s", item.bundleID);

    /* argv: executable path followed by bundle launch arguments */
    char *argv[24];
    int ac = 0;
    argv[ac++] = item.path;
    for(int i = 0; i < item.argc && ac < 23; i++)
        argv[ac++] = item.args[i];
    argv[ac] = NULL;

    /* Environment: WindowServer environment with HOME, TMPDIR, and PATH guaranteed */
    static char *envp[128];
    int ec = 0;
    extern char **environ;
    int has_home = 0, has_tmp = 0, has_path = 0;
    for(char **e = environ; e && *e && ec < 120; e++) {
        if(strncmp(*e, "HOME=", 5) == 0) has_home = 1;
        if(strncmp(*e, "TMPDIR=", 7) == 0) has_tmp = 1;
        if(strncmp(*e, "PATH=", 5) == 0) has_path = 1;
        envp[ec++] = *e;
    }
    if(!has_home) envp[ec++] = "HOME=/root";
    if(!has_tmp) envp[ec++] = "TMPDIR=/tmp";
    if(!has_path) envp[ec++] = "PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin";
    envp[ec++] = "MOZ_LEGACY_PROFILES=1";
    envp[ec++] = "MOZ_FORCE_DISABLE_E10S=1";
    envp[ec++] = "MOZ_DISABLE_CONTENT_SANDBOX=1";
    envp[ec++] = "RAVYN_DYLD_IMAGES=1";
    envp[ec++] = idbuf;
    envp[ec] = NULL;
    execve(item.path, argv, envp);
    fprintf(stderr, "[WS child %d] execve %s failed: errno=%d\n", (int)getpid(), item.path, errno);
    _exit(1);
}

-(void)run {
    pthread_t shellThread;
    pthread_create(&shellThread, NULL, shellSvcLoop, (__bridge void *)self);

    // FIXME: lock this to vsync of actual display
    pthread_mutex_lock(&renderLock);
    O2BitmapContext *ctx = [fb context];
    pthread_mutex_unlock(&renderLock);

    O2ImageRef cursor = NULL;
    NSString *cursorPath = [[NSBundle mainBundle] pathForResource:@"arrowCursor" ofType:@"png"];
    if(!cursorPath)
        cursorPath = @"/System/Library/CoreServices/WindowServer.app/Contents/Resources/arrowCursor.png";
    if([[NSFileManager defaultManager] fileExistsAtPath:cursorPath]) {
        O2ImageSourceRef is = [O2ImageSource newImageSourceWithURL:[NSURL fileURLWithPath:cursorPath] options:nil];
        if(is) {
            cursor = [is createImageAtIndex:0 options:nil];
            fprintf(stderr, "[WS] loaded arrow cursor: %p (%ux%u)\n",
                cursor, O2ImageGetWidth(cursor), O2ImageGetHeight(cursor));
        }
    }
    if(cursor == NULL)
        write(2, "[WS] using fallback vector cursor\n", 34);
    NSRect cursorRect = NSMakeRect(0, 0, _cursor_height, _cursor_height);

    struct pollfd fds[2];
    fds[0].fd = [input fileDescriptor];
    fds[0].events = POLLIN;
    fds[1].fd = [input keyboardFileDescriptor];
    fds[1].events = POLLIN;
    write(2, "[WS] run loop entered\n", 22);
    int frame_count = 0;
    NSPoint lastCursorPos = cursorRect.origin;
    BOOL haveCursorPos = NO;
    [self markFullSceneDirty];
    while(ready == YES) {
        [self _spawnPendingBundle];
        int nfds = (fds[0].fd >= 0) + (fds[1].fd >= 0);
        if(nfds > 0 && poll(fds, 2, 16) > 0) {
            /* /dev/mouse reports itself readable even with no packet queued, so
             * this branch fires every iteration.  Sleeping only when nothing
             * was consumed stops the loop pinning a whole CPU. */
            if([input run:self] == 0)
                usleep(2000);
        } else {
            usleep(16666); // ~60 FPS
        }
        if(input)
            cursorRect.origin = [input pointerPos];
        else
            cursorRect.origin = NSMakePoint(_geometry.size.width / 2, _geometry.size.height / 2);

        /* Pointer movement invalidates only the old and new cursor boxes. Every
         * other scene change (window create/move/resize/state, client content
         * flush, cursor hide/show) marks its own damage.  Without this the
         * compositor repainted all of 1080p and memcpy'd the whole scanout every
         * iteration, leaving a single-vCPU TCG guest no cycles for the apps. */
        if(!haveCursorPos || !NSEqualPoints(lastCursorPos, cursorRect.origin)) {
            NSRect oldCursor = WSCursorDamageRect(lastCursorPos.x, lastCursorPos.y);
            NSRect newCursor = WSCursorDamageRect(cursorRect.origin.x, cursorRect.origin.y);
            [self markDamageRect:haveCursorPos ? NSUnionRect(oldCursor, newCursor) : newCursor];
            lastCursorPos = cursorRect.origin;
            haveCursorPos = YES;
        }

        // FIXME: handle multiple displays here. Use a thread per display?
        pthread_mutex_lock(&renderLock);
        ctx = [fb context];
        pid_t capturedPID = [fb captured];
        if(capturedPID != 0) {
            /* Draws stop entirely while a display is captured, which hides
             * every later window (Firefox's never reached the compositor).
             * Name the holder once per change so one boot shows it. */
            static pid_t capturedLogged = -1;
            static int capturedCount = 0;
            if(capturedPID != capturedLogged || capturedCount < 3) {
                capturedLogged = capturedPID;
                capturedCount++;
                fprintf(stderr, "[WS] DRAW skipped: fb captured by pid %d\n",
                    (int)capturedPID);
            }
        }
        if(capturedPID == 0) {
            pthread_mutex_lock(&damageLock);
            NSRect damage = NSIntersectionRect(_damageRect, _geometry);
            _damageRect = NSZeroRect;
            _sceneDirty = NO;
            pthread_mutex_unlock(&damageLock);

            {
                /* Heartbeat: prove the compositor keeps iterating and show
                 * what damage (if any) it sees, so a window that never
                 * reaches the draw loop can be told apart from a stalled
                 * compositor. */
                static unsigned long hb = 0;
                if((hb++ % 200) == 0)
                    fprintf(stderr, "[WS] COMPOSE iter=%lu damage=%d,%d %dx%d "
                        "l2=%ld l4=%ld l7=%ld l8=%ld\n",
                        hb, (int)damage.origin.x, (int)damage.origin.y,
                        (int)damage.size.width, (int)damage.size.height,
                        (long)[_windows[2] count], (long)[_windows[4] count],
                        (long)[_windows[7] count], (long)[_windows[8] count]);
            }
            if(!NSIsEmptyRect(damage)) {
            O2ContextSaveGState(ctx);
            O2ContextClipToRect(ctx, (O2Rect)damage);
            O2ContextSetRGBFillColor(ctx, 0.15, 0.25, 0.35, 1);
            O2ContextFillRect(ctx, (O2Rect)damage);
            for(int level = 0; level < kCGNumReservedWindowLevels; ++level) {
                NSArray *wins = [_windows[level] copy];
                NSInteger count = [wins count];
                for(int i = 0; i < count; ++i) {
                    WSWindowRecord *win = [wins objectAtIndex:i];
                    if(win.state == HIDDEN || win.state == MINIMIZED || win.state == CLOSED)
                        continue;
                    /* Firefox keeps its window out of the composite while
                     * the harness screenshots, and neither state nor
                     * geometry explains it from the client side; name each
                     * drawn window (throttled) so one boot shows whether it
                     * reaches the draw at all and with what surface. */
                    {
                        static int drawLog = 0;
                        static unsigned seenNum[32];
                        static int seenCount = 0;
                        int known = 0;
                        for(int s = 0; s < seenCount; s++)
                            if(seenNum[s] == (unsigned)win.number) { known = 1; break; }
                        if(!known && drawLog < 32) {
                            drawLog++;
                            if(seenCount < 32) seenNum[seenCount++] = (unsigned)win.number;
                            fprintf(stderr, "[WS] DRAW lvl=%d win=%u state=%d "
                                "geom=%d,%d %dx%d surf=%p buf=%p\n",
                                level, (unsigned)win.number, (int)win.state,
                                (int)win.geometry.origin.x,
                                (int)win.geometry.origin.y,
                                (int)win.geometry.size.width,
                                (int)win.geometry.size.height,
                                (void *)(__bridge void *)win.surface, (void *)win.surfaceBuf);
                        }
                    }
                    /* A window whose shm surface never mapped (shm_open or
                     * mmap failed) has a NULL surface; drawing it faults. */
                    if(win.surface != NULL) {
                        /* Paint readiness: announce a window once its surface
                         * holds real content, so the screenshot harness can
                         * wait for it instead of guessing.  A window whose
                         * pixels are all zero is NOT announced unless the
                         * client flushed it while NORMAL (which happens right
                         * after it drew, even an all-black window). */
                        if(win.surfaceBuf != NULL && win.state == NORMAL) {
                            WSAppRecord *winApp = (win.app != nil &&
                                    [win.app isKindOfClass:[WSAppRecord class]]) ?
                                (WSAppRecord *)win.app : nil;
                            pid_t winPid = winApp != nil ? (pid_t)[winApp pid] : 0;
                            BOOL announce = NO;
                            pthread_mutex_lock(&sPaintLock);
                            int entry = -1;
                            for(int z = 0; z < sPaintCount; z++) {
                                if(sPaintTable[z].pid == winPid &&
                                   sPaintTable[z].number == (unsigned)win.number) { entry = z; break; }
                            }
                            if(entry < 0 && sPaintCount < WS_PAINT_MAX) {
                                entry = sPaintCount++;
                                sPaintTable[entry].pid = winPid;
                                sPaintTable[entry].number = (unsigned)win.number;
                                sPaintTable[entry].flushed = 0;
                                sPaintTable[entry].announced = 0;
                            }
                            if(entry >= 0 && !sPaintTable[entry].announced) {
                                if(sPaintTable[entry].flushed ||
                                   WSSurfaceHasContent(win.surfaceBuf, win.bufSize)) {
                                    sPaintTable[entry].announced = 1;
                                    announce = YES;
                                }
                            }
                            pthread_mutex_unlock(&sPaintLock);
                            if(announce) {
                                NSString *bid = winApp != nil ? [winApp bundleID] : nil;
                                const char *bidc = (bid != nil) ? [bid UTF8String] : NULL;
                                fprintf(stderr, "[WS] PAINTED app=%s win=%u\n",
                                        bidc != NULL ? bidc : "unknown",
                                        (unsigned)win.number);
                                fflush(stderr);
                                wsPaintedMarker(bidc);
                            }
                        }
                        if(level >= kCGNormalWindowLevelKey && level <= kCGFloatingWindowLevelKey) {
                            for(int s = 3; s >= 1; --s) {
                                float d = (float)s * 2.0f;
                                float x = win.geometry.origin.x;
                                float y = win.geometry.origin.y;
                                float w = win.geometry.size.width;
                                float h = win.geometry.size.height;
                                O2ContextSetRGBFillColor(ctx, 0.0f, 0.0f, 0.0f, 0.10f);
                                O2ContextFillRect(ctx, NSMakeRect(x - d, y - d, w + d * 2.0f, d));
                                O2ContextFillRect(ctx, NSMakeRect(x - d, y + h, w + d * 2.0f, d));
                                O2ContextFillRect(ctx, NSMakeRect(x - d, y, d, h));
                                O2ContextFillRect(ctx, NSMakeRect(x + w, y, d, h));
                            }
                        }
                        if(level == kCGNormalWindowLevelKey && (win.styleMask & NSTitledWindowMask) &&
                           win.geometry.size.width > 20 && win.geometry.size.height > 20) {
                            O2ContextSaveGState(ctx);
                            WSAddRoundRectPath(ctx, win.geometry, 8.0f);
                            O2ContextClip(ctx);
                            [ctx drawImage:win.surface inRect:win.geometry];
                            O2ContextRestoreGState(ctx);
                            // Subtle 1px border stroke around normal titled windows
                            O2ContextSetRGBStrokeColor(ctx, 0.0f, 0.0f, 0.0f, 0.22f);
                            O2ContextSetLineWidth(ctx, 1.0f);
                            WSAddRoundRectPath(ctx, NSInsetRect(win.geometry, 0.5f, 0.5f), 8.0f);
                            O2ContextStrokePath(ctx);
                        } else {
                            [ctx drawImage:win.surface inRect:win.geometry];
                        }
                    }
                }
            }

                if(cursorHideCount == 0) {
                    WSDrawArrowCursor(ctx, cursorRect.origin.x, cursorRect.origin.y);
                }
                O2ContextRestoreGState(ctx);
                /* What the frame about to be presented puts on top, logged
                 * with its damage rect.  This is the compositor's own answer
                 * to "which window is frontmost", and it is the only way to
                 * tell a z-order mistake from a stale frame: a screenshot that
                 * disagrees with the last line before it was taken is a
                 * present/scanout problem, one that agrees is a z-order
                 * problem.  Throttled to a change or every 60 presents so a
                 * repainting client cannot drown the console. */
                {
                    static char diagLast[128] = "";
                    static int diagPresents = 0;
                    NSArray *diagWins = _windows[kCGNormalWindowLevelKey];
                    const char *diagFront = "(none)";
                    int diagVisible = 0;
                    for(NSInteger di = (NSInteger)[diagWins count] - 1; di >= 0; --di) {
                        WSWindowRecord *dw = [diagWins objectAtIndex:(NSUInteger)di];

                        if(dw.state == HIDDEN || dw.state == MINIMIZED || dw.state == CLOSED)
                            continue;
                        ++diagVisible;
                        if(strcmp(diagFront, "(none)") != 0)
                            continue;
                        WSAppRecord *da = (dw.app != nil &&
                                [dw.app isKindOfClass:[WSAppRecord class]]) ?
                            (WSAppRecord *)dw.app : nil;
                        NSString *db = (da != nil) ? [da bundleID] : nil;

                        diagFront = (db != nil) ? [db UTF8String] : "unknown";
                    }
                    if(strcmp(diagFront, diagLast) != 0 || diagPresents >= 60) {
                        fprintf(stderr, "[WS] PRESENT front=%s win=%u lvl4=%ld vis=%d rect=%d,%d %dx%d\n",
                                diagFront, (unsigned)frame_count, (long)[diagWins count],
                                diagVisible,
                                (int)damage.origin.x, (int)damage.origin.y,
                                (int)damage.size.width, (int)damage.size.height);
                        fflush(stderr);
                        strncpy(diagLast, diagFront, sizeof(diagLast) - 1);
                        diagLast[sizeof(diagLast) - 1] = '\0';
                        diagPresents = 0;
                    }
                    ++diagPresents;
                }
                [fb drawRect:damage];
            }
        } else {
            [fb draw];
        }
        pthread_mutex_unlock(&renderLock);
        ++frame_count;
    }
}

- (void)rpcMainDisplayID:(PortMessage *)msg {
    uint32_t ID = [(WSDisplay *)fb getDisplayID];
    struct wsRPCSimple reply = { kCGMainDisplayID, sizeof(uint32_t)*4, ID, 0, 0, 0 };
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

- (void)rpcGetOnlineDisplayList:(PortMessage *)msg {
    size_t size = sizeof(struct wsRPCBase) + sizeof(uint32_t)*[displays count];
    uint8_t *list = malloc(size);
    struct wsRPCBase *p = (struct wsRPCBase *)list;
    p->code = kCGGetOnlineDisplayList;
    p->len = 0;
    uint32_t *q = (uint32_t *)(list + sizeof(struct wsRPCBase));
    int j = 0;
    for(int i = 0; i < [displays count]; ++i) {
        WSDisplay *d = [displays objectAtIndex:i];
        if([d isOnline])
            q[j++] = [d getDisplayID];
    }
    p->len = j * sizeof(uint32_t);
    [self sendInlineData:list length:size withCode:MSG_ID_RPC toPort:msg->descriptor.name];
    free(list);
}

- (void)rpcGetActiveDisplayList:(PortMessage *)msg {
    size_t size = sizeof(struct wsRPCBase) + sizeof(uint32_t)*[displays count];
    uint8_t *list = malloc(size);
    struct wsRPCBase *p = (struct wsRPCBase *)list;
    p->code = kCGGetActiveDisplayList;
    p->len = 0;
    uint32_t *q = (uint32_t *)(list + sizeof(struct wsRPCBase));
    int j = 0;
    for(int i = 0; i < [displays count]; ++i) {
        WSDisplay *d = [displays objectAtIndex:i];
        if([d isActive])
            q[j++] = [d getDisplayID];
    }
    p->len = j * sizeof(uint32_t);
    [self sendInlineData:list length:size withCode:MSG_ID_RPC toPort:msg->descriptor.name];
    free(list);
}

- (void)rpcGetDisplaysWithOpenGLDisplayMask:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    CGOpenGLDisplayMask mask = args->val1;

    size_t size = sizeof(struct wsRPCBase) + sizeof(uint32_t)*[displays count];
    uint8_t *list = malloc(size);
    struct wsRPCBase *p = (struct wsRPCBase *)list;
    p->code = kCGGetDisplaysWithOpenGLDisplayMask;
    p->len = 0;
    uint32_t *q = (uint32_t *)(list + sizeof(struct wsRPCBase));
    int j = 0;
    for(int i = 0; i < [displays count]; ++i) {
        WSDisplay *d = [displays objectAtIndex:i];
        if([d openGLMask] & mask)
            q[j++] = [d getDisplayID];
    }
    p->len = j * sizeof(uint32_t);
    [self sendInlineData:list length:size withCode:MSG_ID_RPC toPort:msg->descriptor.name];
    free(list);
}

- (void)rpcGetDisplaysWithPoint:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    NSPoint point = NSMakePoint(args->val1, args->val2);

    size_t size = sizeof(struct wsRPCBase) + sizeof(uint32_t)*[displays count];
    uint8_t *list = malloc(size);
    struct wsRPCBase *p = (struct wsRPCBase *)list;
    p->code = kCGGetDisplaysWithPoint;
    p->len = 0;
    uint32_t *q = (uint32_t *)(list + sizeof(struct wsRPCBase));
    int j = 0;
    for(int i = 0; i < [displays count]; ++i) {
        WSDisplay *d = [displays objectAtIndex:i];
        if(NSPointInRect(point, [d geometry])) // FIXME: this should refer to global coordinates
            q[j++] = [d getDisplayID];
    }
    p->len = j * sizeof(uint32_t);
    [self sendInlineData:list length:size withCode:MSG_ID_RPC toPort:msg->descriptor.name];
    free(list);
}

- (void)rpcGetDisplaysWithRect:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    NSRect rect = NSMakeRect(args->val1, args->val2, args->val3, args->val4);

    size_t size = sizeof(struct wsRPCBase) + sizeof(uint32_t)*[displays count];
    uint8_t *list = malloc(size);
    struct wsRPCBase *p = (struct wsRPCBase *)list;
    p->code = kCGGetDisplaysWithRect;
    p->len = 0;
    uint32_t *q = (uint32_t *)(list + sizeof(struct wsRPCBase));
    int j = 0;
    for(int i = 0; i < [displays count]; ++i) {
        WSDisplay *d = [displays objectAtIndex:i];
        if(NSIntersectsRect([d geometry], rect)) // FIXME: this should refer to global coordinates
            q[j++] = [d getDisplayID];
    }
    p->len = j * sizeof(uint32_t);
    [self sendInlineData:list length:size withCode:MSG_ID_RPC toPort:msg->descriptor.name];
    free(list);
}

- (void)rpcOpenGLDisplayMaskToDisplayID:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    CGOpenGLDisplayMask mask = args->val1;

    struct wsRPCSimple reply = {0};
    reply.base.code = kCGOpenGLDisplayMaskToDisplayID;
    reply.val1 = kCGNullDirectDisplay;
    reply.base.len = 4;

    for(int i = 0; i < [displays count]; ++i) {
        WSDisplay *d = [displays objectAtIndex:i];
        if([d openGLMask] & mask)
            reply.val1 = [d getDisplayID];
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

- (void)rpcDisplayIDToOpenGLDisplayMask:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    CGDirectDisplayID ID = args->val1;

    struct wsRPCSimple reply = {0};
    reply.base.code = kCGDisplayIDToOpenGLDisplayMask;
    reply.base.len = 4;

    for(int i = 0; i < [displays count]; ++i) {
        WSDisplay *d = [displays objectAtIndex:i];
        if([d getDisplayID] == ID)
            reply.val1 = [d openGLMask];
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

- (void)rpcDisplayCapture:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    WSDisplay *display = [self displayWithID:args->val1];
    struct wsRPCSimple reply = { {kCGDisplayCaptureWithOptions, 4}, kCGErrorSuccess };
    fprintf(stderr, "[WS] DISPLAY-CAPTURE pid=%d display=%d\n",
        (int)msg->pid, (int)args->val1);
    if(!display || [display capture:msg->pid withOptions:args->val2] != YES)
        reply.val1 = kCGErrorFailure;
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

- (void)rpcDisplayRelease:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    WSDisplay *display = [self displayWithID:args->val1];
    struct wsRPCSimple reply = { {kCGDisplayRelease, 4}, kCGErrorSuccess };
    if(!display)
        reply.val1 = kCGErrorFailure;
    else
        [display releaseCapture];
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

- (void)rpcCaptureAllDisplays:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    WSDisplay *display = nil;
    struct wsRPCSimple reply = { {kCGCaptureAllDisplaysWithOptions, 4}, kCGErrorSuccess };
    for(int i = 0; i < [displays count]; ++i) {
        display = [displays objectAtIndex:i];
        if([display capture:msg->pid withOptions:args->val1] != YES) {
            [displays makeObjectsPerformSelector:@selector(releaseCapture)];
            reply.val1 = kCGErrorFailure;
            break;
        }
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

- (void)rpcReleaseAllDisplays:(PortMessage *)msg {
    [displays makeObjectsPerformSelector:@selector(releaseCapture)];
    struct wsRPCSimple reply = { {kCGReleaseAllDisplays, 4}, kCGErrorSuccess };
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

/* Conceptually, this function returns a pointer to the graphics context
 * owned by WindowServer, that the client app can then write to. Apple
 * probably does this with Mach shared memory, which we don't have. We do
 * it with SysV SHM segments
 */
- (void)rpcDisplayGetDrawingContext:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplayGetDrawingContext, 4}, 0};
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        reply.val1 = [display getCapturedContextID];
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

// FIXME: I think this is supposed to be only for apps that have captured the display?
- (void)rpcDisplayCreateImageForRect:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplayCreateImageForRect, 4}, 0 };
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        /* Copy rows straight out of the surface the compositor draws into.
         * This used to go through O2ImageCreateWithImageInRect(), which took
         * the whole WindowServer down (CORPSE pid 5) on the first capture: the
         * first real user of this RPC was the global-capture self test, so
         * every full-screen capture killed the desktop instead of failing.
         * The surface is bottom-up (Quartz), the request is top-down (CG). */
        /* The compositor paints this surface from the render thread.  Take
         * renderLock for the whole snapshot: without it a concurrent resize
         * could release the backing store between reading directBytes and the
         * row copy below, which is a use-after-free, not a torn image. */
        pthread_mutex_lock(&renderLock);
        O2ImageRef surface = [[display context] surface];
        int x = (args->val2 & 0xFFFF0000) >> 16;
        int y = (args->val2 & 0xFFFF);
        int w = (args->val3 & 0xFFFF0000) >> 16;
        int h = (args->val3 & 0xFFFF);
        int sw = surface != NULL ? (int)O2ImageGetWidth(surface) : 0;
        int sh = surface != NULL ? (int)O2ImageGetHeight(surface) : 0;
        int sstride = surface != NULL ? (int)O2ImageGetBytesPerRow(surface) : 0;
        int rowbytes;

        if(x < 0) { w += x; x = 0; }
        if(y < 0) { h += y; y = 0; }
        if(x + w > sw) w = sw - x;
        if(y + h > sh) h = sh - y;
        rowbytes = w * 4;
        if(surface == NULL || w <= 0 || h <= 0 || rowbytes <= 0 ||
           sstride < rowbytes || x > sstride / 4 ||
           rowbytes > sstride - x * 4) {
            reply.val1 = 0;
        } else {
            size_t imglen = (size_t)rowbytes * (size_t)h;
            const uint8_t *src = [surface directBytes];
            int y0 = sh - (y + h);   /* top-down -> bottom-up */

            /* Segment 0 is a valid id and the reply uses 0 for "none", so
             * the id on the wire is shmid + 1.  The first full-screen capture
             * was handed segment 0, the server read that as a failure and the
             * client got nothing. */
            {
                int shmid = shmget(IPC_PRIVATE, imglen, IPC_CREAT | 0666);
                if(shmid < 0) {
                    int64_t max = ((int64_t)imglen + 0xfff) & ~0xfffULL;
                    if(max < 64 * 1024 * 1024) max = 64 * 1024 * 1024;
                    int64_t all = (max * 2) / 4096;
                    sysctlbyname("kern.sysv.shmmax", NULL, NULL, &max, sizeof(max));
                    sysctlbyname("kern.sysv.shmall", NULL, NULL, &all, sizeof(all));
                    shmid = shmget(IPC_PRIVATE, imglen, IPC_CREAT | 0666);
                }

                reply.val1 = (shmid >= 0) ? (uint32_t)(shmid + 1) : 0;
            }
            reply.val2 = (uint32_t)w;
            reply.val3 = (uint32_t)h;
            if(reply.val1) {
                uint8_t *p = shmat((int)reply.val1 - 1, NULL, 0);
                if(!p || p == (uint8_t *)-1) {
                    shmctl((int)reply.val1 - 1, IPC_RMID, NULL);
                    reply.val1 = 0;
                } else {
                    if(src != NULL) {
                        for(int row = 0; row < h; ++row)
                            memcpy(p + (size_t)row * rowbytes,
                                   src + (size_t)(y0 + row) * sstride + (size_t)x * 4,
                                   (size_t)rowbytes);
                    } else {
                        memset(p, 0, imglen);
                    }
                    shmdt(p);
                }
            }
        }
        pthread_mutex_unlock(&renderLock);
        fprintf(stderr, "[WS] capture requ=%d,%d %dx%d surface=%p size=%dx%d stride=%d shmid=%d\n",
                x, y, w, h, surface, sw, sh, sstride, (int)reply.val1);
        fflush(stderr);
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

/* Copy one window's surface into a SysV shared memory segment.  args->val1 is
 * the window number, or 0 for the topmost visible normal window that is not
 * the caller's own.  Reply: val1 = shmid (0 on failure), val2 = width,
 * val3 = height, val4 = bytes per row. */
-(void)rpcWindowCreateImage:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kWSWindowCreateImage, 16}, 0, 0, 0, 0 };
    WSWindowRecord *target = nil;
    int level, i;
    pid_t callerPID = msg->pid;

    pthread_mutex_lock(&renderLock);
    for(level = kCGNumReservedWindowLevels - 1; level >= 0 && target == nil; --level) {
        NSArray *wins = _windows[level];
        NSInteger count = [wins count];

        for(i = 0; i < count; ++i) {
            WSWindowRecord *win = [wins objectAtIndex:i];

            if(win.state == HIDDEN || win.state == MINIMIZED || win.state == CLOSED)
                continue;
            if(win.surface == NULL || win.surfaceBuf == NULL)
                continue;
            if(args->val1 != 0) {
                if((uint32_t)[win number] == args->val1)
                    target = win;
            } else {
                WSAppRecord *owner = win.app;
                if(owner != nil && [owner pid] == callerPID)
                    continue;
                if(win.level >= kCGDockWindowLevelKey)
                    continue;
                target = win;
            }
            if(target != nil)
                break;
        }
    }

    if(target != nil) {
        int w = (int)target.geometry.size.width;
        int h = (int)target.geometry.size.height;
        int bpr = (int)((size_t)w * 4);
        size_t imglen = (size_t)bpr * (size_t)h;
        int shmid = shmget(IPC_PRIVATE, imglen, IPC_CREAT | 0666);

        if(shmid >= 0) {
            uint8_t *p = shmat(shmid, NULL, 0);
            if(p == NULL || p == (uint8_t *)-1) {
                shmctl(shmid, IPC_RMID, NULL);
            } else {
                /* The window surface is BGRA in window coordinates; copy the
                 * live pixels straight out of the mapped buffer. */
                size_t copyLen = imglen;
                size_t surfaceBytes = (size_t)bpr * (size_t)h;

                if(target.bufSize < copyLen)
                    copyLen = MIN(surfaceBytes, (size_t)target.bufSize);
                memcpy(p, target.surfaceBuf, copyLen);
                /* The reply advertises w*h*4 bytes.  If the client's shared
                 * buffer was smaller, the tail must be defined, not whatever
                 * the segment happened to contain. */
                if(copyLen < imglen)
                    memset(p + copyLen, 0, imglen - copyLen);
                shmdt(p);
                reply.val1 = (uint32_t)shmid;
                reply.val2 = (uint32_t)w;
                reply.val3 = (uint32_t)h;
                reply.val4 = (uint32_t)bpr;
            }
        }
    }
    pthread_mutex_unlock(&renderLock);

    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

/* Screen position of the pointer.  Clients need this to track the cursor
 * outside their own windows (the Dock's autohide, for one); NSEvent only ever
 * sees the last event delivered to the process. */
-(void)rpcGetPointerPosition:(PortMessage *)msg {
    struct wsRPCSimple reply = { {kWSGetPointerPosition, 8}, 0, 0, 0, 0 };

    if(input != nil) {
        NSPoint p = [input pointerPos];
        reply.val1 = (uint32_t)(int32_t)p.x;
        reply.val2 = (uint32_t)(int32_t)p.y;
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

/* The topmost visible window under a screen point.  A drag session uses it
 * to find the window that is under the cursor. */
-(void)rpcDragHitTest:(PortMessage *)msg {
    struct wsRPCDragHitTest *args = (struct wsRPCDragHitTest *)msg->data;
    struct wsRPCDragHitTest reply;
    WSAppRecord *app = nil;
    WSWindowRecord *win;

    memset(&reply, 0, sizeof(reply));
    reply.base.code = kWSDragHitTest;
    reply.base.len = 0;
    reply.x = args->x;
    reply.y = args->y;

    win = [self windowUnderPointer:NSMakePoint(args->x, args->y) app:&app];
    if(win != nil) {
        reply.windowID = (uint32_t)[win number];
        reply.pid = app != nil ? [app pid] : 0;
        reply.found = 1;
    }

    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

static void wsCopyCString(char *dst, size_t dstSize, NSString *str) {
    if(dst == NULL || dstSize == 0)
        return;
    dst[0] = '\0';
    if(str == nil)
        return;
    const char *cstr = [str UTF8String];
    if(cstr == NULL)
        return;
    strncpy(dst, cstr, dstSize - 1);
    dst[dstSize - 1] = '\0';
}

static NSString *wsBundlePathFromExePath(NSString *exePath) {
    if(exePath == nil || [exePath length] == 0)
        return @"";
    NSRange appRange = [exePath rangeOfString:@".app/"];
    if(appRange.location != NSNotFound)
        return [exePath substringToIndex:appRange.location + 4];
    return exePath;
}

static NSString *wsAppDisplayName(WSAppRecord *app) {
    if(app == nil)
        return @"";
    if(app.name != nil && [app.name length] > 0)
        return app.name;
    NSString *path = wsBundlePathFromExePath(app.path);
    if([path length] > 0) {
        NSString *base = [[path lastPathComponent] stringByDeletingPathExtension];
        if([base length] > 0)
            return base;
    }
    if(app.bundleID != nil && [app.bundleID length] > 0) {
        if([app.bundleID hasPrefix:@"unix."])
            return app.bundleID;
        NSArray *parts = [app.bundleID componentsSeparatedByString:@"."];
        NSString *last = [parts lastObject];
        if(last != nil && [last length] > 0)
            return last;
        return app.bundleID;
    }
    return @"";
}

static BOOL wsIsWindowOnscreen(WSWindowRecord *win) {
    if(win == nil)
        return NO;
    if(win.state == HIDDEN || win.state == MINIMIZED || win.state == CLOSED)
        return NO;
    if(win.geometry.size.width <= 0 || win.geometry.size.height <= 0)
        return NO;
    return YES;
}

static void wsFillWindowInfo(struct wsRPCWindowInfo *out, WSWindowRecord *win, double screenHeight) {
    memset(out, 0, sizeof(*out));
    out->windowID = (uint32_t)win.number;
    out->levelKey = (int32_t)win.level;
    out->level = (int32_t)CGWindowLevelForKey((CGWindowLevelKey)win.level);
    out->isOnscreen = wsIsWindowOnscreen(win) ? 1 : 0;
    out->styleMask = (uint32_t)win.styleMask;
    out->state = (uint32_t)win.state;
    out->x = win.geometry.origin.x;
    out->w = win.geometry.size.width;
    out->h = win.geometry.size.height;
    /* Convert bottom-left AppKit coordinates to top-left Quartz/CG coordinates. */
    out->y = screenHeight - (win.geometry.origin.y + win.geometry.size.height);
    out->memoryUsage = (uint64_t)win.bufSize;

    WSAppRecord *owner = (win.app != nil && [win.app isKindOfClass:[WSAppRecord class]]) ?
        (WSAppRecord *)win.app : nil;
    if(owner != nil) {
        out->pid = (int32_t)[owner pid];
        wsCopyCString(out->ownerName, sizeof(out->ownerName), wsAppDisplayName(owner));
        wsCopyCString(out->bundleID, sizeof(out->bundleID), owner.bundleID);
    } else {
        out->pid = 0;
        wsCopyCString(out->ownerName, sizeof(out->ownerName), @"WindowServer");
        wsCopyCString(out->bundleID, sizeof(out->bundleID), @"com.ravynos.WindowServer");
    }
    wsCopyCString(out->title, sizeof(out->title), win.title);
}

-(void)rpcWindowListQuery:(PortMessage *)msg {
    if(msg->msgh_descriptor_count == 0 || msg->descriptor.name == MACH_PORT_NULL)
        return;

    struct wsRPCWindowListRequest req;
    memset(&req, 0, sizeof(req));
    if(msg->len >= sizeof(req))
        memcpy(&req, msg->data, sizeof(req));

    uint32_t maxOut = req.maxWindows;
    if(maxOut == 0 || maxOut > WS_MAX_WINDOW_LIST_ENTRIES)
        maxOut = WS_MAX_WINDOW_LIST_ENTRIES;

    BOOL optOnScreenOnly = (req.option & kCGWindowListOptionOnScreenOnly) != 0;
    BOOL optAbove = (req.option & kCGWindowListOptionOnScreenAboveWindow) != 0;
    BOOL optBelow = (req.option & kCGWindowListOptionOnScreenBelowWindow) != 0;
    BOOL optInclude = (req.option & kCGWindowListOptionIncludingWindow) != 0;
    BOOL optExcludeDesktop = (req.option & kCGWindowListExcludeDesktopElements) != 0;

    struct wsRPCWindowInfo *entries = calloc(maxOut, sizeof(struct wsRPCWindowInfo));
    uint32_t outCount = 0;
    uint32_t totalCount = 0;

    if(entries != NULL) {
        pthread_mutex_lock(&renderLock);
        double screenHeight = _geometry.size.height;
        if(screenHeight <= 0 && fb != nil)
            screenHeight = [fb geometry].size.height;

        /* Walk in front-to-back compositor order: highest level down, last window down. */
        NSMutableArray *ordered = [NSMutableArray array];
        for(int lvl = kCGNumReservedWindowLevels - 1; lvl >= 0; --lvl) {
            NSArray *wins = _windows[lvl];
            for(NSInteger i = (NSInteger)[wins count] - 1; i >= 0; --i) {
                WSWindowRecord *win = [wins objectAtIndex:(NSUInteger)i];
                if(optExcludeDesktop && win.level <= kCGBackstopMenuLevelKey)
                    continue;
                [ordered addObject:win];
            }
        }

        NSInteger orderedCount = (NSInteger)[ordered count];
        NSInteger relIdx = -1;
        if(req.relativeToWindow != 0) {
            for(NSInteger idx = 0; idx < orderedCount; ++idx) {
                WSWindowRecord *win = [ordered objectAtIndex:(NSUInteger)idx];
                if((uint32_t)win.number == req.relativeToWindow) {
                    relIdx = idx;
                    break;
                }
            }
        }

        for(NSInteger idx = 0; idx < orderedCount; ++idx) {
            WSWindowRecord *win = [ordered objectAtIndex:(NSUInteger)idx];
            BOOL onscreen = wsIsWindowOnscreen(win);
            BOOL keep = NO;

            if(!optOnScreenOnly && !optAbove && !optBelow) {
                if(optInclude && req.relativeToWindow != 0)
                    keep = ((uint32_t)win.number == req.relativeToWindow);
                else
                    keep = YES;
            } else if(optOnScreenOnly && !optAbove && !optBelow) {
                keep = onscreen || (optInclude && req.relativeToWindow != 0 &&
                                    (uint32_t)win.number == req.relativeToWindow);
            } else {
                if(req.relativeToWindow == 0) {
                    keep = onscreen;
                } else if(relIdx >= 0) {
                    if(idx < relIdx)
                        keep = optAbove && onscreen;
                    else if(idx == relIdx)
                        keep = optInclude && onscreen;
                    else
                        keep = optBelow && onscreen;
                }
            }

            if(!keep)
                continue;

            totalCount++;
            if(outCount < maxOut) {
                wsFillWindowInfo(&entries[outCount], win, screenHeight);
                outCount++;
            }
        }
        pthread_mutex_unlock(&renderLock);
    }

    size_t replySize = sizeof(struct wsRPCWindowListReplyHeader) +
        (size_t)outCount * sizeof(struct wsRPCWindowInfo);
    uint8_t *replyBuf = calloc(1, replySize);
    if(replyBuf != NULL) {
        struct wsRPCWindowListReplyHeader *hdr = (struct wsRPCWindowListReplyHeader *)replyBuf;
        hdr->code = kWSWindowListQuery;
        hdr->len = (uint32_t)(replySize - sizeof(struct wsRPCBase));
        hdr->count = outCount;
        hdr->totalCount = totalCount;
        if(outCount > 0 && entries != NULL) {
            memcpy(replyBuf + sizeof(struct wsRPCWindowListReplyHeader),
                   entries, (size_t)outCount * sizeof(struct wsRPCWindowInfo));
        }
        [self sendInlineData:replyBuf length:(int)replySize withCode:MSG_ID_RPC toPort:msg->descriptor.name];
        free(replyBuf);
    }
    free(entries);
}

-(void)rpcRunningAppsQuery:(PortMessage *)msg {
    if(msg->msgh_descriptor_count == 0 || msg->descriptor.name == MACH_PORT_NULL)
        return;

    struct wsRPCRunningAppsRequest req;
    memset(&req, 0, sizeof(req));
    if(msg->len >= sizeof(req))
        memcpy(&req, msg->data, sizeof(req));

    uint32_t maxOut = req.maxApps;
    if(maxOut == 0 || maxOut > WS_MAX_RUNNING_APPS)
        maxOut = WS_MAX_RUNNING_APPS;

    struct wsRPCRunningAppInfo *entries = calloc(maxOut, sizeof(struct wsRPCRunningAppInfo));
    uint32_t outCount = 0;

    if(entries != NULL) {
        NSArray *allApps = [pidApps allValues];
        NSUInteger n = [allApps count];
        for(NSUInteger i = 0; i < n && outCount < maxOut; ++i) {
            id obj = [allApps objectAtIndex:i];
            if(![obj isKindOfClass:[WSAppRecord class]])
                continue;
            WSAppRecord *app = (WSAppRecord *)obj;
            if([app pid] <= 0)
                continue;
            BOOL isBg = ([app skipSwitcher] ||
                         [[app bundleID] isEqualToString:@"com.ravynos.LoginWindow"]);
            if(!req.includeBackground && isBg)
                continue;

            struct wsRPCRunningAppInfo *e = &entries[outCount++];
            e->pid = (int32_t)[app pid];
            e->isActive = (app == curApp) ? 1 : 0;
            e->isBackground = isBg ? 1 : 0;
            wsCopyCString(e->bundleID, sizeof(e->bundleID), app.bundleID);
            wsCopyCString(e->name, sizeof(e->name), wsAppDisplayName(app));
            wsCopyCString(e->path, sizeof(e->path), wsBundlePathFromExePath(app.path));
        }
    }

    size_t replySize = sizeof(struct wsRPCRunningAppsReplyHeader) +
        (size_t)outCount * sizeof(struct wsRPCRunningAppInfo);
    uint8_t *replyBuf = calloc(1, replySize);
    if(replyBuf != NULL) {
        struct wsRPCRunningAppsReplyHeader *hdr = (struct wsRPCRunningAppsReplyHeader *)replyBuf;
        hdr->code = kWSRunningAppsQuery;
        hdr->len = (uint32_t)(replySize - sizeof(struct wsRPCBase));
        hdr->count = outCount;
        if(curApp != nil && [curApp isKindOfClass:[WSAppRecord class]] && [curApp pid] > 0) {
            hdr->activePID = (int32_t)[curApp pid];
            wsCopyCString(hdr->activeBundleID, sizeof(hdr->activeBundleID), curApp.bundleID);
            wsCopyCString(hdr->activeName, sizeof(hdr->activeName), wsAppDisplayName(curApp));
            wsCopyCString(hdr->activePath, sizeof(hdr->activePath), wsBundlePathFromExePath(curApp.path));
        }
        if(outCount > 0 && entries != NULL) {
            memcpy(replyBuf + sizeof(struct wsRPCRunningAppsReplyHeader),
                   entries, (size_t)outCount * sizeof(struct wsRPCRunningAppInfo));
        }
        [self sendInlineData:replyBuf length:(int)replySize withCode:MSG_ID_RPC toPort:msg->descriptor.name];
        free(replyBuf);
    }
    free(entries);
}

-(void)rpcWindowListCreateImage:(PortMessage *)msg {
    if(msg->msgh_descriptor_count == 0 || msg->descriptor.name == MACH_PORT_NULL)
        return;

    struct wsRPCWindowListImageReply reply;
    memset(&reply, 0, sizeof(reply));
    reply.code = kWSWindowListCreateImage;
    reply.len = sizeof(reply) - sizeof(struct wsRPCBase);

    size_t minReqSize = offsetof(struct wsRPCWindowListImageRequest, windowIDs);
    if(msg->len < minReqSize) {
        [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
        return;
    }

    struct wsRPCWindowListImageRequest req;
    memset(&req, 0, sizeof(req));
    size_t copyBytes = msg->len;
    if(copyBytes > sizeof(req))
        copyBytes = sizeof(req);
    memcpy(&req, msg->data, copyBytes);

    uint32_t reqCount = req.windowCount;
    if(reqCount > WS_IMAGE_MAX_WINDOWS)
        reqCount = WS_IMAGE_MAX_WINDOWS;
    size_t maxAvailIDs = (copyBytes - minReqSize) / sizeof(uint32_t);
    if(reqCount > (uint32_t)maxAvailIDs)
        reqCount = (uint32_t)maxAvailIDs;

    if(reqCount > 0) {
        pthread_mutex_lock(&renderLock);
        double sw = _geometry.size.width;
        double sh = _geometry.size.height;
        if((sw <= 0 || sh <= 0) && fb != nil) {
            NSRect fbg = [fb geometry];
            sw = fbg.size.width;
            sh = fbg.size.height;
        }

        WSWindowRecord *matched[WS_IMAGE_MAX_WINDOWS];
        uint32_t matchCount = 0;

        for(uint32_t k = 0; k < reqCount; ++k) {
            uint32_t wid = req.windowIDs[k];
            if(wid == 0)
                continue;
            WSWindowRecord *found = nil;
            for(int lvl = kCGNumReservedWindowLevels - 1; lvl >= 0 && found == nil; --lvl) {
                NSArray *wins = _windows[lvl];
                NSUInteger cnt = [wins count];
                for(NSUInteger idx = 0; idx < cnt; ++idx) {
                    WSWindowRecord *w = [wins objectAtIndex:idx];
                    if((uint32_t)w.number == wid) {
                        found = w;
                        break;
                    }
                }
            }
            if(found == nil || found.state == CLOSED)
                continue;
            if(found.surface == NULL || found.surfaceBuf == NULL)
                continue;
            if(found.geometry.size.width <= 0 || found.geometry.size.height <= 0)
                continue;
            matched[matchCount++] = found;
        }

        if(matchCount > 0 && sh > 0) {
            CGRect capRect = CGRectZero;
            BOOL validRect = NO;

            if(req.isNullRect) {
                for(uint32_t k = 0; k < matchCount; ++k) {
                    WSWindowRecord *w = matched[k];
                    double wx = w.geometry.origin.x;
                    double wy = sh - (w.geometry.origin.y + w.geometry.size.height);
                    double ww = w.geometry.size.width;
                    double wh = w.geometry.size.height;
                    CGRect wr = CGRectMake(wx, wy, ww, wh);
                    capRect = (k == 0) ? wr : CGRectUnion(capRect, wr);
                }
                validRect = YES;
            } else if(req.isInfiniteRect) {
                if(sw > 0 && sh > 0) {
                    capRect = CGRectMake(0, 0, sw, sh);
                    validRect = YES;
                }
            } else if(req.w > 0 && req.h > 0) {
                capRect = CGRectMake(req.x, req.y, req.w, req.h);
                validRect = YES;
            }

            if(validRect) {
                int ix = (int)floor(capRect.origin.x);
                int iy = (int)floor(capRect.origin.y);
                int ix2 = (int)ceil(capRect.origin.x + capRect.size.width);
                int iy2 = (int)ceil(capRect.origin.y + capRect.size.height);
                int iw = ix2 - ix;
                int ih = iy2 - iy;

                if(iw > 0 && ih > 0 && iw <= 8192 && ih <= 8192) {
                    int bpr = iw * 4;
                    size_t imglen = (size_t)bpr * (size_t)ih;
                    int shmid = shmget(IPC_PRIVATE, imglen, IPC_CREAT | 0666);
                    if(shmid < 0) {
                        int64_t max = ((int64_t)imglen + 0xfff) & ~0xfffULL;
                        if(max < 64 * 1024 * 1024) max = 64 * 1024 * 1024;
                        int64_t all = (max * 2) / 4096;
                        sysctlbyname("kern.sysv.shmmax", NULL, NULL, &max, sizeof(max));
                        sysctlbyname("kern.sysv.shmall", NULL, NULL, &all, sizeof(all));
                        shmid = shmget(IPC_PRIVATE, imglen, IPC_CREAT | 0666);
                    }

                    if(shmid >= 0) {
                        uint8_t *p = shmat(shmid, NULL, 0);
                        if(p == NULL || p == (uint8_t *)-1) {
                            shmctl(shmid, IPC_RMID, NULL);
                        } else {
                            memset(p, 0, imglen);
                            {
                                O2Context_builtin *capCtx = [[O2Context_builtin alloc]
                                    initWithBytes:p width:(size_t)iw height:(size_t)ih
                                    bitsPerComponent:8 bytesPerRow:(size_t)bpr
                                    colorSpace:(__bridge O2ColorSpaceRef)[fb colorSpace]
                                    bitmapInfo:kCGBitmapByteOrderDefault | kCGImageAlphaPremultipliedFirst
                                    releaseCallback:NULL releaseInfo:NULL];
                                if(capCtx != nil) {
                                    if(req.imageOption & kCGWindowImageShouldBeOpaque) {
                                        O2ContextSetRGBFillColor(capCtx, 0.0f, 0.0f, 0.0f, 1.0f);
                                        O2ContextFillRect(capCtx, (O2Rect)NSMakeRect(0, 0, iw, ih));
                                    }
                                    if(!(req.imageOption & kCGWindowImageOnlyShadows)) {
                                        double capBottom = sh - ((double)iy + (double)ih);
                                        for(int k = (int)matchCount - 1; k >= 0; --k) {
                                            WSWindowRecord *w = matched[k];
                                            NSRect dst = NSMakeRect(
                                                w.geometry.origin.x - (double)ix,
                                                w.geometry.origin.y - capBottom,
                                                w.geometry.size.width,
                                                w.geometry.size.height);
                                            [capCtx drawImage:w.surface inRect:dst];
                                        }
                                    }
                                    capCtx = nil;
                                }
                            }
                            shmdt(p);
                            reply.shmidPlusOne = (uint32_t)(shmid + 1);
                            reply.width = (uint32_t)iw;
                            reply.height = (uint32_t)ih;
                            reply.bytesPerRow = (uint32_t)bpr;
                        }
                    }
                }
            }
        }
        pthread_mutex_unlock(&renderLock);
    }

    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

// Configuring Displays
-(void)rpcCompleteDisplayConfiguration:(PortMessage *)msg {
    struct _CGDisplayConfigInner *inner = (struct _CGDisplayConfigInner *)msg->data;
    struct wsRPCSimple reply = { {kCGCompleteDisplayConfiguration, 4}, 0 };

    if(logLevel >= WS_INFO)
        NSLog(@"configuring displays. rpc={%u %u}, length %u option %u", 
                inner->rpc.code, inner->rpc.len, inner->length, inner->option);
    int i = sizeof(struct _CGDisplayConfigInner);

    CGError ret = kCGErrorSuccess; // let's be optimistic
 
    while(i < inner->length) {
        char *p = (char *)inner + i;
        int opcode = *(uint32_t *)p;
        switch(opcode) {
            case CGDISPCFG_MIRROR: {
                struct _CGDispCfgMirror *op = p;
                if(logLevel >= WS_INFO)
                    NSLog(@"mirroring: %x %x", op->display, op->primary);
                WSDisplay *display = [self displayWithID:op->display];
                WSDisplay *primary = [self displayWithID:op->primary];
                i += sizeof(struct _CGDispCfgMirror);
                if(display == nil || primary == nil) {
                    ret = kCGErrorIllegalArgument;
                    break;
                }
                if([display mirror:primary] == NO)
                    ret = kCGErrorFailure;
                break;
            }
            case CGDISPCFG_ORIGIN: {
                struct _CGDispCfgOrigin *op = p;
                if(logLevel >= WS_INFO)
                    NSLog(@"set origin: %x %d,%d", op->display, op->x, op->y);
                i += sizeof(struct _CGDispCfgOrigin);
                WSDisplay *display = [self displayWithID:op->display];
                if(display == nil) {
                    ret = kCGErrorIllegalArgument;
                    break;
                }
                if([display setOriginX:op->x Y:op->y] == NO)
                    ret = kCGErrorFailure;
                break;
            }
            case CGDISPCFG_MODE: {
                struct _CGDispCfgMode *op = p;
                if(logLevel >= WS_INFO)
                    NSLog(@"set mode: %x %u %u %.2f %08x", op->display, op->mode.width,
                            op->mode.height, op->mode.refresh, op->mode.flags);
                WSDisplay *display = [self displayWithID:op->display];
                i += sizeof(struct _CGDispCfgMode);
                if(display == nil) {
                    ret = kCGErrorIllegalArgument;
                    break;
                }
                if([display setMode:&op->mode] == NO)
                    ret = kCGErrorFailure;
                break;
            }
            default:
                 NSLog(@"Unknown display configuration command");
                 i = inner->length;
                 break;
        };

        if(ret != kCGErrorSuccess)
            break;
    }

    if(ret == kCGErrorSuccess) {
        [displays makeObjectsPerformSelector:
            inner->option == kCGConfigureForAppOnly
                ? @selector(saveAppConfig)
                : inner->option == kCGConfigureForSession
                    ? @selector(saveSessionConfig)
                    : @selector(savePermanentConfig)
            withObject:nil];
    } else {
        // FIXME: roll back any changes to our saved config if something failed
    }

    reply.val1 = ret;
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcRestorePermanentDisplayConfiguration:(PortMessage *)msg {
    [displays makeObjectsPerformSelector:@selector(restorePermanentConfig) withObject:nil];
}

-(void)rpcDisplayStateFlags:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplayStateFlags, 4}, 0};
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        reply.val1 = [display flags];
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplayMirrorsDisplay:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplayMirrorsDisplay, 4}, 0};
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        WSDisplay *primary = [display mirrorOf];
        if(primary)
            reply.val1 = [primary getDisplayID];
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplayModelNumber:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplayModelNumber, 4}, 0};
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        reply.val1 = [display modelNumber];
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplayPrimaryDisplay:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplayPrimaryDisplay, 4}, args->val1};
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        WSDisplay *primary = [display primaryDisplay];
        if(primary)
            reply.val1 = [primary getDisplayID];
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplayRotation:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplayRotation, 4}, 0};
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        reply.val1 = (uint32_t)[display rotation];
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplayScreenSize:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplayScreenSize, 8}, 0};
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        CGSize size = [display screenSizeMM];
        reply.val1 = (uint32_t)size.width;
        reply.val2 = (uint32_t)size.height;
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplaySerialNumber:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplaySerialNumber, 4}, 0};
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        reply.val1 = [display serialNumber];
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplayUnitNumber:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplayUnitNumber, 4}, 0};
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        reply.val1 = [displays indexOfObject:display];
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplayVendorNumber:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplayVendorNumber, 4}, 0};
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        reply.val1 = [display vendorNumber];
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

// Retrieving Display Parameters
-(void)rpcDisplayBounds:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplayBounds, 16}, 0, 0, 0, 0 };
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        CGRect rect = [display geometry];
        reply.val1 = rect.origin.x;
        reply.val2 = rect.origin.y;
        reply.val3 = rect.size.width;
        reply.val4 = rect.size.height;
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

// Creating and Managing Display Modes
-(void)rpcDisplayCopyDisplayMode:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct {
        struct wsRPCBase base;
        struct CGDisplayMode mode;
    } reply;
    reply.base.code = kCGDisplayCopyDisplayMode;
    reply.base.len = 0;
    
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        reply.base.len = sizeof(struct CGDisplayMode);
        struct CGDisplayMode *mode = [display currentMode];
        memcpy(&reply.mode, mode, sizeof(struct CGDisplayMode));
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplayCopyAllDisplayModes:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct {
        struct wsRPCBase base;
        struct CGDisplayMode mode[32];
    } reply;
    reply.base.code = kCGDisplayCopyAllDisplayModes;
    reply.base.len = 0;
    
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        CFArrayRef allModes = [display allModes];
        for(int i = 0; i < CFArrayGetCount(allModes); ++i) {
            memcpy(&reply.mode[i], CFArrayGetValueAtIndex(allModes, i), sizeof(struct CGDisplayMode));
            reply.base.len += sizeof(struct CGDisplayMode);
        }
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplaySetDisplayMode:(PortMessage *)msg {
    struct wsRPCSimple *args = (struct wsRPCSimple *)msg->data;
    struct wsRPCSimple reply = { {kCGDisplaySetDisplayMode, 4}, kCGErrorIllegalArgument, 0, 0, 0 };
    
    WSDisplay *display = [self displayWithID:args->val1];
    if(display) {
        struct CGDisplayMode *mode = &(args->val2);
        if([display setMode:mode]) {
            reply.val1 = kCGErrorSuccess;
            /* Present the new logical size immediately: repaint everything and
             * clear the scanout so stale pixels of the old size do not show. */
            _geometry.size = NSMakeSize(mode->width, mode->height);
            [self markFullSceneDirty];
            [self markDamageRect:_geometry];
        } else
            reply.val1 = kCGErrorFailure;
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

// Adjusting Display Gamma
-(void)rpcSetDisplayTransferByFormula:(PortMessage *)msg {
    struct {
        struct wsRPCBase base;
        uint32_t display;
        CGGammaValue vals[9];
    } *data = msg->data;

    int ret = kCGErrorIllegalArgument;
    WSDisplay *display = [self displayWithID:data->display];
    int count = 0;
    if(display)
        count = [display gammaTableSize];

    float *red, *green, *blue;
    float redMin, redMax, redGamma;
    float greenMin, greenMax, greenGamma;
    float blueMin, blueMax, blueGamma;

    if(count > 0) {
        redMin = data->vals[0];
        redMax = data->vals[1];
        redGamma = data->vals[2];
        greenMin = data->vals[3];
        greenMax = data->vals[4];
        greenGamma = data->vals[5];
        blueMin = data->vals[6];
        blueMax = data->vals[7];
        blueGamma = data->vals[8];

        /* count + 1 entries: indices 0..count-1 are filled by the loop below,
         * and the final entry is written at index `count` by the
         * red[count]/green[count]/blue[count] assignments further down.
         * Allocating exactly `count` floats overflowed the heap block by one
         * float (4 bytes) on every call -- the write landed just past the
         * allocation and, depending on the heap layout, corrupted adjacent
         * metadata.  Allocate count + 1. */
        red = malloc(sizeof(float)*(count + 1));
        green = malloc(sizeof(float)*(count + 1));
        blue = malloc(sizeof(float)*(count + 1));
    }

    ret = kCGErrorFailure;
    if(red && green && blue && count > 2) {
        red[0] = redMin + ((redMax - redMin) * pow(0, redGamma)); 
        green[0] = greenMin + ((greenMax - greenMin) * pow(0.0, greenGamma)); 
        blue[0] = blueMin + ((blueMax - blueMin) * pow(0, blueGamma)); 

        float increment = 1.0/(float)(count - 2);
        int j = 1;
        for(float i = increment; j < count && i < 1.0; i += increment) {
            red[j] = redMin + ((redMax - redMin) * pow(i, redGamma));
            green[j] = greenMin + ((greenMax - greenMin) * pow(i, greenGamma));
            blue[j] = blueMin + ((blueMax - blueMin) * pow(i, blueGamma));
            ++j;
        }

        red[count] = redMin + ((redMax - redMin) * pow(1.0, redGamma)); 
        green[count] = greenMin + ((greenMax - greenMin) * pow(1.0, greenGamma)); 
        blue[count] = blueMin + ((blueMax - blueMin) * pow(1.0, blueGamma)); 
        
        ret = [display loadGammaTable:red green:green blue:blue] ? kCGErrorSuccess : kCGErrorFailure;

        free(red);
        free(green);
        free(blue);
    }

    struct wsRPCSimple reply = { {kCGSetDisplayTransferByFormula, 4}, 0, 0, 0, 0 };
    reply.val1 = ret;
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcGetDisplayTransferByFormula:(PortMessage *)msg {
    struct {
        struct wsRPCBase base;
        uint32_t display;
        CGGammaValue vals[9];
    } *data = msg->data;

    int ret = kCGErrorIllegalArgument;
    WSDisplay *display = [self displayWithID:data->display];
    int count = 0;
    if(display)
        count = [display gammaTableSize];

    float *red = NULL, *green = NULL, *blue = NULL;
    if(count > 0) {
        red = malloc(sizeof(float)*count);
        green = malloc(sizeof(float)*count);
        blue = malloc(sizeof(float)*count);
    }

    ret = kCGErrorFailure;
    data->vals[0] = 1; // redMin
    data->vals[1] = 0; // redMax
    data->vals[3] = 1; // greenMin
    data->vals[4] = 0; // greenMax
    data->vals[6] = 1; // blueMin
    data->vals[7] = 0; // blueMax

    float gamma;
    if(red && green && blue && count > 0) {
        [display getGammaTablesWithCapacity:count red:red green:green blue:blue];

        for(int i = 0; i < count; ++i) {
            gamma = red[i];
            if(gamma < data->vals[0])
                data->vals[0] = gamma; // new minimum
            if(gamma > data->vals[1])
                data->vals[1] = gamma; // new maximum

            gamma = green[i];
            if(gamma < data->vals[3])
                data->vals[3] = gamma; // new minimum
            if(gamma > data->vals[4])
                data->vals[4] = gamma; // new maximum

            gamma = blue[i];
            if(gamma < data->vals[6])
                data->vals[6] = gamma; // new minimum
            if(gamma > data->vals[7])
                data->vals[7] = gamma; // new maximum
        }

        [display getGammaCoefficientRed:&data->vals[2] green:&data->vals[5] blue:&data->vals[8]];
        ret = kCGErrorSuccess;
    }

    free(red);
    free(green);
    free(blue);

    data->base.len = 3 * count  * sizeof(CGGammaValue) + 4;
    if(data->base.len > sizeof(msg->data))
        data->base.len = sizeof(msg->data);
    data->display = ret;
    [self sendInlineData:msg->data length:sizeof(msg->data) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcSetDisplayTransferByTable:(PortMessage *)msg {
    struct wsRPCSimple *args = msg->data;
    int len = args->base.len - 4;
    int entries = len / (3*sizeof(CGGammaValue));

    int ret = kCGErrorIllegalArgument;
    WSDisplay *display = [self displayWithID:args->val1];

    if(display) {
        ret = kCGErrorFailure;
        int count = [display gammaTableSize];

        float *red = malloc(sizeof(float)*count);
        float *green = malloc(sizeof(float)*count);
        float *blue = malloc(sizeof(float)*count);

        float *p = &(args->val2);
        for(int i = 0; i < count && i < entries; ++i) {
            float r = *p++;
            float g = *p++;
            float b = *p++;
            if(red)
                red[i] = r;
            if(green)
                green[i] = g;
            if(blue)
                blue[i] = b;
        }
        if(red && green && blue)
            ret = [display loadGammaTable:red green:green blue:blue] ? kCGErrorSuccess : kCGErrorFailure;

        free(red);
        free(green);
        free(blue);
    }

    struct wsRPCSimple reply = { {kCGSetDisplayTransferByTable, 4}, 0, 0, 0, 0 };
    reply.val1 = ret;
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcGetDisplayTransferByTable:(PortMessage *)msg {
    struct wsRPCSimple *args = msg->data;
    WSDisplay *display = [self displayWithID:args->val1];

    struct { CGGammaValue r; CGGammaValue g; CGGammaValue b; } *vals = &(args->val1);
    if(display) {
        int count = [display gammaTableSize];

        float *red = malloc(sizeof(float)*count);
        float *green = malloc(sizeof(float)*count);
        float *blue = malloc(sizeof(float)*count);
        if(red && green && blue && count > 0) {
            [display getGammaTablesWithCapacity:count red:red green:green blue:blue];

            int i = 0;
            while(i < count && (uint8_t *)(vals + 1) <= (msg->data + sizeof(msg->data))) {
                vals->r = red[i];
                vals->g = green[i];
                vals->b = blue[i];
                ++vals;
                ++i;
            }
        }

        free(red);
        free(green);
        free(blue);
    }
    args->base.len = (uint8_t *)vals - msg->data;
    [self sendInlineData:msg->data length:sizeof(msg->data) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcSetDisplayTransferByByteTable:(PortMessage *)msg {
    struct wsRPCSimple *args = msg->data;
    int len = args->base.len - 4;
    int entries = len / 3;

    int ret = kCGErrorIllegalArgument;
    WSDisplay *display = [self displayWithID:args->val1];

    if(display) {
        ret = kCGErrorFailure;
        int count = [display gammaTableSize];

        uint8_t *red = malloc(count);
        uint8_t *green = malloc(count);
        uint8_t *blue = malloc(count);

        float *p = &(args->val2);
        for(int i = 0; i < count && i < entries; ++i) {
            uint8_t r = *p++;
            uint8_t g = *p++;
            uint8_t b = *p++;
            if(red)
                red[i] = r;
            if(green)
                green[i] = g;
            if(blue)
                blue[i] = b;
        }
        if(red && green && blue)
            ret = [display load8BitGammaTable:red green:green blue:blue] ? kCGErrorSuccess : kCGErrorFailure;
    }

    struct wsRPCSimple reply = { {kCGSetDisplayTransferByByteTable, 4}, 0, 0, 0, 0 };
    reply.val1 = ret;
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplayRestoreColorSyncSettings:(PortMessage *)msg {
    [displays makeObjectsPerformSelector:@selector(loadDefaultGamma) withObject:nil];
}

-(void)rpcDisplayGammaTableCapacity:(PortMessage *)msg {
    struct wsRPCSimple *args = msg->data;
    int ret = 0;
    WSDisplay *display = [self displayWithID:args->val1];
    struct wsRPCSimple reply = { {kCGDisplayGammaTableCapacity, 4}, 0, 0, 0, 0 };
    reply.val1 = display ? [display gammaTableSize] : 0;
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

// Controlling the Mouse Cursor
-(void)rpcDisplayHideCursor:(PortMessage *)msg {
    int ret = kCGErrorCannotComplete;
    if(msg->pid == [curApp pid]) {
        cursorHideCount++;
        ret = kCGErrorSuccess;
    }
    /* The cursor is drawn only when cursorHideCount == 0, so an unbalanced hide leaves
     * the pointer invisible for every later frame -- exactly what the screendump cursor
     * test reports as "no clusters". Log it because no screenshot reveals this state. */
    fprintf(stderr, "[WS] HIDE pid=%u n=%d\n", msg->pid, cursorHideCount);
    /* The cursor is part of the composited frame now that only damage is
     * repainted, so hiding it has to repaint the box it occupied. */
    if(input != nil) {
        NSPoint cp = [input pointerPos];
        [self markDamageRect:WSCursorDamageRect(cp.x, cp.y)];
    }
    struct wsRPCSimple data;
    data.base.code = kCGDisplayHideCursor;
    data.base.len = 4;
    data.val1 = ret;
    [self sendInlineData:&data length:sizeof(data) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplayShowCursor:(PortMessage *)msg {
    int ret = kCGErrorCannotComplete;
    if(msg->pid == [curApp pid]) {
        /* Never let an unbalanced show drive the counter negative: hides from a later
         * app would otherwise be swallowed silently. */
        if(cursorHideCount > 0)
            cursorHideCount--;
        ret = kCGErrorSuccess;
    }
    fprintf(stderr, "[WS] SHOW pid=%u n=%d\n", msg->pid, cursorHideCount);
    if(input != nil) {
        NSPoint cp = [input pointerPos];
        [self markDamageRect:WSCursorDamageRect(cp.x, cp.y)];
    }
    struct wsRPCSimple data;
    data.base.code = kCGDisplayShowCursor;
    data.base.len = 4;
    data.val1 = ret;
    [self sendInlineData:&data length:sizeof(data) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcDisplayMoveCursorToPoint:(PortMessage *)msg {
    struct wsRPCSimple *data = msg->data;
    int ret = kCGErrorIllegalArgument;
    WSDisplay *display = [self displayWithID:data->val1];

    if(display) {
        ret = kCGErrorSuccess;
        CGRect bounds = [display geometry];
#if defined(__linux__)
         double x = clipTo(data->val2, bounds.origin.x, bounds.size.width);
         double y = clipTo(data->val3, bounds.origin.y, bounds.size.height);
         [input setPointerPos:NSMakePoint(x, y)];
#endif
    }
    struct wsRPCSimple reply;
    reply.base.code = kCGDisplayMoveCursorToPoint;
    reply.base.len = 4;
    reply.val1 = ret;
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcAssociateMouseAndMouseCursorPosition:(PortMessage *)msg {
    struct wsRPCSimple data;
    int ret = kCGErrorFailure;

    WSAppRecord *app = [self findAppByPID:msg->pid];
    if(app == nil)
        app = [apps objectForKey:[NSString stringWithCString:msg->bundleID]];
    if(app != nil && ![app isKindOfClass:[WSAppRecord class]])
        app = nil;
    if(app) {
        ret = kCGErrorSuccess;
        [app mouseCursorConnected:((struct wsRPCSimple *)msg->data)->val1];
    }
    data.base.code = kCGAssociateMouseAndMouseCursorPosition;
    data.base.len = 4;
    data.val1 = ret;
    [self sendInlineData:&data length:sizeof(data) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

// FIXME: this should be in Global Coordinate Space (all displays)
-(void)rpcWarpMouseCursorPosition:(PortMessage *)msg {
    struct wsRPCSimple *data = msg->data;
    int ret = kCGErrorIllegalArgument;
    WSDisplay *display = [self displayWithID:data->val1];

    if(display) {
        ret = kCGErrorSuccess;
        CGRect bounds = [display geometry];
#if defined(__linux__)
         double x = clipTo(data->val2, bounds.origin.x, bounds.size.width);
         double y = clipTo(data->val3, bounds.origin.y, bounds.size.height);
         [input setPointerPos:NSMakePoint(x, y)];
#endif
    }

    struct wsRPCSimple reply;
    reply.base.code = kCGWarpMouseCursorPosition;
    reply.base.len = 4;
    reply.val1 = ret;
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcGetLastMouseDelta:(PortMessage *)msg {
    struct wsRPCSimple data;
#if defined(__linux__)
     NSPoint pos = [input pointerPos];
     data.val1 = pos.x;
     data.val2 = pos.y;
#endif
    [self sendInlineData:&data length:sizeof(data) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcWindowCreate:(PortMessage *)msg {
    struct wsRPCSimple reply = { {kWSWindowCreate, 4}, kWSErrorFailure, 0, 0, 0 };

    if(msg->len == sizeof(struct wsRPCWindow)) {
        struct wsRPCWindow *data = (struct wsRPCWindow*)msg->data;
        WSAppRecord *app = [self findAppByPID:msg->pid];
        if(app == nil)
            app = [apps objectForKey:[NSString stringWithCString:msg->bundleID]];
        if(app != nil && ![app isKindOfClass:[WSAppRecord class]])
            app = nil;
        if(app != nil) {
            if([self windowCreate:data forApp:app] != 0)
                reply.val1 = kWSErrorSuccess;
        } else {
            NSLog(@"No matching app for rpcWindowCreate! %s %u", msg->bundleID, msg->pid);
        }
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcWindowModifyState:(PortMessage *)msg {
    struct wsRPCSimple reply = { {kWSWindowModifyState, 4}, kWSErrorFailure, 0, 0, 0 };

    if(msg->len == sizeof(struct wsRPCWindow)) {
        struct wsRPCWindow *data = (struct wsRPCWindow*)msg->data;
        WSAppRecord *app = [self findAppByPID:msg->pid];
        if(app == nil)
            app = [apps objectForKey:[NSString stringWithCString:msg->bundleID]];
        if(app != nil && ![app isKindOfClass:[WSAppRecord class]])
            app = nil;
        if(app != nil) {
            [self windowModify:data forApp:app];
            reply.val1 = kWSErrorSuccess;
        } else {
            NSLog(@"No matching app for rpcWindowModifyState! %s %u", msg->bundleID, msg->pid);
        }
    }
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}

-(void)rpcWindowDestroy:(PortMessage *)msg {
    if(msg->len == sizeof(struct wsRPCWindow)) {
        struct wsRPCWindow *data = (struct wsRPCWindow*)msg->data;
        WSAppRecord *app = [self findAppByPID:msg->pid];
        if(app == nil)
            app = [apps objectForKey:[NSString stringWithCString:msg->bundleID]];
        if(app != nil && ![app isKindOfClass:[WSAppRecord class]])
            app = nil;
        if(app != nil) {
            WSWindowRecord *winrec = [app removeWindowWithID:data->windowID];
            [self removeWindowFromAllLevels:winrec];
            if(winrec == curWindow) {
                WSWindowRecord *front = nil;
                for(int lvl = kCGNormalWindowLevelKey; lvl >= kCGNormalWindowLevelKey && front == nil; --lvl) {
                    NSMutableArray *list = _windows[lvl];
                    for(NSInteger i = (NSInteger)[list count] - 1; i >= 0; --i) {
                        WSWindowRecord *w = [list objectAtIndex:i];
                        if(w.state == NORMAL && w.app != nil) { front = w; break; }
                    }
                }
                WSAppRecord *oldApp = curApp;
                curWindow = front;
                curApp = front != nil ? (WSAppRecord *)[front app] : nil;
                if(front != nil) [self switchFromApp:oldApp toWindow:front];
            }
        } else {
            NSLog(@"No matching app for rpcWindowDestroy! %s %u", msg->bundleID, msg->pid);
        }
    }
}

/* App management. If a window number is included (and found), make it the active
 * window. If not, just activate the app and let it choose a window. Dock calls this
 * with window = 0 to activate a running app, and with a windowID to restore a
 * miniaturized window.
 */
-(void)rpcApplicationActivate:(PortMessage *)msg {
    struct wsRPCWindow *data = (struct wsRPCWindow *)msg->data;
    const char *bundleID = (const char *)((msg->data)+sizeof(struct wsRPCWindow));
    size_t bundleIDLimit = (msg->len > sizeof(struct wsRPCWindow)) ?
        (size_t)(msg->len - sizeof(struct wsRPCWindow)) : 0;
    size_t bundleIDLength = bundleIDLimit > 0 ? strnlen(bundleID,bundleIDLimit) : 0;
    char bundleIDBuffer[256];
    WSAppRecord *app;

    if(bundleIDLength >= sizeof(bundleIDBuffer))
        bundleIDLength = sizeof(bundleIDBuffer) - 1;
    memcpy(bundleIDBuffer,bundleID,bundleIDLength);
    bundleIDBuffer[bundleIDLength] = '\0';

    app = [apps objectForKey:[NSString stringWithCString:bundleIDBuffer]];
    if(app != nil && ![app isKindOfClass:[WSAppRecord class]])
        app = nil;

    if(app != nil) {
        WSAppRecord *oldApp = curApp;
        WSWindowRecord *winrec = [app windowWithID:data->windowID];
        if(winrec != nil)
            winrec.state = winrec.prevState; // deminiaturize to previous state 
        else {
            // Dock has called this to activate an app. Check for minimized windows.
            NSArray *wins = [app windows];
            WSWindowRecord *restore = nil;
            BOOL visWindows = NO;
            for(int x = (int)[wins count] - 1; x >= 0; --x) {
                WSWindowRecord *w = [wins objectAtIndex:x];
                if(w.state != MINIMIZED && w.state != HIDDEN && w.state != CLOSED) {
                    winrec = w;
                    visWindows = YES;
                    break;
                } else if(w.state == MINIMIZED && restore == nil)
                    restore = w;
            }
            if(!visWindows) {
                winrec = nil;
                if(restore != nil) {
                    // No visible windows but something is minimized - restore it
                    // Otherwise we activate the app and let it choose one
                    restore.state = restore.prevState;
                    winrec = restore;
                }
            }
        }

        /* [WSACT] bounded: one line per activate RPC naming the decision,
         * because the Dock-restore intermittency lives somewhere in this
         * chain and the harness cannot see inside it. */
        static int wsactTrace;
        if(wsactTrace++ < 40)
            NSLog(@"[WSACT] bundle=%s win=%d -> winrec=%d state=%d",
                  bundleIDBuffer, (int)data->windowID,
                  winrec ? (int)winrec.number : -1,
                  winrec ? (int)winrec.state : -1);
        if(winrec != nil) {
            winrec.state = NORMAL;
            [self bringWindowToFront:winrec];
            [self markDamageRect:NSInsetRect(winrec.geometry, -16, -16)];
        }

        curApp = app;
        [self switchFromApp:oldApp toWindow:winrec];
        // now tell Dock and the app about the window state changes
        if(winrec != nil) {
            data->windowID = winrec.number;
            data->state = winrec.state;
            [self updateClientWindowState:winrec];
        }
        [self notifyDock:data length:sizeof(struct wsRPCWindow) 
                withCode:CODE_WINDOW_STATE forApp:app];
    } else {
        NSLog(@"No matching app for rpcApplicationActivate! %s", msg->bundleID);
    }
}

-(void)rpcApplicationList:(PortMessage *)msg {
    WSAppRecord *dock = [apps objectForKey:@"com.ravynos.Dock"];
    if(dock != nil && [dock port] != MACH_PORT_NULL) {
        for(NSString *key in [apps allKeys]) {
            if([key isEqualToString:@"com.ravynos.Dock"] ||
               [key isEqualToString:@"com.ravynos.SystemUIServer"] ||
               [key isEqualToString:@"com.ravynos.LoginWindow"])
                continue;
            WSAppRecord *rec = [apps objectForKey:key];
            if(!rec || ![rec isKindOfClass:[WSAppRecord class]] || rec.pid <= 0)
                continue;
            Message note = {0};
            note.header.msgh_remote_port = [dock port];
            note.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
            note.header.msgh_id = MSG_ID_INLINE;
            note.header.msgh_size = sizeof(note) - sizeof(mach_msg_trailer_t);
            note.code = CODE_APP_LAUNCHED;
            note.pid = rec.pid;
            note.len = [rec.path length];
            strncpy(note.data, [rec.path UTF8String], PATH_MAX);
            strncpy(note.bundleID, [rec.bundleID UTF8String], sizeof(note.bundleID));
            mach_msg((mach_msg_header_t *)&note, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
                    sizeof(note) - sizeof(mach_msg_trailer_t),
                    0, MACH_PORT_NULL, 100 /* ms timeout */, MACH_PORT_NULL);
            fprintf(stderr, "[WS] replay CODE_APP_LAUNCHED to Dock for %s pid=%u\n",
                [rec.bundleID UTF8String], rec.pid);
        }
    }
    struct wsRPCSimple reply = { {kWSApplicationList, 4}, kWSErrorSuccess, 0, 0, 0 };
    [self sendInlineData:&reply length:sizeof(reply) withCode:MSG_ID_RPC toPort:msg->descriptor.name];
}
- (void)receiveMachMessage {
    ReceiveMessage msg = {0};
    mach_msg_return_t result = mach_msg((mach_msg_header_t *)&msg, MACH_RCV_MSG, 0, sizeof(msg),
        _servicePort, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
    if(result != MACH_MSG_SUCCESS) {
        char errbuf[128];
        int n = snprintf(errbuf, sizeof(errbuf), "[WS] receiveMachMessage error 0x%x\n", result);
        write(2, errbuf, n);
    } else {
        switch(msg.msg.header.msgh_id) {
            case MSG_ID_RPC: { // new style synchronous RPC calls
                /* Serialise against the kqueue thread's app removal; the RPC
                 * handlers resolve an app record and then use it. */
                pthread_mutex_lock(&appsLock);
                mach_port_t reply = MACH_PORT_NULL;
                if(msg.portMsg.msgh_descriptor_count > 0)
                    reply = msg.portMsg.descriptor.name;
                pid_t pid = msg.portMsg.pid;
                NSString *bundleID = nil;
                if(msg.portMsg.bundleID[0] != '\0') {
                    msg.portMsg.bundleID[sizeof(msg.portMsg.bundleID) - 1] = '\0'; // ensure null terminated
                    bundleID = [NSString stringWithCString:msg.portMsg.bundleID];
                } else
                    bundleID = [NSString stringWithFormat:@"unix.%u", pid];
                struct wsRPCBase *base = (struct wsRPCBase *)msg.portMsg.data;

                if(logLevel >= WS_WARNING)
                    NSLog(@"RPC[%@ %u] reply %u data len %u code %u", bundleID, pid, reply, msg.portMsg.len, base->code);
                if(base->len > sizeof(msg.portMsg.data) - sizeof(struct wsRPCBase)) {
                    NSLog(@"RPC[%@ %u] rejected code %u request with oversized data block of %u bytes",
                            base->code, base->len);
                    pthread_mutex_unlock(&appsLock);
                    return;
                }

                switch(base->code) {
                    // Quartz Display Services (CoreGraphics)
                    case kCGMainDisplayID: [self rpcMainDisplayID:&msg.portMsg]; break;
                    case kCGGetOnlineDisplayList: [self rpcGetOnlineDisplayList:&msg.portMsg]; break;
                    case kCGGetActiveDisplayList: [self rpcGetActiveDisplayList:&msg.portMsg]; break;
                    case kCGGetDisplaysWithOpenGLDisplayMask: [self rpcGetDisplaysWithOpenGLDisplayMask:&msg.portMsg];
                                                              break;
                    case kCGGetDisplaysWithPoint: [self rpcGetDisplaysWithPoint:&msg.portMsg]; break;
                    case kCGGetDisplaysWithRect: [self rpcGetDisplaysWithRect:&msg.portMsg]; break;
                    case kCGOpenGLDisplayMaskToDisplayID: [self rpcOpenGLDisplayMaskToDisplayID:&msg.portMsg];
                                                          break;
                    case kCGDisplayIDToOpenGLDisplayMask: [self rpcDisplayIDToOpenGLDisplayMask:&msg.portMsg];
                                                          break;
                    case kCGDisplayCaptureWithOptions: [self rpcDisplayCapture:&msg.portMsg]; break;
                    case kCGDisplayRelease: [self rpcDisplayRelease:&msg.portMsg]; break;
                    case kCGCaptureAllDisplaysWithOptions: [self rpcCaptureAllDisplays:&msg.portMsg]; break;
                    case kCGReleaseAllDisplays: [self rpcReleaseAllDisplays:&msg.portMsg]; break;
                    case kCGDisplayGetDrawingContext: [self rpcDisplayGetDrawingContext:&msg.portMsg]; break;
                    case kCGDisplayCreateImageForRect: [self rpcDisplayCreateImageForRect:&msg.portMsg]; break;
                    case kWSGetPointerPosition: [self rpcGetPointerPosition:&msg.portMsg]; break;
                    case kWSWindowCreateImage: [self rpcWindowCreateImage:&msg.portMsg]; break;
                    case kCGDisplayBounds: [self rpcDisplayBounds:&msg.portMsg]; break;
                    case kCGDisplayStateFlags: [self rpcDisplayStateFlags:&msg.portMsg]; break; 
                    case kCGDisplayMirrorsDisplay: [self rpcDisplayMirrorsDisplay:&msg.portMsg]; break; 
                    case kCGDisplayModelNumber: [self rpcDisplayModelNumber:&msg.portMsg]; break; 
                    case kCGDisplayPrimaryDisplay: [self rpcDisplayPrimaryDisplay:&msg.portMsg]; break; 
                    case kCGDisplayRotation: [self rpcDisplayRotation:&msg.portMsg]; break; 
                    case kCGDisplayScreenSize: [self rpcDisplayScreenSize:&msg.portMsg]; break; 
                    case kCGDisplaySerialNumber: [self rpcDisplaySerialNumber:&msg.portMsg]; break; 
                    case kCGDisplayUnitNumber: [self rpcDisplayUnitNumber:&msg.portMsg]; break; 
                    case kCGDisplayVendorNumber: [self rpcDisplayVendorNumber:&msg.portMsg]; break; 
                    case kCGCompleteDisplayConfiguration: [self rpcCompleteDisplayConfiguration:&msg.portMsg]; break;
                    case kCGRestorePermanentDisplayConfiguration: [self rpcRestorePermanentDisplayConfiguration:&msg.portMsg]; break;
                    case kCGDisplayCopyDisplayMode: [self rpcDisplayCopyDisplayMode:&msg.portMsg]; break;
                    case kCGDisplayCopyAllDisplayModes: [self rpcDisplayCopyAllDisplayModes:&msg.portMsg]; break;
                    case kCGDisplaySetDisplayMode: [self rpcDisplaySetDisplayMode:&msg.portMsg]; break;
                    case kCGSetDisplayTransferByFormula: [self rpcSetDisplayTransferByFormula:&msg.portMsg]; break;
                    case kCGGetDisplayTransferByFormula: [self rpcGetDisplayTransferByFormula:&msg.portMsg]; break;
                    case kCGSetDisplayTransferByTable: [self rpcSetDisplayTransferByTable:&msg.portMsg]; break;
                    case kCGGetDisplayTransferByTable: [self rpcGetDisplayTransferByTable:&msg.portMsg]; break;
                    case kCGSetDisplayTransferByByteTable: [self rpcSetDisplayTransferByByteTable:&msg.portMsg]; break;
                    case kCGDisplayRestoreColorSyncSettings: [self rpcDisplayRestoreColorSyncSettings:&msg.portMsg]; break;
                    case kCGDisplayGammaTableCapacity: [self rpcDisplayGammaTableCapacity:&msg.portMsg]; break;
                    case kCGDisplayHideCursor: [self rpcDisplayHideCursor:&msg.portMsg]; break;
                    case kCGDisplayShowCursor: [self rpcDisplayShowCursor:&msg.portMsg]; break;
                    case kCGDisplayMoveCursorToPoint: [self rpcDisplayMoveCursorToPoint:&msg.portMsg]; break;
                    case kCGAssociateMouseAndMouseCursorPosition: [self rpcAssociateMouseAndMouseCursorPosition:&msg.portMsg]; break;
                    case kCGWarpMouseCursorPosition: [self rpcWarpMouseCursorPosition:&msg.portMsg]; break;
                    case kCGGetLastMouseDelta: [self rpcGetLastMouseDelta:&msg.portMsg]; break;
                    // Window Management (AppKit)
                    case kWSWindowCreate: [self rpcWindowCreate:&msg.portMsg]; break;
                    case kWSWindowDestroy: [self rpcWindowDestroy:&msg.portMsg]; break;
                    case kWSWindowModifyState: [self rpcWindowModifyState:&msg.portMsg]; break;
                    // App management (Dock)
                    case kWSApplicationActivate: [self rpcApplicationActivate:&msg.portMsg]; break;
                    case kWSApplicationList: [self rpcApplicationList:&msg.portMsg]; break;
                    case kWSDragHitTest: [self rpcDragHitTest:&msg.portMsg]; break;
                    case kWSRequestCapture: [self rpcRequestCapture:&msg.portMsg]; break;
                    case kWSWindowListQuery: [self rpcWindowListQuery:&msg.portMsg]; break;
                    case kWSRunningAppsQuery: [self rpcRunningAppsQuery:&msg.portMsg]; break;
                    case kWSWindowListCreateImage: [self rpcWindowListCreateImage:&msg.portMsg]; break;
                }
                pthread_mutex_unlock(&appsLock);
                break;
            }
            case MSG_ID_PORT:
            {
                mach_port_t port = msg.portMsg.descriptor.name;
                pid_t pid = msg.portMsg.pid;
                NSString *bundleID = [NSString stringWithCString:msg.portMsg.bundleID];                if(logLevel >= WS_INFO)
                    NSLog(@"Port registration received from %@ pid %u for port %u", bundleID, pid, port);
                pthread_mutex_lock(&appsLock);
                NSString *pidKey = [[NSString alloc] initWithFormat:@"%d", (int)pid];
                WSAppRecord *rec = [pidApps objectForKey:pidKey];
                if(rec && ![rec isKindOfClass:[WSAppRecord class]])
                    rec = nil;
                if(rec && ![rec.bundleID isEqualToString:bundleID]) {
                    /* The pid was recycled: this record belongs to a process
                     * that died without an exit-watched reap (the login
                     * child and LoadingWindow are deliberately never passed
                     * to watchForProcessExit:, and the kernel reassigns
                     * the lowest free pid, so desktop forks land on them).
                     * Reusing the record keeps the dead app's bundleID, and
                     * every later RPC from the new process is then resolved
                     * to the old app -- measured as Filer's windows created
                     * under com.ravynos.Dock, leaving Filer's own app record
                     * windowless and the desktop bare.  Drop it and make a
                     * fresh identity instead. */
                    if([apps objectForKey:rec.bundleID] == rec)
                        [apps removeObjectForKey:rec.bundleID];
                    rec = nil;
                }
                if(!rec) {
                    rec = [WSAppRecord new];
                    rec.bundleID = bundleID;
                    if([bundleID isEqualToString:@"com.ravynos.SystemUIServer"] ||
                            [bundleID isEqualToString:@"com.ravynos.Dock"])
                        [rec skipSwitcher:YES];
                    [pidApps setObject:rec forKey:pidKey];
                }
                fprintf(stderr, "[WS] t=%ld REGISTER bundle=%s pid=%u%s\n",
                    WSNow_ms(), [bundleID UTF8String], pid,
                    (port != MACH_PORT_NULL && port != MACH_PORT_DEAD) ? "" : " (port dead)");
                /* One record per pid: a second instance of the same bundle
                 * must not steal the first's port (the old code overwrote
                 * rec.pid/rec.port on the shared bundle-keyed record). */
                if(port != MACH_PORT_NULL && port != MACH_PORT_DEAD)
                    rec.port = port;
                rec.pid = pid;
                rec.path = _pathForPID(pid);
                /* Bundle-keyed lookups (Dock activation, menu sync) target
                 * the newest instance. */
                [apps setObject:rec forKey:bundleID];
                pthread_mutex_unlock(&appsLock);


                Message msg = {0};
                pthread_mutex_lock(&appsLock);
                WSAppRecord *dock = [apps objectForKey:@"com.ravynos.Dock"];
                if(dock == nil || ![dock isKindOfClass:[WSAppRecord class]] || [dock port] == MACH_PORT_NULL) {
                    // dock is nil or not ready, skip notification quietly
                } else {
                    msg.header.msgh_remote_port = [dock port];
                    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
                    msg.header.msgh_id = MSG_ID_INLINE;
                    msg.header.msgh_size = sizeof(msg) - sizeof(mach_msg_trailer_t);
                    msg.code = CODE_APP_LAUNCHED;
                    msg.pid = pid;
                    msg.len = [rec.path length];
                    strncpy(msg.data, [rec.path UTF8String], PATH_MAX);
                    strncpy(msg.bundleID, [bundleID UTF8String], sizeof(msg.bundleID));
                    mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
                            sizeof(msg) - sizeof(mach_msg_trailer_t),
                            0, MACH_PORT_NULL, 100 /* ms timeout */, MACH_PORT_NULL);
                }

                if([bundleID isEqualToString:@"com.ravynos.Dock"]) {
                    for(NSString *key in [apps allKeys]) {
                        if([key isEqualToString:@"com.ravynos.Dock"] ||
                           [key isEqualToString:@"com.ravynos.SystemUIServer"] ||
                           [key isEqualToString:@"com.ravynos.LoginWindow"])
                            continue;
                        WSAppRecord *other = [apps objectForKey:key];
                        if(!other || ![other isKindOfClass:[WSAppRecord class]] || other.pid <= 0)
                            continue;
                        Message note = {0};
                        note.header.msgh_remote_port = port;
                        note.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
                        note.header.msgh_id = MSG_ID_INLINE;
                        note.header.msgh_size = sizeof(note) - sizeof(mach_msg_trailer_t);
                        note.code = CODE_APP_LAUNCHED;
                        note.pid = other.pid;
                        note.len = [other.path length];
                        strncpy(note.data, [other.path UTF8String], PATH_MAX);
                        strncpy(note.bundleID, [other.bundleID UTF8String], sizeof(note.bundleID));
                        mach_msg((mach_msg_header_t *)&note, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
                                sizeof(note) - sizeof(mach_msg_trailer_t),
                                0, MACH_PORT_NULL, 100 /* ms timeout */, MACH_PORT_NULL);
                        fprintf(stderr, "[WS] Dock registered: replayed launch for %s pid=%u\n",
                            [other.bundleID UTF8String], other.pid);
                    }
                }
                pthread_mutex_unlock(&appsLock);

                if([bundleID isEqualToString:@"com.ravynos.SystemUIServer"] && [stashedMenus count] > 0) {
                    fprintf(stderr, "[WS] SUI registered; stashed menus=%d\n", (int)[stashedMenus count]);
                    /* The apps that sent menus before SUI came up.  Hand them over
                     * so the menu bar has the frontmost app's menus at login
                     * without requiring the user to click around first. */
                    for(NSString *key in stashedMenus) {
                        NSDictionary *entry = [stashedMenus objectForKey:key];
                        NSData *blob = [entry objectForKey:@"Menu"];
                        if(blob == nil)
                            continue;
                        Message menuMsg = {0};
                        menuMsg.header.msgh_remote_port = port;
                        menuMsg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
                        menuMsg.header.msgh_id = MSG_ID_INLINE;
                        menuMsg.header.msgh_size = sizeof(menuMsg) - sizeof(mach_msg_trailer_t);
                        menuMsg.code = CODE_MENU_FOR_APP;
                        menuMsg.pid = [[entry objectForKey:@"PID"] intValue];
                        NSUInteger blobLen = [blob length];
                        if(blobLen > sizeof(menuMsg.data))
                            blobLen = sizeof(menuMsg.data);
                        strncpy(menuMsg.bundleID, [key UTF8String], sizeof(menuMsg.bundleID));
                        memcpy(menuMsg.data, [blob bytes], blobLen);
                        menuMsg.len = (unsigned)blobLen;
                        mach_msg((mach_msg_header_t *)&menuMsg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
                                sizeof(menuMsg) - sizeof(mach_msg_trailer_t),
                                0, MACH_PORT_NULL, 100 /* ms timeout */, MACH_PORT_NULL);
                        fprintf(stderr, "[WS] SUI registered: replayed menu for %s\n",
                            [key UTF8String]);
                    }
                }

                [self watchForProcessExit:pid record:rec];

                // A newly-launched app becomes the active one
                if(![rec skipSwitcher]) {
                    [self deactivateApp:curApp];
                    pthread_mutex_lock(&appsLock);
                    curApp = [apps objectForKey:bundleID];
                    pthread_mutex_unlock(&appsLock);
                    [self activateApp:curApp];
                }
                break;
            }
            case MSG_ID_INLINE:
            {
                /* Both length and bundleID are sender-controlled.  mach_msg
                 * bounds the message itself, but nothing stops an inline
                 * message claiming a payload larger than data[128*1024];
                 * every handler below trusts len, so clamp it once here.
                 * Likewise force bundleID to be terminated: a 128-byte
                 * identifier otherwise makes stringWithCString read past the
                 * message.  This must stay inside the inline case: the union
                 * overlays PortMessage differently, where these offsets are
                 * part of the RPC descriptor and payload. */
                if(msg.msg.len > sizeof(msg.msg.data))
                    msg.msg.len = (unsigned)sizeof(msg.msg.data);
                msg.msg.bundleID[sizeof(msg.msg.bundleID) - 1] = '\0';
                switch(msg.msg.code) {
                    case CODE_MENU_FOR_APP:
                    {
                        Message menuMsg = {0};
                        if(stashedMenus == nil)
                            stashedMenus = [NSMutableDictionary new];
                        if(msg.msg.len > 0 && (size_t)msg.msg.len <= sizeof(msg.msg.data)) {
                            NSString *bid = [NSString stringWithCString:msg.msg.bundleID];
                            NSData *blob = [NSData dataWithBytes:msg.msg.data length:msg.msg.len];
                            if(bid != nil && blob != nil) {
                                NSDictionary *entry = [NSDictionary dictionaryWithObjectsAndKeys:
                                    blob, @"Menu",
                                    [NSNumber numberWithInt:msg.msg.pid], @"PID",
                                    nil];
                                [stashedMenus setObject:entry forKey:bid];
                            }
                        }
                        pthread_mutex_lock(&appsLock);
                        WSAppRecord *app = [apps objectForKey:@"com.ravynos.SystemUIServer"];
                        if(app == nil || ![app isKindOfClass:[WSAppRecord class]]) {
                            pthread_mutex_unlock(&appsLock);
                            fprintf(stderr, "[WS] MENU bundle=%s len=%d: SUI not registered, stashed\n",
                                msg.msg.bundleID, msg.msg.len);
                            break;
                        }
                        mach_port_t suiPort = [app port];
                        pthread_mutex_unlock(&appsLock);
                        menuMsg.header.msgh_remote_port = suiPort;
                        menuMsg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
                        menuMsg.header.msgh_id = MSG_ID_INLINE;
                        menuMsg.header.msgh_size = sizeof(menuMsg) - sizeof(mach_msg_trailer_t);
                        menuMsg.code = msg.msg.code;
                        menuMsg.pid = msg.msg.pid;
                        strncpy(menuMsg.bundleID, msg.msg.bundleID, sizeof(menuMsg.bundleID));
                        memcpy(menuMsg.data, msg.msg.data, msg.msg.len);
                        menuMsg.len = msg.msg.len;
                        mach_msg((mach_msg_header_t *)&menuMsg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
                                sizeof(menuMsg) - sizeof(mach_msg_trailer_t),
                                0, MACH_PORT_NULL, 100 /* ms timeout */, MACH_PORT_NULL);
                        fprintf(stderr, "[WS] MENU bundle=%s len=%d relayed to SUI\n",
                            msg.msg.bundleID, msg.msg.len);
                        break;
                    }
                    case CODE_ITEM_CLICKED:
                    {
                        if(curApp == nil) {
                            NSLog(@"Dropping menu click because curApp is nil!");
                            break;
                        }
                        [self sendInlineData:msg.msg.data
                                      length:msg.msg.len
                                    withCode:msg.msg.code
                                      toPort:[curApp port]];
                        fprintf(stderr, "[WS] ITEM_CLICKED item=%d relayed to app=%s\n",
                                (msg.msg.len >= sizeof(int)) ? *(int*)msg.msg.data : -1,
                                [[curApp bundleID] UTF8String] ? [[curApp bundleID] UTF8String] : "(nil)");
                        break;
                    }
                    case CODE_ADD_RECENT_ITEM:
                        // FIXME: pass to SystemUIServer
                        break;
                    case CODE_OPEN_BUNDLE:
                    {
                        /* A client (Filer) asked us to open a bundle.  Spawn it
                         * from here rather than from the client process: children
                         * forked from WindowServer inherit the launchd context
                         * the GUI apps need to find com.ravynos.WindowServer,
                         * which a client-spawned child cannot resolve. */
                        char path[1024];
                        size_t n = msg.msg.len;
                        if(n > sizeof(path) - 1)
                            n = sizeof(path) - 1;
                        memcpy(path, msg.msg.data, n);
                        path[n] = 0;
                        NSString *bundlePath = [NSString stringWithUTF8String:path];
                        NSBundle *bundle = [NSBundle bundleWithPath:bundlePath];
                        NSString *targetID = [bundle objectForInfoDictionaryKey:@"CFBundleIdentifier"];
                        if(targetID == nil && bundle == nil)
                            fprintf(stderr, "[WS] open bundle: note: [NSBundle bundleWithPath:] nil for %s, continuing\n", path);
                        NSArray *launchArgs =
                            [bundle objectForInfoDictionaryKey:@"RAVYNLaunchArguments"];
                        if(![launchArgs isKindOfClass:[NSArray class]])
                            launchArgs = nil;
                        /* Do not fork from here.  A child that inherits the
                         * locked registry mutex never completes its launch
                         * handshake -- its bootstrap_look_up for the WindowServer
                         * service fails (measured: "Failed to locate WindowServer
                         * service"), so every window-create RPC then dies with
                         * MACH_SEND_INVALID_DEST_NAME.  Queue the launch and
                         * spawn it from the main loop, outside the lock.  The
                         * queue also deduplicates: an app that is already
                         * running is activated instead of forked a second time. */
                        [self queueBundleLaunch:bundlePath bundleID:targetID args:launchArgs];
                        break;
                    }
                    case CODE_OPEN_DOCUMENTS:
                    {
                        /* Payload: NUL separated bundle path followed by the
                         * document paths to open.  A running app with the same
                         * bundle id receives the documents; otherwise the
                         * bundle is launched with the paths as arguments. */
                        NSMutableArray *parts = [NSMutableArray array];
                        size_t off = 0;
                        size_t maxlen = (size_t)msg.msg.len;

                        if(maxlen > sizeof(msg.msg.data))
                            maxlen = sizeof(msg.msg.data);
                        /* Advance in BYTES, not in NSString characters: the
                         * payload is UTF-8, where one character can be up to
                         * four bytes. */
                        while(off < maxlen && msg.msg.data[off] != 0) {
                            const char *s = (const char *)&msg.msg.data[off];
                            size_t l = strnlen(s, maxlen - off);
                            if(l == maxlen - off)
                                break;                 /* no NUL inside the buffer */
                            NSString *str = [NSString stringWithUTF8String:s];
                            if(str == nil)
                                break;
                            [parts addObject:str];
                            off += l + 1;
                        }
                        if([parts count] == 0)
                            break;

                        {
                            NSString *bundlePath = [parts objectAtIndex:0];
                            NSArray *docPaths = [parts count] > 1 ?
                                [parts subarrayWithRange:NSMakeRange(1, [parts count] - 1)] :
                                [NSArray array];
                            NSBundle *bundle = [NSBundle bundleWithPath:bundlePath];
                            NSString *targetID = [bundle objectForInfoDictionaryKey:@"CFBundleIdentifier"];
                            mach_port_t targetPort = MACH_PORT_NULL;
                            WSAppRecord *existing = nil;

                            if(targetID == nil)
                                targetID = [[bundlePath lastPathComponent] stringByDeletingPathExtension];

                            pthread_mutex_lock(&appsLock);
                            existing = [apps objectForKey:targetID];
                            if(existing != nil)
                                targetPort = [existing port];
                            pthread_mutex_unlock(&appsLock);

                            if(targetPort != MACH_PORT_NULL) {
                                Message docMsg = {0};
                                size_t used = 0;
                                unsigned i;

                                docMsg.header.msgh_remote_port = targetPort;
                                docMsg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
                                docMsg.header.msgh_id = MSG_ID_INLINE;
                                docMsg.header.msgh_size = sizeof(docMsg) - sizeof(mach_msg_trailer_t);
                                docMsg.code = CODE_OPEN_DOCUMENTS;
                                docMsg.pid = msg.msg.pid;
                                strncpy(docMsg.bundleID, msg.msg.bundleID, sizeof(docMsg.bundleID));
                                for(i = 0; i < [docPaths count]; i++) {
                                    const char *p = [[docPaths objectAtIndex:i] UTF8String];
                                    size_t l = strlen(p) + 1;
                                    if(used + l > sizeof(docMsg.data))
                                        break;
                                    memcpy(docMsg.data + used, p, l);
                                    used += l;
                                }
                                docMsg.len = (unsigned)used;
                                mach_msg((mach_msg_header_t *)&docMsg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
                                        sizeof(docMsg) - sizeof(mach_msg_trailer_t),
                                        0, MACH_PORT_NULL, 200 /* ms timeout */, MACH_PORT_NULL);
                                fprintf(stderr, "[WS] open documents: routed %d file(s) to running %s\n",
                                        (int)[docPaths count], [targetID UTF8String]);
                                pthread_mutex_lock(&appsLock);
                                curApp = existing;
                                pthread_mutex_unlock(&appsLock);
                                [self activateApp:existing];
                            } else {
                                [self queueBundleLaunch:bundlePath bundleID:targetID args:docPaths];
                                fprintf(stderr, "[WS] open documents: queued launch of %s\n",
                                        [targetID UTF8String]);
                            }
                        }
                        break;
                    }
                    case CODE_DRAG_EVENT:
                    {
                        /* Route the drag event to the app that owns the
                         * target window. */
                        struct mach_drag_event ev;
                        mach_port_t targetPort = MACH_PORT_NULL;
                        WSAppRecord *owner = nil;
                        NSString *key;
                        NSEnumerator *keys;

                        memset(&ev, 0, sizeof(ev));
                        if((size_t)msg.msg.len >= sizeof(ev))
                            memcpy(&ev, msg.msg.data, sizeof(ev));

                        pthread_mutex_lock(&appsLock);
                        keys = [apps keyEnumerator];
                        while((key = [keys nextObject]) != nil) {
                            WSAppRecord *rec = [apps objectForKey:key];
                            NSArray *wins = [rec windows];
                            unsigned i;
                            for(i = 0; i < [wins count]; i++) {
                                if([[wins objectAtIndex:i] number] == (int)ev.windowID) {
                                    owner = rec;
                                    targetPort = [rec port];
                                    break;
                                }
                            }
                            if(owner != nil)
                                break;
                        }
                        pthread_mutex_unlock(&appsLock);

                        if(targetPort != MACH_PORT_NULL) {
                            Message dragMsg = {0};
                            dragMsg.header.msgh_remote_port = targetPort;
                            dragMsg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
                            dragMsg.header.msgh_id = MSG_ID_INLINE;
                            dragMsg.header.msgh_size = sizeof(dragMsg) - sizeof(mach_msg_trailer_t);
                            dragMsg.code = CODE_DRAG_EVENT;
                            dragMsg.pid = msg.msg.pid;
                            strncpy(dragMsg.bundleID, msg.msg.bundleID, sizeof(dragMsg.bundleID));
                            memcpy(dragMsg.data, &ev, sizeof(ev));
                            dragMsg.len = sizeof(ev);
                            mach_msg((mach_msg_header_t *)&dragMsg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
                                    sizeof(dragMsg) - sizeof(mach_msg_trailer_t),
                                    0, MACH_PORT_NULL, 200 /* ms timeout */, MACH_PORT_NULL);
                        }
                        break;
                    }
                    case CODE_PREFS_CHANGED:
                    {
                        /* Broadcast to every running app so the Dock, the menu
                         * bar and the open windows can restyle themselves. */
                        NSString *key;
                        NSEnumerator *keys;

                        pthread_mutex_lock(&appsLock);
                        keys = [apps keyEnumerator];
                        while((key = [keys nextObject]) != nil) {
                            WSAppRecord *rec = [apps objectForKey:key];
                            mach_port_t port = [rec port];
                            if(port == MACH_PORT_NULL)
                                continue;
                            Message prefMsg = {0};
                            prefMsg.header.msgh_remote_port = port;
                            prefMsg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
                            prefMsg.header.msgh_id = MSG_ID_INLINE;
                            prefMsg.header.msgh_size = sizeof(prefMsg) - sizeof(mach_msg_trailer_t);
                            prefMsg.code = CODE_PREFS_CHANGED;
                            prefMsg.pid = msg.msg.pid;
                            strncpy(prefMsg.bundleID, msg.msg.bundleID, sizeof(prefMsg.bundleID));
                            mach_msg((mach_msg_header_t *)&prefMsg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
                                    sizeof(prefMsg) - sizeof(mach_msg_trailer_t),
                                    0, MACH_PORT_NULL, 100 /* ms timeout */, MACH_PORT_NULL);
                        }
                        pthread_mutex_unlock(&appsLock);
                        /* Keyboard and mouse preferences (tracking speed, modifiers, key repeat) apply immediately. */
                        if(input != nil) [input reloadInputPreferences];
                        fprintf(stderr, "[WS] preferences changed broadcast\n");
                        break;
                    }
                    case CODE_APP_HIDE:
                    {
                        pid_t pid;
                        memcpy(&pid, msg.msg.data, sizeof(int));
                        NSLog(@"CODE_APP_HIDE: pid = %d", pid);
                        // FIXME: pass to SystemUIServer
                        mach_port_t port = 0; // FIXME: get from active app
                        if(port != MACH_PORT_NULL) {
                            Message activate = {0};
                            activate.header.msgh_remote_port = port;
                            activate.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
                            activate.header.msgh_id = MSG_ID_INLINE;
                            activate.header.msgh_size = sizeof(activate) - sizeof(mach_msg_trailer_t);
                            activate.code = msg.msg.code;
                            activate.len = 0;
                            mach_msg((mach_msg_header_t *)&activate, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
                                sizeof(activate) - sizeof(mach_msg_trailer_t),
                                0, MACH_PORT_NULL, 100 /* ms timeout */, MACH_PORT_NULL);
                        }
                        break;
                    }
		    case CODE_ADD_STATUS_ITEM:
		    {
			NSData *data = [NSData
			    dataWithBytes:msg.msg.data length:msg.msg.len];
			NSObject *o = nil;
			@try {
			    o = [NSKeyedUnarchiver unarchiveObjectWithData:data];
			}
			@catch(NSException *localException) {
			    NSLog(@"%@",localException);
			}

			if(o == nil || [o isKindOfClass:[NSDictionary class]] == NO ||
			    [(NSDictionary *)o objectForKey:@"StatusItem"] == nil ||
			    [(NSDictionary *)o objectForKey:@"ProcessID"] == nil) {
			    fprintf(stderr, "archiver: bad input\n");
			    break;
			}

                        // FIXME: send to SystemUIServer
			break;
		    }
                    default:
                        NSLog(@"Unhandled WindowServer code %u", msg.msg.code);
                }
                break;
            }
        }
    }
}

// called from our kq watcher thread
- (void)processKernelQueue {
    struct kevent out[128];
    int count = kevent(_kq, NULL, 0, out, 128, NULL);
    for(int i = 0; i < count; ++i) {
        switch(out[i].filter) {
            case EVFILT_PROC:
                if((out[i].fflags & NOTE_EXIT)) {
                    /* Reap unconditionally: every child this process forks gets a
                     * kevent (see _spawnPendingBundle) and SIGCHLD stays at its
                     * default, so without this a child that dies before it
                     * registers becomes a zombie. LoadingWindow and the login
                     * child are never passed to watchForProcessExit:, so they
                     * cannot produce a kevent here and their status is safe. */
                    while(waitpid((pid_t)out[i].ident, NULL, WNOHANG) < 0 && errno == EINTR) { }

                    /* The event's udata is the record that existed when the
                     * watch was registered.  A queued NOTE_EXIT can be
                     * processed after the kernel has recycled its pid into a
                     * live app; udata mismatch means this event belongs to a
                     * dead predecessor, and "the pid's current record" must
                     * survive (see watchForProcessExit:record:). */
                    WSAppRecord *eventRec = (__bridge WSAppRecord *)out[i].udata;

                    /* findAppByPID returns an unowned pointer, so everything we
                     * need is copied BEFORE removing the app from the dictionary:
                     * removeObjectForKey: releases the record, leaving any later
                     * use of it a use-after-free. */
                    pthread_mutex_lock(&appsLock);
                    WSAppRecord *app = [self findAppByPID:out[i].ident];
                    BOOL found = (app != nil);
                    BOOL wasCurrent = (curApp == app);   /* compare before unlock */
                    NSString *deadBundleID = [app.bundleID copy];
                    NSString *deadPath = [app.path copy];
                    NSArray *deadWins = [app.windows copy];
                    pthread_mutex_unlock(&appsLock);

                    if(eventRec != nil && app != eventRec) {
                        /* Stale event for a pid's previous owner. */
                        fprintf(stderr, "[WS] t=%ld APP-EXIT pid=%u STALE (now %s) - record kept\n",
                            WSNow_ms(), (unsigned)out[i].ident,
                            app ? [app.bundleID UTF8String] : "(none)");
                        break;
                    }
                    if(app == nil && eventRec != nil) {
                        /* The record was already removed by something else;
                         * nothing to do. */
                        break;
                    }

                    if(!found) {
                        NSLog(@"PID %u exited, but no matching app record", out[i].ident);
                        break;
                    }

                    fprintf(stderr, "[WS] t=%ld APP-EXIT pid=%u bundle=%s\n",
                        WSNow_ms(), (unsigned)out[i].ident,
                        app ? [app.bundleID UTF8String] : "(nil)");

                    if(wasCurrent) {
                        [self switchApp];
                        /* Compare by pid: the record itself may be gone once we
                         * unlock, and switchApp may have already moved on. */
                        if(curApp != nil && curApp.pid == (int)out[i].ident) {
                            curApp = nil; // there was nothing to switch to
                            curWindow = nil;
                        }
                    }
                    pthread_mutex_lock(&appsLock);
                    /* Remove exactly the record of the pid that died.  The
                     * bundle-keyed entry goes only if it still points at
                     * this record -- with two live instances it points at
                     * the newer one and must survive. */
                    [pidApps removeObjectForKey:[[NSString alloc] initWithFormat:@"%d", (int)out[i].ident]];
                    if([apps objectForKey:deadBundleID] == app)
                        [apps removeObjectForKey:deadBundleID];
                    WSAppRecord *sysui = [apps objectForKey:@"com.ravynos.SystemUIServer"];
                    mach_port_t sysuiPort = (sysui != nil && [sysui isKindOfClass:[WSAppRecord class]])
                        ? [sysui port] : MACH_PORT_NULL;
                    WSAppRecord *dock = [apps objectForKey:@"com.ravynos.Dock"];
                    mach_port_t dockPort = (dock != nil && [dock isKindOfClass:[WSAppRecord class]])
                        ? [dock port] : MACH_PORT_NULL;
                    pthread_mutex_unlock(&appsLock);

                    for(int x = 0; x < [deadWins count]; ++x)
                        [self removeWindowFromAllLevels:[deadWins objectAtIndex:x]];

                    if(sysuiPort != MACH_PORT_NULL)
                        notifyAppExited(sysuiPort, out[i].ident,
                                [deadBundleID UTF8String], [deadPath UTF8String]);
                    if(dockPort != MACH_PORT_NULL && dockPort != sysuiPort)
                        notifyAppExited(dockPort, out[i].ident,
                                [deadBundleID UTF8String], [deadPath UTF8String]);

                    deadWins = nil;
                    deadPath = nil;
                    deadBundleID = nil;
                }
                break;
            default:
                NSLog(@"unknown filter");
        }
    }
}

/* The menu bar's dropdowns belong to SystemUIServer, not to the app whose
 * menu was opened, so a click in any other window is routed away from the
 * process that is running menu tracking.  That loop waits on its own queue
 * with an infinite deadline, so it never learns the menu should close: the
 * dropdown stays on screen and the bar stops responding (measured: after
 * opening Filer's File menu, clicking the desktop left six windows up and the
 * menu never dismissed).  Escape is the tracking loop's cancel key, so send
 * one to the menu's owner whenever a press goes somewhere else. */
- (void)cancelOpenMenusExcept:(WSAppRecord *)target {
    for(int level = kCGNumReservedWindowLevels - 1; level > kCGMainMenuWindowLevelKey; --level) {
        NSArray *wins = _windows[level];
        NSUInteger count = [wins count];

        for(NSUInteger i = 0; i < count; ++i) {
            WSWindowRecord *win = [wins objectAtIndex:i];
            WSAppRecord *owner = (WSAppRecord *)win.app;

            if(win.state == HIDDEN || win.state == MINIMIZED || win.state == CLOSED)
                continue;
            if(owner == nil || owner == target)
                continue;
            if(win.geometry.size.width <= 0 || win.geometry.size.height <= 0)
                continue;
            mach_port_t port = [owner port];
            if(port == MACH_PORT_NULL)
                continue;

            struct mach_event ev;
            memset(&ev, 0, sizeof(ev));
            ev.code = NSKeyDown;
            ev.keycode = 53;               /* Escape */
            ev.windowID = win.number;
            ev.chars[0] = 0x1b;
            ev.charsIg[0] = 0x1b;
            ev.x = win.geometry.origin.x + 1;
            ev.y = win.geometry.origin.y + 1;

            char kb[128]; int kn = snprintf(kb, sizeof(kb),
                "[WS] menu %u cancel esc -> %s\n", (unsigned)win.number,
                [[owner bundleID] UTF8String] ?: "(nil)");
            if(kn > 0) write(2, kb, kn);
            [self sendInlineData:&ev length:sizeof(ev)
                        withCode:CODE_INPUT_EVENT toPort:port];
        }
    }
}

- (WSWindowRecord *)windowUnderPointer:(NSPoint)pos app:(WSAppRecord **)app {
    // We need to work from foreground (highest level) to background (0) to
    // find the foremost window. Otherwise we might be choosing something
    // that is behind another.

    for(int level = kCGNumReservedWindowLevels - 1; level >= 0; --level) {
        NSArray *wins = _windows[level];
        int count = [wins count];
        for(int i = count - 1; i >= 0; --i) {
            WSWindowRecord *win = [wins objectAtIndex:i];
            if(win.state == HIDDEN || win.state == MINIMIZED || win.state == CLOSED)
                continue;
            if(NSPointInRect(pos, win.frame)) {
                *app = win.app;
                return win;
            }
        }
    }

    return nil;
}

- (BOOL)sendEventToApp:(struct mach_event *)event {
    static BOOL inResize = NO;
    static WSWindowRecord *resizeWindow = nil;
    static NSPoint resizeStart = {0, 0};
    static NSRect resizeOrigGeom = {{0, 0}, {0, 0}};
    static int resizeEdge = 0;
    /* The window that took the last button press.  A drag and the matching
     * release belong to it even after the pointer leaves it, so a slider or a
     * push button stops tracking only when the guest really lets go. */
    static WSWindowRecord *sClickWindow = nil;
    NSPoint pos = NSMakePoint(event->x, event->y);

    /* Any key input goes to active window & app, even if pointer is over something else
     * Otherwise, identify the window (if any) that is under the pointer. Windows on macOS
     * seem to receive mouse and scroll inputs when not the active window.
     */
    WSAppRecord *app = curApp;
    WSWindowRecord *window = nil;
    if(event->code == NSKeyDown || event->code == NSKeyUp ||
       event->code == NSFlagsChanged) {
        event->windowID = curWindow.number;
        /* The focused window's owner is the app that can resolve that window
         * number.  Routing by "current app" alone sends keys to whichever app
         * last fronted a window, which for a browser is often a content
         * process with no NSWindow of its own: the event then dies on a nil
         * window lookup and typed text never reaches the browser. */
        if(curWindow != nil && [curWindow app] != nil)
            app = (WSAppRecord *)[curWindow app];
    }
    else {
        BOOL isPress = (event->code == NSLeftMouseDown ||
                        event->code == NSRightMouseDown ||
                        event->code == NSOtherMouseDown);
        BOOL isRelease = (event->code == NSLeftMouseUp ||
                          event->code == NSRightMouseUp ||
                          event->code == NSOtherMouseUp);
        BOOL isDrag = (event->code == NSLeftMouseDragged ||
                       event->code == NSRightMouseDragged ||
                       event->code == NSOtherMouseDragged);
        if(isPress) {
            window = [self windowUnderPointer:pos app:&app];
            sClickWindow = window;
        }
        else if((isRelease || isDrag) && sClickWindow != nil) {
            /* Keep the drag and release on the window that took the press,
             * even if the pointer has moved off it. */
            window = sClickWindow;
            app = (WSAppRecord *)[sClickWindow app];
            if(isRelease)
                sClickWindow = nil;
        }
        else {
            if(isRelease)
                sClickWindow = nil;
            window = [self windowUnderPointer:pos app:&app];
        }
    }

    /* Click routing trace: the observation channel the WM harness reads to
     * tell a mis-routed click from a mis-painted frame.  Button events only;
     * plain motion would flood the serial console at 60 Hz. */
    /* Motion is included so the harness can read the pointer position
     * without clicking: a probe click that lands on a titlebar starts a window
     * drag, after which every motion moves the window instead of the pointer
     * and every later position read returns the same place.  Motion is rate
     * limited to 20/s, which is enough to close a positioning loop. */
    BOOL traceThisEvent = (event->code != NSKeyDown &&
                           event->code != NSKeyUp &&
                           event->code != NSFlagsChanged &&
                           event->code != NSScrollWheel);
    if(event->code == NSMouseMoved) {
        static double lastMotionPrint = 0;
        struct timespec motionNow;
        clock_gettime(CLOCK_MONOTONIC, &motionNow);
        double t = motionNow.tv_sec + motionNow.tv_nsec / 1000000000.0;
        if(t - lastMotionPrint < 0.05)
            traceThisEvent = NO;
        else
            lastMotionPrint = t;
    }
    if(traceThisEvent) {
        /* geometry, not frame: `frame` is only synced from `geometry` when a
         * server-driven drag or resize finishes, so during and just after one
         * the event trace described the rectangle the window used to have.
         * Anything reading the trace to aim a click (the WM harness does)
         * would then aim at the old place. */
        NSRect f = window ? window.geometry : NSZeroRect;
        const char *bid = "(nil)";
        if(app != nil && [app isKindOfClass:[WSAppRecord class]] && [app bundleID] != nil)
            bid = [[app bundleID] UTF8String];
        fprintf(stderr, "[WS] ev code=%d pos=%d,%d win=%d frame=%d,%d %dx%d app=%s\n",
            (int)event->code, (int)pos.x, (int)pos.y, window ? window.number : -1,
            (int)f.origin.x, (int)f.origin.y, (int)f.size.width, (int)f.size.height, bid);
        fflush(stderr);
    }

    NSRect titleFrame = NSZeroRect;
    if(window != nil) {
        titleFrame = window.geometry;
        titleFrame.origin.y += titleFrame.size.height - WSWindowTitleHeight;
        titleFrame.size.height = WSWindowTitleHeight;
    }

    // First, check if we want to handle this event ourselves!
    switch(event->code) {
        case NSLeftMouseDragged: {
            if(inResize && resizeWindow != nil) {
                float dx = pos.x - resizeStart.x;
                float dy = pos.y - resizeStart.y;
                float newW = resizeOrigGeom.size.width;
                float newH = resizeOrigGeom.size.height;
                float newOriginX = resizeOrigGeom.origin.x;
                float newOriginY = resizeOrigGeom.origin.y;

                if(resizeEdge & 2) newW += dx;
                if(resizeEdge & 1) { newW -= dx; newOriginX += dx; }
                if(resizeEdge & 4) { newH -= dy; newOriginY += dy; }
                if(resizeEdge & 8) newH += dy;

                if(newW < 200) newW = 200;
                if(newH < 100) newH = 100;
                if((int)newW != (int)resizeWindow.geometry.size.width ||
                   (int)newH != (int)resizeWindow.geometry.size.height ||
                   (int)newOriginY != (int)resizeWindow.geometry.origin.y) {
                    NSRect oldResizeGeom = resizeWindow.geometry;
                    resizeWindow.geometry = NSMakeRect(newOriginX, newOriginY, newW, newH);
                    resizeWindow.frame = resizeWindow.geometry;
                    [self markDamageRect:NSInsetRect(NSUnionRect(oldResizeGeom, resizeWindow.geometry), -16, -16)];
                }
                return YES;
            }

            if(sInDrag && sDragWindow != nil) {
                NSRect oldGeom = sDragWindow.geometry;
                [sDragWindow moveByX:event->dx Y:event->dy];
                NSRect newGeom = sDragWindow.geometry;
                NSRect dragDamage = NSInsetRect(NSUnionRect(oldGeom, newGeom), -16, -16);
                [self markDamageRect:dragDamage];
                return YES;
            }
            break;
        }
        case NSLeftMouseDown:
        case NSRightMouseDown: {
            const char *btn = event->code == NSLeftMouseDown ? "click" : "rclick";
            {
                /* Dismiss an open menu owned by another app before this press
                 * is routed: see -cancelOpenMenusExcept:. */
                WSWindowRecord *hit = nil;
                WSAppRecord *hitApp = nil;
                hit = [self windowUnderPointer:pos app:&hitApp];
                if(hitApp != nil && hitApp != curApp)
                    [self cancelOpenMenusExcept:hitApp];
            }
            fprintf(stderr, "[WS] t=%ld %s at (%d,%d) win=%u app=%s\n",
                    WSNow_ms(), btn, (int)pos.x, (int)pos.y, (unsigned)window.number,
                    [[app bundleID] UTF8String] ?: "(nil)");
            if(window == nil)
                return YES;
            if(window.level >= 0 && window.level < kCGNumReservedWindowLevels) {
                pthread_mutex_lock(&renderLock);
                [_windows[window.level] removeObject:window];
                [_windows[window.level] addObject:window];
                pthread_mutex_unlock(&renderLock);
                [self markDamageRect:NSInsetRect(window.geometry, -16, -16)];
            }

            if(app != nil && ![app skipSwitcher]) {
                if(app != curApp || window != curWindow) {
                    WSAppRecord *oldApp = curApp;
                    curApp = app;
                    [self switchFromApp:oldApp toWindow:window];
                }
            }
            // Check for window border/corner resize (NSResizableWindowMask = 8)
            if((window.styleMask & 8) != 0 && window.state == NORMAL) {
                NSRect f = window.frame;
                int edge = 0;
                if(pos.x >= f.origin.x + f.size.width - 8 && pos.x <= f.origin.x + f.size.width) edge |= 2;
                if(pos.x >= f.origin.x && pos.x <= f.origin.x + 8) edge |= 1;
                if(pos.y >= f.origin.y && pos.y <= f.origin.y + 8) edge |= 4;
                if(pos.y >= f.origin.y + f.size.height - 8 && pos.y <= f.origin.y + f.size.height) edge |= 8;

                if(edge != 0) {
                    inResize = YES;
                    resizeWindow = window;
                    sResizeWindow = window;
                    resizeEdge = edge;
                    resizeStart = pos;
                    resizeOrigGeom = window.geometry;
                    return YES;
                }
            }

            // Did we click in the titlebar but not a button?
            NSRect noControl = titleFrame;
            noControl.origin.x += NSWindowControlSpacing*3;
            noControl.origin.x += NSWindowControlDiameter*3;
            if(window.state == NORMAL && (window.styleMask & NSTitledWindowMask) && window.level == kCGNormalWindowLevelKey && NSPointInRect(pos, noControl)) {
                sInDrag = YES;
                sDragWindow = window;
                return YES;
            }
            break;
        }
        case NSLeftMouseUp: {
            if(inResize) {
                if(resizeWindow != nil) {
                    int finalW = (int)resizeWindow.geometry.size.width;
                    int finalH = (int)resizeWindow.geometry.size.height;
                    [self resizeWindowSurface:resizeWindow width:finalW height:finalH];
                    resizeWindow.frame = resizeWindow.geometry;
                    [self updateClientWindowState:resizeWindow];
                    [self markDamageRect:NSInsetRect(resizeWindow.geometry, -16, -16)];
                    [self draw];
                }
                inResize = NO;
                resizeWindow = nil;
                sResizeWindow = nil;
                resizeEdge = 0;
                sClickWindow = nil;
                return YES;
            }
            if(sInDrag) {
                if(sDragWindow != nil) {
                    sDragWindow.frame = sDragWindow.geometry;
                    [self updateClientWindowState:sDragWindow];
                    [self markDamageRect:NSInsetRect(sDragWindow.geometry, -16, -16)];
                }
                sInDrag = NO;
                sDragWindow = nil;
                sClickWindow = nil;
                return YES;
            }
            break;
        }
    }

    if(app == nil || ![app isKindOfClass:[WSAppRecord class]]) {
        return YES;
    }

    // Key events were already aimed at the focused window above; only mouse
    // events re-aim at whatever window the pointer is over.
    if(event->code != NSKeyDown && event->code != NSKeyUp &&
       event->code != NSFlagsChanged)
        event->windowID = window.number;

    mach_port_t destPort = [app port];
    if(destPort == MACH_PORT_NULL)
        return YES;

    if(event->code == NSKeyDown || event->code == NSKeyUp) {
        char ktb[256]; int ktn = snprintf(ktb, sizeof(ktb),
            "[WS] key send code=%d winID=%d curApp=%p app=%s pid=%d appPort=%u\n",
            (int)event->code, (int)event->windowID, curApp,
            [[app bundleID] UTF8String] ?: "(nil)", (int)[app pid], destPort);
        if(ktn>0) write(2, ktb, ktn);
    }

    {
        BOOL sent = [self sendInlineData:event
                                  length:sizeof(struct mach_event)
                                withCode:CODE_INPUT_EVENT
                                   toPort:destPort];
        if(event->code == NSKeyDown || event->code == NSKeyUp) {
            char sb[96]; int sl = snprintf(sb, sizeof(sb), "[WS] key sent ok=%d\n", (int)sent);
            if(sl>0) write(2, sb, sl);
        }
        return sent;
    }
}

- (void)updateClientWindowState:(WSWindowRecord *)window {
    struct wsRPCWindow data = {0};
    data.base.code = kWSWindowModifyState;
    data.base.len = sizeof(data) - sizeof(struct wsRPCBase);
    data.windowID = window.number;
    data.x = window.geometry.origin.x;
    data.y = window.geometry.origin.y;
    data.w = window.geometry.size.width;
    data.h = window.geometry.size.height;
    data.style = window.styleMask;
    data.state = window.state;
    // title is ignored - only client can set it

    WSAppRecord *app = (WSAppRecord *)window.app;
    if(app != nil && [app isKindOfClass:[WSAppRecord class]]) {
        mach_port_t appPort = [app port];
        if(appPort != MACH_PORT_NULL)
            [self sendInlineData:&data length:sizeof(data) withCode:CODE_WINDOW_STATE toPort:appPort];
    } else {
        NSLog(@"Cannot send window state update to app: not found. %@", window);
    }

    // Tell Dock if the window gets minimized or closed so it can manage icons
    if(window.state == MINIMIZED || window.state == CLOSED)
        [self notifyDock:&data length:sizeof(data) withCode:CODE_WINDOW_STATE forApp:app];
}

- (BOOL)notifyDock:(void *)data length:(int)length withCode:(int)code forApp:(WSAppRecord *)app {
    pthread_mutex_lock(&appsLock);
    WSAppRecord *dock = [apps objectForKey:@"com.ravynos.Dock"];
    if(dock == nil || ![dock isKindOfClass:[WSAppRecord class]]) {
        if(logLevel >= WS_WARNING)
            NSLog(@"Cannot notify Dock - is it running?");
        pthread_mutex_unlock(&appsLock);
        return NO;
    }

    pthread_mutex_unlock(&appsLock);
    Message msg = {0};
    msg.header.msgh_remote_port = [dock port];
    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    msg.header.msgh_id = MSG_ID_INLINE;
    msg.header.msgh_size = sizeof(msg) - sizeof(mach_msg_trailer_t);
    msg.code = code;
    msg.pid = [app pid];
    strncpy(msg.bundleID, [app.bundleID UTF8String], sizeof(msg.bundleID)-1);

    if(length < 0)
        length = 0;
    if(length > (int)sizeof(msg.data))
        length = (int)sizeof(msg.data);
    memcpy(msg.data, data, length);
    msg.len = length;

    int ret;
    if((ret = mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
        sizeof(msg) - sizeof(mach_msg_trailer_t), 0, MACH_PORT_NULL, 50 /* ms timeout */,
        MACH_PORT_NULL)) != MACH_MSG_SUCCESS) {
        if(logLevel >= WS_WARNING)
            NSLog(@"Failed to send message to Dock: 0x%x", ret);
        return NO;
    }
    return YES;
}

- (BOOL)sendInlineData:(void *)data length:(int)length withCode:(int)code toPort:(mach_port_t)port timeout:(mach_msg_timeout_t)timeoutMs {
    Message msg = {0};
    msg.header.msgh_remote_port = port;
    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    msg.header.msgh_id = MSG_ID_INLINE;
    msg.header.msgh_size = sizeof(msg) - sizeof(mach_msg_trailer_t);
    msg.code = code;
    msg.pid = getpid();
    strncpy(msg.bundleID, WINDOWSERVER_SVC_NAME, sizeof(msg.bundleID)-1);

    if(length > 0 && data != NULL)
        memcpy(msg.data, data, MIN(length, (int)sizeof(msg.data)));
    /* Receivers size their reads from msg.len, so it must never exceed what
     * was copied into msg.data. */
    msg.len = (unsigned)MIN(length, (int)sizeof(msg.data));

    /* Under QEMU TCG the receiving process is often mid-render; a single
     * timed send loses the reply and the client then builds a window that
     * never existed, so retry with escalating timeouts before giving up. */
    mach_msg_timeout_t attempt = (timeoutMs > 0) ? timeoutMs : 2000;
    int ret = MACH_MSG_SUCCESS;
    for(int tryIdx = 0; tryIdx < 4; ++tryIdx) {
        mach_msg_option_t opts = MACH_SEND_MSG | MACH_SEND_TIMEOUT;
        ret = mach_msg((mach_msg_header_t *)&msg, opts,
            sizeof(msg) - sizeof(mach_msg_trailer_t), 0, MACH_PORT_NULL, attempt,
            MACH_PORT_NULL);
        if(ret == MACH_MSG_SUCCESS)
            break;
        attempt *= 2;
    }
    if(ret != MACH_MSG_SUCCESS) {
        char errbuf[128];
        int n = snprintf(errbuf, sizeof(errbuf), "[WS] sendInlineData failed to port %u: 0x%x\n", port, ret);
        write(2, errbuf, n);
        return NO;
    }
    return YES;
}

- (BOOL)sendInlineData:(void *)data length:(int)length withCode:(int)code toPort:(mach_port_t)port {
    return [self sendInlineData:data length:length withCode:code toPort:port timeout:500];
}

- (void)watchForProcessExit:(unsigned int)pid {
    [self watchForProcessExit:pid record:nil];
}

/* `record` (the app's own record, set when registration adds the watch)
 * rides along in udata so the reap can tell which process the event was
 * for.  A queued NOTE_EXIT can outlive its process and be processed after
 * the kernel has recycled the pid into a new app (the login child is
 * killed at auth, the reap thread can be busy, and the desktop forks then
 * land on its pid); reaping "whatever has this pid now" deleted the new
 * owner's record and left Filer windowless.  Events whose udata does not
 * match the pid's current record belong to a dead predecessor: reap the
 * zombie, keep the record.  shortcut: a freed record's address can in
 * principle be recycled onto a new record with the same pid; rarer than
 * the pid race this fixes, and harmless unless it happens in the same
 * instant. */
- (void)watchForProcessExit:(unsigned int)pid record:(WSAppRecord *)record {
    struct kevent kev[1];
    EV_SET(kev, pid, EVFILT_PROC, EV_ADD|EV_ONESHOT, NOTE_EXIT, 0, (__bridge void *)record);
    kevent(_kq, kev, 1, NULL, 0, NULL);
}

/* Returns an unowned pointer. The caller must hold appsLock, and must not use
 * the pointer after unlocking. */
- (WSAppRecord *)findAppByPID:(unsigned int)pid {
    NSEnumerator *apprecs = [pidApps objectEnumerator];
    id record;
    while((record = [apprecs nextObject]) != nil) {
        if(![record isKindOfClass:[WSAppRecord class]])
            continue;
        WSAppRecord *app = record;
        if(app.pid == pid)
            return (WSAppRecord *)app;
    }
    return nil;
}

-(void)deactivateApp:(WSAppRecord *)app {
    if(app == nil || ![app isKindOfClass:[WSAppRecord class]])
        return;

    Message msg = {0};
    struct mach_activation_data data = {0};
    pthread_mutex_lock(&appsLock);
    WSAppRecord *sysui = [apps objectForKey:@"com.ravynos.SystemUIServer"];
    if(sysui == nil || ![sysui isKindOfClass:[WSAppRecord class]] || [sysui port] == MACH_PORT_NULL) {
        pthread_mutex_unlock(&appsLock);
        return;
    }
    pthread_mutex_unlock(&appsLock);
    msg.header.msgh_remote_port = [sysui port];
    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    msg.header.msgh_id = MSG_ID_INLINE;
    msg.header.msgh_size = sizeof(msg) - sizeof(mach_msg_trailer_t);
    msg.code = CODE_ACTIVATION_STATE;
    msg.pid = getpid();
    strncpy(msg.bundleID, [[app bundleID] UTF8String], sizeof(msg.bundleID));
    memcpy(msg.data, &data, sizeof(data)); // window ID
    msg.len = sizeof(data);
    mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
            sizeof(msg) - sizeof(mach_msg_trailer_t),
            0, MACH_PORT_NULL, 100 /* ms timeout */, MACH_PORT_NULL);
}

-(void)activateApp:(WSAppRecord *)app {
    if(app == nil)
        return;

    Message msg = {0};
    struct mach_activation_data data = {0, 1};
    pthread_mutex_lock(&appsLock);
    WSAppRecord *sysui = [apps objectForKey:@"com.ravynos.SystemUIServer"];
    if(sysui == nil || ![sysui isKindOfClass:[WSAppRecord class]] || [sysui port] == MACH_PORT_NULL) {
        pthread_mutex_unlock(&appsLock);
        return;
    }
    pthread_mutex_unlock(&appsLock);
    msg.header.msgh_remote_port = [sysui port];
    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    msg.header.msgh_id = MSG_ID_INLINE;
    msg.header.msgh_size = sizeof(msg) - sizeof(mach_msg_trailer_t);
    msg.code = CODE_ACTIVATION_STATE;
    msg.pid = getpid();
    strncpy(msg.bundleID, [[app bundleID] UTF8String], sizeof(msg.bundleID));
    memcpy(msg.data, &data, sizeof(data));
    msg.len = sizeof(data);
    mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG|MACH_SEND_TIMEOUT,
            sizeof(msg) - sizeof(mach_msg_trailer_t),
            0, MACH_PORT_NULL, 100 /* ms timeout */, MACH_PORT_NULL);
}

// FIXME: do some visual magic here for the user
- (void)switchApp {
    WSAppRecord *oldApp = curApp;

    WSAppRecord *app;
    NSMutableArray *viableApps = [NSMutableArray new];
    pthread_mutex_lock(&appsLock);
    NSArray *list = [[apps allValues] copy];   /* records retained by the copy */
    pthread_mutex_unlock(&appsLock);
    for(int i = 0; i < [list count]; ++i) {
        id obj = [list objectAtIndex:i];
        if(![obj isKindOfClass:[WSAppRecord class]])
            continue;
        WSAppRecord *app = (WSAppRecord *)obj;
        if([app skipSwitcher])
            continue;
        [viableApps addObject:app];
    }

    for(int i = 0; i < [viableApps count]; ++i) {
        app = [viableApps objectAtIndex:i];
        if(app == curApp) {
            if(i+1 >= [viableApps count])
                curApp = [viableApps objectAtIndex:0];
            else
                curApp = [viableApps objectAtIndex:1+i];
            break;
        }
    }

    /* curApp may have been nil, or the app that exited is no longer in the
     * list. Fall back to the first viable app so key events have a target. */
    if(curApp == nil && [viableApps count] > 0)
        curApp = [viableApps objectAtIndex:0];

    [self switchFromApp:oldApp];
}

-(void)switchFromApp:(WSAppRecord *)oldApp toWindow:(WSWindowRecord *)win {
    struct mach_activation_data data = {0};
    if(oldApp != curApp && oldApp != nil && [oldApp isKindOfClass:[WSAppRecord class]]) {
        // Inform the old app that it has become inactive
        [self sendInlineData:&data
                      length:sizeof(data)
                    withCode:CODE_ACTIVATION_STATE
                      toPort:[oldApp port]];

        // Now tell SystemUIServer the app resigned active
        [self deactivateApp:oldApp];
    }

    curWindow = nil;
    if(curApp == nil)
        return;

    if(win != nil)
        curWindow = win;
    else {
        // Find the first non-hidden window for the newly active app
        for(int i = 0; i < [[curApp windows] count]; ++i) {
            WSWindowRecord *win = [[curApp windows] objectAtIndex:i];
            if(win.state == HIDDEN || win.state == MINIMIZED || win.state == CLOSED)
                continue;
            curWindow = win;
            break;
        }
    }

    // Inform the now-active app of its status
    data.windowID = (curWindow == nil) ? 0 : curWindow.number;
    data.active = 1;
    if(curApp != nil && [curApp isKindOfClass:[WSAppRecord class]]) {
        BOOL ok = [self sendInlineData:&data
                                length:sizeof(data)
                              withCode:CODE_ACTIVATION_STATE
                                 toPort:[curApp port]];
        fprintf(stderr, "[WS] activate app=%s pid=%d win=%u port=%u ok=%d\n",
                [[curApp bundleID] UTF8String] ?: "(nil)", (int)[curApp pid],
                (unsigned)data.windowID, (unsigned)[curApp port], (int)ok);
    }

    // Now tell SystemUIServer the app became active
    [self activateApp:curApp];
}

-(void)switchFromApp:(WSAppRecord *)oldApp {
    [self switchFromApp:oldApp toWindow:nil];
}

-(void)signalQuit {
    [self performLogout:0];
    pid_t pid = fork();
    if(pid == 0)
        execl("/bin/launchctl", "launchctl", "remove", "com.ravynos.WindowServer", NULL);
    else
        waitpid(pid, NULL, 0);
    ready = NO;
}

- (void)markFullSceneDirty {
    pthread_mutex_lock(&damageLock);
    _sceneDirty = YES;
    _damageRect = _geometry;
    pthread_mutex_unlock(&damageLock);
}

- (void)markDamageRect:(NSRect)rect {
    if(NSIsEmptyRect(rect))
        return;
    pthread_mutex_lock(&damageLock);
    _sceneDirty = YES;
    if(NSIsEmptyRect(_damageRect))
        _damageRect = rect;
    else
        _damageRect = NSUnionRect(_damageRect, rect);
    pthread_mutex_unlock(&damageLock);
}

-(void)resizeWindowSurface:(WSWindowRecord *)winrec width:(int)w height:(int)h {
    if(winrec == nil || w <= 0 || h <= 0) return;
    /* Same discipline as windowModify:'s remap: munmap the OLD mapping with the OLD
     * size, and if the new buffer cannot be mapped, drop winrec.surface -- leaving it
     * set would keep an O2Image that wraps just-unmapped bytes alive, which is exactly
     * what faulted inside Onyx2D's span reads. */
    size_t oldBufSize = winrec.bufSize;
    int oldW = (int)winrec.geometry.size.width, oldH = (int)winrec.geometry.size.height;

    pthread_mutex_lock(&renderLock);
    winrec.bufSize = (size_t)4 * w * h;

    shm_unlink([winrec.shmPath cString]);
    int shmfd = shm_open([winrec.shmPath cString], O_RDWR|O_CREAT|O_EXCL, 0666);
    if(shmfd < 0)
        shmfd = shm_open([winrec.shmPath cString], O_RDWR|O_CREAT, 0666);
    if(shmfd < 0) {
        int err = errno;
        pthread_mutex_unlock(&renderLock);
        fprintf(stderr, "[WS] SURF-FAIL win=%u %dx%d->%dx%d open errno=%d\n",
            (unsigned)winrec.number, oldW, oldH, w, h, err);
        return;
    }

    if(ftruncate(shmfd, winrec.bufSize) < 0) {
        int err = errno;
        close(shmfd);
        munmap(winrec.surfaceBuf, oldBufSize);
        winrec.surfaceBuf = NULL;
        winrec.surface = NULL;
        winrec.bufSize = 0;
        pthread_mutex_unlock(&renderLock);
        fprintf(stderr, "[WS] SURF-FAIL win=%u %dx%d->%dx%d ftrunc errno=%d\n",
            (unsigned)winrec.number, oldW, oldH, w, h, err);
        return;
    }

    if(winrec.surfaceBuf != NULL)
        munmap(winrec.surfaceBuf, oldBufSize);

    winrec.surfaceBuf = mmap(NULL, winrec.bufSize, PROT_WRITE|PROT_READ,
            MAP_SHARED|MAP_NOCORE, shmfd, 0);
    int mapErr = (winrec.surfaceBuf == MAP_FAILED) ? errno : 0;
    close(shmfd);

    if(winrec.surfaceBuf == MAP_FAILED) {
        winrec.surface = NULL;
        winrec.bufSize = 0;
        pthread_mutex_unlock(&renderLock);
        fprintf(stderr, "[WS] SURF-FAIL win=%u %dx%d->%dx%d mmap errno=%d\n",
            (unsigned)winrec.number, oldW, oldH, w, h, mapErr);
        return;
    }

    if(logLevel < WS_INFO)
        /* Printed with int conversions: the guest printf has no %z, so
         * these addresses used to appear as "<UNSUPPORTED-CONVERSION>". */
        fprintf(stderr, "[WS] SURF win=%u %dx%d->%dx%d buf=0x%x size=0x%x\n",
            (unsigned)winrec.number, oldW, oldH, w, h,
            (unsigned)(size_t)winrec.surfaceBuf, (unsigned)winrec.bufSize);

    winrec.surface = [[O2Surface alloc] initWithBytes:winrec.surfaceBuf width:w
        height:h bitsPerComponent:8 bytesPerRow:4*w
        colorSpace:[fb colorSpace]
        bitmapInfo:kCGBitmapByteOrderDefault|kCGImageAlphaPremultipliedFirst];
    pthread_mutex_unlock(&renderLock);
}
@end

