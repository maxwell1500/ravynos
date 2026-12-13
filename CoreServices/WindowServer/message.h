/*
 * Copyright (C) 2022-2024 Zoe Knox <zoe@pixin.net>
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

/* This header defines the Mach messages used between AppKit and
 * WindowServer components
 *
 * FIXME: refactor this to a .defs file and use mig. I suspect this
 * should really be implemented as remote notifications or something
 * but it is manageable for now.
 */

#define WINDOWSERVER_SVC_NAME "com.ravynos.WindowServer"

/* Message structure type. PORT conveys a mach_port_t, and INLINE is
 * everything else
 */
enum {
    MSG_ID_PORT = 90210,
    MSG_ID_INLINE = 90211,
    MSG_ID_RPC = 90222
};

/* INLINE message codes */
enum {
    CODE_NULL = 0,

    // Display management
    CODE_DISPLAY_INFO,          // Connect NSDisplay in AppKit to our display

    // Recent Items
    CODE_ADD_RECENT_ITEM,       // Add to Recent Items menu

    // Menus
    CODE_MENU_FOR_APP,          // Serialized menu data to set for app
    CODE_ITEM_CLICKED,          // Menu item was clicked
    CODE_APP_EXITED,            // Tell SystemUIServer to drop this app's menus
                                // and Dock to update run status and icons

    // Activation
    CODE_APP_BECAME_ACTIVE,
    CODE_APP_BECAME_INACTIVE,
    CODE_ACTIVATION_STATE,      // Control active/inactive and active window
    CODE_APP_HIDE,

    // Status Items
    CODE_STATUS_ITEM_ADDED,
    CODE_ADD_STATUS_ITEM,       // Add item to status area

    // Input event
    CODE_INPUT_EVENT,           // Notify app of input

    // Window state change
    CODE_WINDOW_STATE,

    // Other
    CODE_APP_LAUNCHED,          // New app has launched
    CODE_OPEN_BUNDLE,           // Ask WindowServer to spawn a bundle's executable
    CODE_OPEN_DOCUMENTS,        // Open documents with an app (bundle path + NUL separated paths)
    CODE_DRAG_EVENT,            // Cross process drag and drop event
    CODE_PREFS_CHANGED,         // System preferences changed
};

/* Drag and drop sub events (CODE_DRAG_EVENT) */
enum {
    DRAG_ENTER = 1,
    DRAG_MOVE = 2,
    DRAG_EXIT = 3,
    DRAG_DROP = 4
};

/* Payload of CODE_DRAG_EVENT: the WindowServer routes it to the app that
 * owns the target window. */
struct mach_drag_event {
    uint32_t subcode;      /* DRAG_ENTER / DRAG_MOVE / DRAG_EXIT / DRAG_DROP */
    uint32_t windowID;     /* target window */
    uint32_t operationMask;/* accepted drag operations */
    double x;              /* screen coordinates */
    double y;
};

enum {
    BTN_UP = 0,
    BTN_DOWN
};


/* this must be in sync with actual NSWindow state */
enum WindowState {
    NORMAL, CLOSED, MAXVERT, MAXHORIZ, MAXIMIZED, MINIMIZED, HIDDEN, WIN_STATE_MAX
};


/* Display info */
struct mach_display_info {
    uint32_t screens;           // how many screens we have
    double width;
    double height;
    uint32_t depth;
};

/* Efficient intermediate struct between raw input events and NSEvent */
struct mach_event {
    uint32_t code;
    uint32_t keycode;
    uint32_t mods;
    uint32_t state;
    uint32_t windowID;
    uint8_t chars[8];
    uint8_t charsIg[8];
    uint32_t repeat;
    double x;
    double y;
    double dx;
    double dy;
    uint8_t buttons[3]; // L R M
    double scroll;
    // FIXME: touch and gesture events
};

struct mach_activation_data {
    uint32_t windowID;
    uint32_t active;
};

typedef struct {
    mach_msg_header_t header;
    char bundleID[128];
    unsigned int code;
    unsigned int pid;
    unsigned char data[128*1024]; // 128 KB
    unsigned int len;
#ifdef WINDOWSERVER
    mach_msg_trailer_t trailer;
#endif
} Message;

typedef struct {
    mach_msg_header_t header;
    mach_msg_size_t msgh_descriptor_count;
    mach_msg_port_descriptor_t descriptor;
    char bundleID[128];
    unsigned int pid;
    unsigned char data[128*1024];
    unsigned int len;
#ifdef WINDOWSERVER
    mach_msg_trailer_t trailer;
#endif
} PortMessage;

#ifdef WINDOWSERVER
typedef union {
    PortMessage portMsg;
    Message msg;
} ReceiveMessage;
#else
typedef struct {
    mach_msg_header_t header;
    char bundleID[128];
    unsigned int code;
    unsigned int pid;
    unsigned char data[128*1024];
    unsigned int len;
    mach_msg_trailer_t trailer;
} ReceiveMessage;
#endif

/* Window list, image capture, and running application registry RPCs (MSG_ID_RPC) */
enum {
    kWSWindowListQuery = 8500,
    kWSRunningAppsQuery = 8501,
    kWSWindowListCreateImage = 8502,
};

#define WS_MAX_WINDOW_LIST_ENTRIES 256
#define WS_MAX_RUNNING_APPS 128
#define WS_IMAGE_MAX_WINDOWS 512

struct wsRPCWindowListRequest {
    uint32_t code;              // kWSWindowListQuery
    uint32_t len;
    uint32_t option;            // CGWindowListOption
    uint32_t relativeToWindow;  // CGWindowID
    uint32_t maxWindows;
    uint32_t reserved;
};

struct wsRPCWindowInfo {
    uint32_t windowID;
    int32_t pid;
    int32_t levelKey;           // CGWindowLevelKey
    int32_t level;              // CGWindowLevel
    uint32_t isOnscreen;
    uint32_t styleMask;
    uint32_t state;             // enum WindowState
    uint32_t reserved;
    double x;                   // Quartz/CG top-left origin
    double y;
    double w;
    double h;
    uint64_t memoryUsage;
    char ownerName[64];
    char bundleID[128];
    char title[128];
};

struct wsRPCWindowListReplyHeader {
    uint32_t code;              // kWSWindowListQuery
    uint32_t len;
    uint32_t count;
    uint32_t totalCount;
};

struct wsRPCRunningAppsRequest {
    uint32_t code;              // kWSRunningAppsQuery
    uint32_t len;
    uint32_t maxApps;
    uint32_t includeBackground;
};

struct wsRPCRunningAppInfo {
    int32_t pid;
    uint32_t isActive;
    uint32_t isBackground;
    uint32_t reserved;
    char bundleID[128];
    char name[128];
    char path[512];
};

struct wsRPCRunningAppsReplyHeader {
    uint32_t code;              // kWSRunningAppsQuery
    uint32_t len;
    uint32_t count;
    int32_t activePID;
    char activeBundleID[128];
    char activeName[128];
    char activePath[512];
};

struct wsRPCWindowListImageRequest {
    uint32_t code;              // kWSWindowListCreateImage
    uint32_t len;
    double x;                   // screenBounds in Quartz/CG top-left coords
    double y;
    double w;
    double h;
    uint32_t isNullRect;
    uint32_t isInfiniteRect;
    uint32_t imageOption;
    uint32_t windowCount;
    uint32_t windowIDs[WS_IMAGE_MAX_WINDOWS];
};

struct wsRPCWindowListImageReply {
    uint32_t code;              // kWSWindowListCreateImage
    uint32_t len;
    uint32_t shmidPlusOne;      // shmid + 1 (0 on failure)
    uint32_t width;
    uint32_t height;
    uint32_t bytesPerRow;
};

