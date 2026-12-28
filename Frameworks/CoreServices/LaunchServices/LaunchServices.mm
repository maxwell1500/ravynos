/*
 * ravynOS LaunchServices
 *
 * Copyright (C) 2021-2022 Zoe Knox <zoe@pixin.net>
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

#import <Foundation/NSRaiseException.h>
#import <Foundation/NSPlatform.h>
#import <CoreFoundation/CoreFoundation.h>
#import "LaunchServices.h"
#import "LaunchServices_private.h"
#import "UTTypes.h"
#import "UTTypes-private.h"

#include <sqlite3.h>
#include <stdio.h>
#include <dlfcn.h>
#include <stdarg.h>
#include <sys/stat.h>
#include <unistd.h>
#include <cstddef>

extern "C" Boolean _CFIsCFInstance(CFTypeRef cf);

/* Messaging a C-CF instance is undefined behavior on this tree: its _cfisa
 * is the CFRuntimeClass record, and objc_msgSend reads that struct's fields
 * as cache/bits (init=NULL for CFString, finalize=___CFStringDeallocate),
 * so a message can dispatch into class realization over garbage method
 * lists and release a function pointer (measured SIGBUS when Gecko called
 * LSCopyAllHandlersForURLScheme with a runtime-created CFString; constant
 * strings from CFSTR are safe because their isa is a real objc class).
 * Extract the characters with the CF API and build a Foundation string;
 * only then use NSString messaging. */
static NSString *LSSafeNSStringFromCFString(CFStringRef cf)
{
    if (cf == NULL)
        return nil;
    if (_CFIsCFInstance((CFTypeRef)cf) || CFGetTypeID((CFTypeRef)cf) != CFStringGetTypeID()) {
        /* C-CF instance (or not a string at all): copy out via CF only. */
        CFStringRef src = (CFGetTypeID((CFTypeRef)cf) == CFStringGetTypeID())
            ? cf : CFURLGetString((CFURLRef)cf);
        if (src == NULL)
            return nil;
        CFIndex len = CFStringGetLength(src);
        unichar *buf = (unichar *)NSZoneMalloc(NULL, (NSUInteger)len * sizeof(unichar));
        CFStringGetCharacters(src, CFRangeMake(0, len), buf);
        return [[NSString alloc] initWithCharactersNoCopy:buf length:(NSUInteger)len freeWhenDone:YES];
    }
    /* objc-bridged string (CFSTR constant or Foundation NSCFString): safe */
    return (__bridge NSString *)cf;
}

/* A CFURL created by CF at runtime is also a C-CF instance: its _cfisa is
 * the CFRuntimeClass record and -scheme/-pathExtension messages on it
 * dispatch the same way.  Rebuild a Foundation NSURL from the CF string. */
static NSURL *LSSafeNSURLFromCFURL(CFURLRef cfurl)
{
    if (cfurl == NULL)
        return nil;
    if (_CFIsCFInstance((CFTypeRef)cfurl)) {
        NSString *s = LSSafeNSStringFromCFString(CFURLGetString(cfurl));
        return (s != nil) ? [NSURL URLWithString:s] : nil;
    }
    return (__bridge NSURL *)cfurl;
}
#ifdef _REWRITE_ME_
#include <QDBusConnection>
#include <QDBusInterface>
#include <QMimeDatabase>
#include <QMimeType>
#endif // _REWRITE_ME_

#import <launch.h>
#import <stdlib.h>
#import <limits.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <sys/wait.h>

#import <WindowServer/message.h>
#import <WindowServer/rpc.h>
#include <mach/mach.h>
#include <servers/bootstrap.h>

extern "C" {
extern mach_port_t bootstrap_port;
extern void bootstrap_init(void);
}

#ifndef _XOPEN_SOURCE
#define _XOPEN_SOURCE 500
#endif

//#include <X11/Xlib.h>

#define _NET_WM_STATE_REMOVE 0
#define _NET_WM_STATE_ADD 1
#define _NET_WM_STATE_TOGGLE 2

static NSString *_LSSQLResourcePath(NSString *base);

@implementation LaunchServices
+database {
    static NSString *db = nil;

    if(db == nil) {
        /* The per-user directory does not exist on a freshly imaged system,
         * and /var/db is not writable for an ordinary user: create the
         * directory, and fall back to /var/tmp when that is impossible. */
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *dir = [NSString stringWithFormat:
            @"/var/db/launchd/com.apple.launchd.peruser.%u", getuid()];
        NSString *path = [dir stringByAppendingPathComponent:@"launchservices.db"];

        if(![fm fileExistsAtPath:dir])
            [fm createDirectoryAtPath:dir withIntermediateDirectories:YES
                            attributes:nil error:NULL];

        if(![fm fileExistsAtPath:dir] || ![fm isWritableFileAtPath:dir]) {
            NSString *fallback = [NSString stringWithFormat:@"/var/tmp/launchservices_%u.db", getuid()];
            path = fallback;
        }
        db = path;
    }
    return db;
}
@end

// FIXME: which error code to return for each case is just a guess

//------------------------------------------------------------------------
//    INTERNAL FUNCTIONS - DON'T USE. SEE BELOW FOR PUBLIC API
//------------------------------------------------------------------------

static BOOL _LSCheckAndUpdateSchema()
{
    const int desiredSchema = 4;

    sqlite3 *pDB = 0;
    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        return false; // FIXME: log error somewhere
    }

    int currentSchema = 0;
    const char *query = "SELECT version FROM schema";
    size_t length = strlen(query);
    sqlite3_stmt *stmt;
    const char *tail;

    if(sqlite3_prepare_v2(pDB, query, length, &stmt, &tail) != SQLITE_OK) {
        sqlite3_close(pDB);
        return false;
    }

    if(sqlite3_step(stmt) != SQLITE_ROW) {
        sqlite3_finalize(stmt);
        sqlite3_close(pDB);
        return false;
    }

    currentSchema = sqlite3_column_int(stmt, 0);
    sqlite3_finalize(stmt);

    // Iterate the schema updates until we are at the latest
    while(currentSchema < desiredSchema) {
        NSString *schemaFile = [NSString stringWithFormat:@"DBSchema_%d_%d", currentSchema, currentSchema+1];
        NSString *sqlPath = _LSSQLResourcePath(schemaFile);
        if(sqlPath == nil) {
    	    NSLog(@"ERROR: cannot find %@.sql to update launchservices.db schema", schemaFile);
        } else {
            FILE *sql = fopen([sqlPath UTF8String], "r");
	        char *line;
            if(sql == NULL) {
                sqlite3_close(pDB);
                return false;
            }
            line = fgetln(sql, &length);

        	while(length > 0) {
	            if(sqlite3_prepare_v2(pDB, line, length, &stmt, &tail) != SQLITE_OK) {
	    	        sqlite3_close(pDB);
		            fclose(sql);
		            return false;
	            }
	            sqlite3_step(stmt);
	            sqlite3_finalize(stmt);
	            line = fgetln(sql, &length);
	        }
        }
        ++currentSchema;
    }

    sqlite3_close(pDB);
    return true;
}

static BOOL _LSAddRecordToDatabase(const LSAppRecord *appRecord, BOOL isUpdate);

/* Register one bundle: the applications row plus the typemap rows that
 * make it the handler for the types it declares. */
static void _LSRegisterBundle(NSString *path)
{
    NSURL *appURL = [NSURL fileURLWithPath:path];
    LSAppRecord *record = [[LSAppRecord alloc] initWithURL:appURL];
    NSArray *docTypes = [record documentTypes];
    sqlite3 *pDB = NULL;
    unsigned i;

    if(record == nil)
        return;

    _LSAddRecordToDatabase(record, NO);

    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        return;
    }

    for(i = 0; i < [docTypes count]; i++) {
        NSDictionary *docType = [docTypes objectAtIndex:i];
        NSMutableArray *utis = [NSMutableArray array];
        NSArray *declared = [docType objectForKey:@"LSItemContentTypes"];
        NSArray *extensions = [docType objectForKey:@"CFBundleTypeExtensions"];
        NSArray *mimeTypes = [docType objectForKey:@"CFBundleTypeMIMETypes"];
        unsigned j;

        if([declared isKindOfClass:[NSArray class]]) {
            for(id item in declared) {
                if([item isKindOfClass:[NSString class]] && [item length] > 0 && ![utis containsObject:item])
                    [utis addObject:item];
            }
        }

        /* The legacy keys: extensions and MIME types are turned into uniform types. */
        for(j = 0; [extensions isKindOfClass:[NSArray class]] && j < [extensions count]; j++) {
            NSString *ext = [extensions objectAtIndex:j];
            if(![ext isKindOfClass:[NSString class]] || [ext length] == 0 || [ext isEqualToString:@"*"])
                continue;
            CFStringRef uti = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension,
                                                                   (__bridge CFStringRef)ext, NULL);
            if(uti != NULL) {
                NSString *s = (__bridge_transfer NSString *)uti;
                if([s length] > 0 && ![utis containsObject:s])
                    [utis addObject:s];
            }
        }

        for(j = 0; [mimeTypes isKindOfClass:[NSArray class]] && j < [mimeTypes count]; j++) {
            NSString *mime = [mimeTypes objectAtIndex:j];
            if(![mime isKindOfClass:[NSString class]] || [mime length] == 0 ||
               [mime isEqualToString:@"*"] || [mime isEqualToString:@"*/*"])
                continue;
            CFStringRef uti = UTTypeCreatePreferredIdentifierForTag(kUTTagClassMIMEType,
                                                                   (__bridge CFStringRef)mime, NULL);
            if(uti != NULL) {
                NSString *s = (__bridge_transfer NSString *)uti;
                if([s length] > 0 && ![utis containsObject:s])
                    [utis addObject:s];
            }
        }

        for(j = 0; j < [utis count]; j++) {
            NSString *uti = [utis objectAtIndex:j];
            const char *utiUtf8 = [uti UTF8String];
            const char *appUtf8 = [[appURL absoluteString] UTF8String];
            if(utiUtf8 == NULL || appUtf8 == NULL)
                continue;
            sqlite3_stmt *stmt = NULL;
            if(sqlite3_prepare_v2(pDB,
                    "INSERT OR IGNORE INTO typemap (uti, application, rank) VALUES (?1,?2,?3)",
                    -1, &stmt, NULL) != SQLITE_OK)
                continue;
            sqlite3_bind_text(stmt, 1, utiUtf8, (int)strlen(utiUtf8), SQLITE_TRANSIENT);
            sqlite3_bind_text(stmt, 2, appUtf8, (int)strlen(appUtf8), SQLITE_TRANSIENT);
            sqlite3_bind_int(stmt, 3, 100);
            sqlite3_step(stmt);
            sqlite3_finalize(stmt);
        }
    }

    sqlite3_close(pDB);
}

/* Scan the standard application directories and register every bundle that
 * is not in the database yet.  Runs once per database: the applications
 * table is empty on a freshly imaged system. */
static BOOL _LSEnsureDatabasePopulated(void)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *searchDirs = [NSArray arrayWithObjects:@"/Applications",
                            @"/Applications/Utilities",
                            @"/System/Library/CoreServices", nil];
    sqlite3 *pDB = NULL;
    int count = 0;
    unsigned i;

    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        return NO;
    }

    {
        sqlite3_stmt *stmt = NULL;
        if(sqlite3_prepare_v2(pDB, "SELECT count(*) FROM applications", -1, &stmt, NULL) == SQLITE_OK) {
            if(sqlite3_step(stmt) == SQLITE_ROW)
                count = sqlite3_column_int(stmt, 0);
            sqlite3_finalize(stmt);
        }
    }
    sqlite3_close(pDB);
    if(count > 0)
        return YES;

    for(i = 0; i < [searchDirs count]; i++) {
        NSString *dir = [searchDirs objectAtIndex:i];
        NSArray *entries = [fm contentsOfDirectoryAtPath:dir error:NULL];
        unsigned j;

        if(entries == nil)
            continue;
        for(j = 0; j < [entries count]; j++) {
            NSString *name = [entries objectAtIndex:j];
            NSString *path;

            if(![name hasSuffix:@".app"])
                continue;
            path = [dir stringByAppendingPathComponent:name];
            if(![fm fileExistsAtPath:path])
                continue;
            _LSRegisterBundle(path);
        }
    }

    return YES;
}

/* Resources of a framework live under Versions/A/Resources.  This image has
 * no symlinks (the FAT32 boot volume cannot hold them), so the framework's
 * top-level Resources/Contents link does not exist and -pathForResource:
 * fails.  Fall back to the versioned directory explicitly. */
static NSString *_LSSQLResourcePath(NSString *base)
{
    NSString *name = [base stringByAppendingPathExtension:@"sql"];
    NSString *path = [[NSBundle bundleForClass:[LaunchServices class]]
                      pathForResource:base ofType:@"sql"];

    if(path != nil)
        return path;

    {
        NSArray *candidates = [NSArray arrayWithObjects:
            [@"/System/Library/Frameworks/LaunchServices.framework/Versions/A/Resources/" stringByAppendingString:name],
            [@"/System/Library/Frameworks/LaunchServices.framework/Resources/" stringByAppendingString:name],
            nil];
        unsigned i;

        for(i = 0; i < [candidates count]; i++)
            if([[NSFileManager defaultManager] fileExistsAtPath:[candidates objectAtIndex:i]])
                return [candidates objectAtIndex:i];
    }
    return nil;
}

static pthread_mutex_t gLSDbInitLock;
static pthread_once_t gLSDbInitLockOnce = PTHREAD_ONCE_INIT;
static BOOL gLSDbSchemaReady = NO;
static BOOL gLSDbInitialized = NO;

static void _LSInitDbMutex(void)
{
    pthread_mutexattr_t attr;
    pthread_mutexattr_init(&attr);
    pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&gLSDbInitLock, &attr);
    pthread_mutexattr_destroy(&attr);
}

static BOOL _LSInitializeDatabase()
{
    pthread_once(&gLSDbInitLockOnce, _LSInitDbMutex);
    pthread_mutex_lock(&gLSDbInitLock);
    if(gLSDbInitialized && [[NSFileManager defaultManager] fileExistsAtPath:[LaunchServices database]]) {
        pthread_mutex_unlock(&gLSDbInitLock);
        return YES;
    }
    if(gLSDbSchemaReady && [[NSFileManager defaultManager] fileExistsAtPath:[LaunchServices database]]) {
        pthread_mutex_unlock(&gLSDbInitLock);
        return YES;
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    if([fm fileExistsAtPath:[LaunchServices database]]) {
        BOOL ok = _LSCheckAndUpdateSchema();
        if(ok) {
            gLSDbSchemaReady = YES;
            _LSEnsureDatabasePopulated();
            gLSDbInitialized = YES;
        }
        pthread_mutex_unlock(&gLSDbInitLock);
        return ok;
    }

    [fm createFileAtPath:[LaunchServices database] contents:[NSData new] attributes:[NSDictionary new]];

    sqlite3 *pDB = 0;
    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        pthread_mutex_unlock(&gLSDbInitLock);
        return false;
    }

    // Create and populate the DB from our resource file
    NSString *sqlPath = _LSSQLResourcePath(@"InitDB");
    if(sqlPath == nil) {
        NSLog(@"ERROR: cannot find InitDB.sql to init launchservices.db");
        /* Without the schema every later query fails; report the database as
         * unusable instead of querying tables that do not exist. */
        sqlite3_close(pDB);
        pthread_mutex_unlock(&gLSDbInitLock);
        return false;
    } else {
        sqlite3_stmt *stmt;
        const char *tail;
        FILE *sql = fopen([sqlPath UTF8String], "r");
        if(sql == NULL) {
            sqlite3_close(pDB);
            pthread_mutex_unlock(&gLSDbInitLock);
            return false;
        }
        size_t length;
        char *line = fgetln(sql, &length);

        while(length > 0) {
            if(sqlite3_prepare_v2(pDB, line, (int)length, &stmt, &tail) != SQLITE_OK) {
                sqlite3_close(pDB);
                fclose(sql);
                pthread_mutex_unlock(&gLSDbInitLock);
                return false;
            }
            sqlite3_step(stmt);
            sqlite3_finalize(stmt);
            line = fgetln(sql, &length);
        }
        fclose(sql);
    }
    sqlite3_close(pDB);
    /* A fresh database has no application rows yet; scan now so the first
     * lookup in this boot already sees handlers (measured: without this,
     * every boot from a fresh image had an empty registry). */
    gLSDbSchemaReady = YES;
    _LSEnsureDatabasePopulated();
    gLSDbInitialized = YES;
    pthread_mutex_unlock(&gLSDbInitLock);
    return true;
}

extern "C" BOOL _LSEnsureDBInitialized(void)
{
    return _LSInitializeDatabase();
}

BOOL LSFindRecordInDatabase(const NSURL *appURL, LSAppRecord **appRecord)
{
    sqlite3 *pDB = 0;
    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        return false; // FIXME: log error somewhere
    }
    
    const char *query = "SELECT * FROM applications WHERE url=? OR basename=?";
    const int length = strlen(query);
    sqlite3_stmt *stmt;
    const char *tail;

    if(sqlite3_prepare_v2(pDB, query, length, &stmt, &tail) != SQLITE_OK) {
        sqlite3_close(pDB);
        return false;
    }

    if(sqlite3_bind_text(stmt, 1, [[appURL absoluteString] UTF8String], [[appURL absoluteString] length], SQLITE_STATIC) != SQLITE_OK
        || sqlite3_bind_text(stmt, 2, [[appURL lastPathComponent] UTF8String], [[appURL lastPathComponent] length], SQLITE_STATIC) != SQLITE_OK)
    {
        sqlite3_finalize(stmt);
        sqlite3_close(pDB);
        return false;
    }

    int rc = sqlite3_step(stmt);
    if(rc == SQLITE_ROW) {
        NSData *blob = [[NSData alloc]
            initWithBytes:sqlite3_column_blob(stmt, 3)
            length:sqlite3_column_bytes(stmt, 3)];
        *appRecord = [NSKeyedUnarchiver unarchiveObjectWithData:blob];
    }

    sqlite3_finalize(stmt);
    sqlite3_close(pDB);
    return (rc == SQLITE_ROW) ? true : false;
}
/* Scan every registered app for one claiming inScheme in CFBundleURLTypes.
 * Order follows the row order the database hands back; good enough for a
 * first default. */
static BOOL _acceptsThing(NSArray *things, NSString *aThing);
static BOOL _acceptsRole(NSString *role, LSRolesMask rolesMask);
static NSArray *LSFindAppsForURLSchemeWithRole(NSString *inScheme, LSRolesMask inRoleMask, NSMutableArray *outBundleIDs) {
    NSMutableArray *found = [NSMutableArray array];
    if(inScheme == nil || [inScheme length] == 0)
        return found;
    sqlite3 *pDB = 0;
    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        return found;
    }
    sqlite3_stmt *stmt = NULL;
    if(sqlite3_prepare_v2(pDB, "SELECT apprecord, bundleid FROM applications", -1, &stmt, NULL) != SQLITE_OK) {
        sqlite3_close(pDB);
        return found;
    }
    while(sqlite3_step(stmt) == SQLITE_ROW) {
        NSData *blob = [[NSData alloc]
            initWithBytes:sqlite3_column_blob(stmt, 0)
            length:sqlite3_column_bytes(stmt, 0)];
        LSAppRecord *rec = [NSKeyedUnarchiver unarchiveObjectWithData:blob];
        if(rec == nil) continue;
        const unsigned char *bidRaw = sqlite3_column_text(stmt, 1);
        NSString *bid = (bidRaw && bidRaw[0]) ? [NSString stringWithUTF8String:(const char *)bidRaw] : nil;
        for(NSDictionary *type in [rec URLSchemes]) {
            if(![type isKindOfClass:[NSDictionary class]])
                continue;
            if(!_acceptsRole([type objectForKey:(__bridge NSString *)kCFBundleTypeRoleKey], inRoleMask))
                continue;
            if(_acceptsThing([type objectForKey:(__bridge NSString *)kCFBundleURLSchemesKey], inScheme)) {
                NSURL *u = [rec URL];
                if(u != nil && ![found containsObject:u])
                    [found addObject:u];
                if(outBundleIDs != nil) {
                    NSString *resolvedBid = bid;
                    if((resolvedBid == nil || [resolvedBid length] == 0) && u != nil) {
                        NSBundle *b = [NSBundle bundleWithPath:[u path]];
                        resolvedBid = [b bundleIdentifier];
                    }
                    if((resolvedBid == nil || [resolvedBid length] == 0) && [rec name] != nil)
                        resolvedBid = [rec name];
                    if(resolvedBid != nil && [resolvedBid length] > 0 && ![outBundleIDs containsObject:resolvedBid])
                        [outBundleIDs addObject:resolvedBid];
                }
                break;
            }
        }
    }
    sqlite3_finalize(stmt);
    sqlite3_close(pDB);
    return found;
}
BOOL LSFindRecordInDatabaseByBundleID(const NSString *bundleID, LSAppRecord **appRecord)
{
    sqlite3 *pDB = 0;
    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        return false; // FIXME: log error somewhere
    }
    
    const char *query = "SELECT * FROM applications WHERE bundleid=?";
    const int length = strlen(query);
    sqlite3_stmt *stmt;
    const char *tail;

    if(sqlite3_prepare_v2(pDB, query, length, &stmt, &tail) != SQLITE_OK) {
        sqlite3_close(pDB);
        return false;
    }

    if(sqlite3_bind_text(stmt, 1, [bundleID UTF8String], [bundleID length], SQLITE_STATIC) != SQLITE_OK)
    {
        sqlite3_finalize(stmt);
        sqlite3_close(pDB);
        return false;
    }

    int rc = sqlite3_step(stmt);
    if(rc == SQLITE_ROW) {
        NSData *blob = [[NSData alloc]
            initWithBytes:sqlite3_column_blob(stmt, 3)
            length:sqlite3_column_bytes(stmt, 3)];
        *appRecord = [NSKeyedUnarchiver unarchiveObjectWithData:blob];
    }

    sqlite3_finalize(stmt);
    sqlite3_close(pDB);
    return (rc == SQLITE_ROW) ? true : false;
}

OSStatus LSFindAppsForUTI(NSString *uti, NSMutableArray **outAppURLs)
{
    sqlite3 *pDB = 0;
    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        return kLSServerCommunicationErr; // FIXME: log error somewhere
    }
    
    const char *query = "SELECT application,rank FROM typemap WHERE uti=? ORDER BY rank ASC";
    const int length = strlen(query);
    sqlite3_stmt *stmt;
    const char *tail;

    if(sqlite3_prepare_v2(pDB, query, length, &stmt, &tail) != SQLITE_OK) {
        sqlite3_close(pDB);
        return kLSServerCommunicationErr;
    }

    const char *utiUtf8 = [uti UTF8String];
    if(utiUtf8 == NULL || sqlite3_bind_text(stmt, 1, utiUtf8, (int)strlen(utiUtf8), SQLITE_TRANSIENT) != SQLITE_OK) {
        sqlite3_finalize(stmt);
        sqlite3_close(pDB);
        return kLSServerCommunicationErr;
    }

    int rc = sqlite3_step(stmt);
    if(rc != SQLITE_ROW) {
        sqlite3_finalize(stmt);
        sqlite3_close(pDB);
        return kLSApplicationNotFoundErr;
    }

    for(; rc == SQLITE_ROW; rc = sqlite3_step(stmt)) {
        const unsigned char *col = sqlite3_column_text(stmt, 0);
        if(col == NULL)
            continue;
        NSString *url = [NSString stringWithUTF8String:(const char *)col];
        NSURL *u = url ? [NSURL URLWithString:url] : nil;
        if(u != nil && ![*outAppURLs containsObject:u])
            [*outAppURLs addObject:u];
    }

    sqlite3_finalize(stmt);
    sqlite3_close(pDB);
    return [*outAppURLs count] > 0 ? 0 : kLSApplicationNotFoundErr;
}

static BOOL _LSAddRecordToDatabase(const LSAppRecord *appRecord, BOOL isUpdate) {
    sqlite3 *pDB = 0;
    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        return false; // FIXME: log error somewhere
    }
    
    sqlite3_busy_timeout(pDB, 1000);

    const char *query;
    if(isUpdate)
        query = "UPDATE applications SET basename=?2, version=?3, apprecord=?4, bundleid=?5 WHERE url=?1";
    else
        query = "INSERT INTO applications (url,basename,version,apprecord,bundleid) VALUES (?1,?2,?3,?4,?5)";
    int length = strlen(query);
    sqlite3_stmt *stmt;
    const char *tail;

    if(sqlite3_prepare_v2(pDB, query, length, &stmt, &tail) != SQLITE_OK) {
        sqlite3_close(pDB);
        return false;
    }

    NSString *bundleID = [NSString new];
    NSBundle *b = [NSBundle bundleWithPath:[[appRecord URL] path]];
    if(b)
        bundleID = [b bundleIdentifier];

    NSData *blob = [NSKeyedArchiver archivedDataWithRootObject:appRecord];
    if(sqlite3_bind_text(stmt, 1, [[[appRecord URL] absoluteString] UTF8String], [[[appRecord URL] absoluteString] length], SQLITE_STATIC) != SQLITE_OK
        || sqlite3_bind_text(stmt, 2, [[[appRecord URL] lastPathComponent] UTF8String], [[[appRecord URL] lastPathComponent] length], SQLITE_STATIC) != SQLITE_OK
        || sqlite3_bind_int(stmt, 3, [appRecord version]) != SQLITE_OK
        || sqlite3_bind_blob(stmt, 4, [blob bytes], [blob length], SQLITE_STATIC) != SQLITE_OK
        || sqlite3_bind_text(stmt, 5, [bundleID UTF8String], [bundleID length], SQLITE_STATIC) != SQLITE_OK)
    {
        sqlite3_finalize(stmt);
        sqlite3_close(pDB);
        return false;
    }

    int rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);

    if(rc != SQLITE_DONE) {
        sqlite3_close(pDB);
        return false;
    }

    query = "DELETE FROM typemap WHERE application = ?";
    length = strlen(query);

    if(sqlite3_prepare_v2(pDB, query, length, &stmt, &tail) != SQLITE_OK) {
        sqlite3_close(pDB);
        return false;
    }

    if(sqlite3_bind_text(stmt, 1, [[[appRecord URL] absoluteString] UTF8String], [[[appRecord URL] absoluteString] length], SQLITE_STATIC) != SQLITE_OK) {
        sqlite3_finalize(stmt);
        sqlite3_close(pDB);
        return false;
    }

    // we don't care if this one fails because there may not be records for this app
    sqlite3_step(stmt); 
    sqlite3_finalize(stmt);

    query = "INSERT INTO typemap (uti,application,rank) VALUES (?,?,?)";
    length = strlen(query);

    NSEnumerator *docTypes = [[appRecord documentTypes] objectEnumerator];
    while(NSDictionary *docType = [docTypes nextObject]) {
	int rank = kLSRankAlternate;
	NSString *nsrank = [docType objectForKey:@"LSHandlerRank"];
	if([nsrank isEqualToString:@"Default"])
	    rank = kLSRankDefault;
	else if([nsrank isEqualToString:@"Owner"])
	    rank = kLSRankOwner;

	NSMutableArray *things = [NSMutableArray array];
	NSArray *declared = [docType objectForKey:(__bridge NSString *)kLSItemContentTypesKey];
	if([declared isKindOfClass:[NSArray class]]) {
	    for(id item in declared) {
		if([item isKindOfClass:[NSString class]] && [item length] > 0 && ![things containsObject:item])
		    [things addObject:item];
	    }
	}

	NSArray *extensions = [docType objectForKey:(__bridge NSString *)kCFBundleTypeExtensionsKey];
	if([extensions isKindOfClass:[NSArray class]]) {
	    for(int x = 0; x < (int)[extensions count]; ++x) {
		NSString *ext = [extensions objectAtIndex:x];
		if(![ext isKindOfClass:[NSString class]] || [ext length] == 0 || [ext isEqualToString:@"*"])
		    continue;
		CFStringRef uti = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension,
		    (__bridge CFStringRef)ext, NULL);
		if(uti) {
		    NSString *s = (__bridge_transfer NSString *)uti;
		    if([s length] > 0 && ![things containsObject:s])
			[things addObject:s];
		}
	    }
	}

	NSArray *mimeTypes = [docType objectForKey:@"CFBundleTypeMIMETypes"];
	if([mimeTypes isKindOfClass:[NSArray class]]) {
	    for(int x = 0; x < (int)[mimeTypes count]; ++x) {
		NSString *mime = [mimeTypes objectAtIndex:x];
		if(![mime isKindOfClass:[NSString class]] || [mime length] == 0 ||
		   [mime isEqualToString:@"*"] || [mime isEqualToString:@"*/*"])
		    continue;
		CFStringRef uti = UTTypeCreatePreferredIdentifierForTag(kUTTagClassMIMEType,
		    (__bridge CFStringRef)mime, NULL);
		if(uti) {
		    NSString *s = (__bridge_transfer NSString *)uti;
		    if([s length] > 0 && ![things containsObject:s])
			[things addObject:s];
		}
	    }
	}

	for(int x = 0; x < (int)[things count]; ++x) {
	    NSString *uti = [things objectAtIndex:x];
	    const char *utiUtf8 = [uti UTF8String];
	    const char *appUtf8 = [[[appRecord URL] absoluteString] UTF8String];
	    if(utiUtf8 == NULL || appUtf8 == NULL)
		continue;

	    if(sqlite3_prepare_v2(pDB, query, length, &stmt, &tail) != SQLITE_OK) {
		sqlite3_close(pDB);
		return false;
	    }

	    if(sqlite3_bind_text(stmt, 1, utiUtf8, (int)strlen(utiUtf8), SQLITE_TRANSIENT) != SQLITE_OK
		|| sqlite3_bind_text(stmt, 2, appUtf8, (int)strlen(appUtf8), SQLITE_TRANSIENT) != SQLITE_OK
		|| sqlite3_bind_int(stmt, 3, rank) != SQLITE_OK)
	    {
		sqlite3_finalize(stmt);
		sqlite3_close(pDB);
		return false;
	    }

	    sqlite3_step(stmt);
	    sqlite3_finalize(stmt);
	}
    }

    sqlite3_close(pDB);
    return true;
}

#ifdef _X11_
static void PostXEvent(Display *display, Window window, Atom messageType, long d0, long d1,
    long d2, long d3, long d4)
{
    XEvent e;
    memset(&e, 0, sizeof(e));
    e.type = ClientMessage;
    e.xclient.display = display;
    e.xclient.window = window;
    e.xclient.message_type = messageType;
    e.xclient.format = 32;
    e.xclient.data.l[0] = d0;
    e.xclient.data.l[1] = d1;
    e.xclient.data.l[2] = d2;
    e.xclient.data.l[3] = d3;
    e.xclient.data.l[4] = d4;

    XWindowAttributes attr;
    XGetWindowAttributes(display, window, &attr);
    XSendEvent(display, attr.screen->root, False, SubstructureNotifyMask | SubstructureRedirectMask, &e);
}
#endif // _X11_

void LSRevealInFiler(CFArrayRef inItemURLs)
{
#ifdef _REWRITE_ME_
    QDBusConnection dbus = QDBusConnection::sessionBus();
    QDBusInterface filerIface(QStringLiteral("org.freedesktop.FileManager1"),
        QStringLiteral("/org/freedesktop/FileManager1"), "", dbus);
    if(filerIface.isValid()) {
        // we need to convert the CFArray into a QList in order to call DBus
        // this sucks. FIXME: maybe use DBusKit instead?
        QStringList uriList;
        NSArray *urls = (__bridge NSArray *)inItemURLs;
        for(int x=0; x<[urls count]; ++x) {
            NSURL *u = [urls objectAtIndex:x];
            if(![u isFileURL])
                continue;
            NSString *value = [u absoluteString];
            uriList.append(QString::fromUtf8([value UTF8String]));
        }
        filerIface.call("ShowItems", uriList, "0");
    } else {
        fprintf(stderr, "Unable to connect to Filer!\n");
    }
#endif // _REWRITE_ME_
}

/* from xpc_type.c */
static size_t
xpc_data_hash(const uint8_t *data, size_t length)
{
    size_t hash = 5381;

    while (length--)
        hash = ((hash << 5) + hash) + data[length];

    return (hash);
}

static pthread_mutex_t gLSChildrenLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableArray *gLSChildren = nil;
static uint64_t gLSLaunchSeq = 0;

static void _LSTrackChildPID(pid_t pid)
{
    if(pid <= 0)
        return;
    pthread_mutex_lock(&gLSChildrenLock);
    if(gLSChildren == nil)
        gLSChildren = [NSMutableArray new];
    /* Reap any exited direct children so we don't accumulate zombies. */
    for(NSInteger i = (NSInteger)[gLSChildren count] - 1; i >= 0; i--) {
        pid_t tracked = (pid_t)[[gLSChildren objectAtIndex:(NSUInteger)i] intValue];
        int st = 0;
        pid_t r = waitpid(tracked, &st, WNOHANG);
        if(r > 0 || (r == -1 && errno == ECHILD))
            [gLSChildren removeObjectAtIndex:(NSUInteger)i];
    }
    NSNumber *num = [NSNumber numberWithInt:(int)pid];
    if(![gLSChildren containsObject:num])
        [gLSChildren addObject:num];
    pthread_mutex_unlock(&gLSChildrenLock);
}

static void _LSUntrackChildPID(pid_t pid)
{
    if(pid <= 0)
        return;
    pthread_mutex_lock(&gLSChildrenLock);
    [gLSChildren removeObject:[NSNumber numberWithInt:(int)pid]];
    pthread_mutex_unlock(&gLSChildrenLock);
}

static NSString *_LSArgAsString(id obj)
{
    if(obj == nil)
        return nil;
    if([obj isKindOfClass:[NSString class]])
        return (NSString *)obj;
    if([obj isKindOfClass:[NSURL class]]) {
        NSURL *u = (NSURL *)obj;
        return [u isFileURL] ? [u path] : [u absoluteString];
    }
    return [obj description];
}

static mach_port_t _LSWindowServerPort(void)
{
    mach_port_t port = MACH_PORT_NULL;
    if(bootstrap_port == MACH_PORT_NULL)
        bootstrap_init();
    if(bootstrap_look_up(bootstrap_port, WINDOWSERVER_SVC_NAME, &port) != KERN_SUCCESS)
        return MACH_PORT_NULL;
    return port;
}

static pid_t _LSFindRunningAppPID(NSString *bundlePath, NSString *bundleID, pid_t *outActivePID)
{
    if(outActivePID) *outActivePID = 0;
    mach_port_t port = _LSWindowServerPort();
    if(port == MACH_PORT_NULL)
        return 0;

    mach_port_t replyPort = MACH_PORT_NULL;
    if(mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &replyPort) != KERN_SUCCESS) {
        mach_port_deallocate(mach_task_self(), port);
        return 0;
    }
    if(mach_port_insert_right(mach_task_self(), replyPort, replyPort, MACH_MSG_TYPE_MAKE_SEND) != KERN_SUCCESS) {
        mach_port_deallocate(mach_task_self(), replyPort);
        mach_port_deallocate(mach_task_self(), port);
        return 0;
    }

    PortMessage reqMsg;
    memset(&reqMsg, 0, sizeof(reqMsg));
    reqMsg.header.msgh_remote_port = port;
    reqMsg.header.msgh_local_port = MACH_PORT_NULL;
    reqMsg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, MACH_MSGH_BITS_COMPLEX);
    reqMsg.header.msgh_id = MSG_ID_RPC;
    reqMsg.header.msgh_size = sizeof(reqMsg) - sizeof(mach_msg_trailer_t);
    reqMsg.msgh_descriptor_count = 1;
    reqMsg.descriptor.name = replyPort;
    reqMsg.descriptor.disposition = MACH_MSG_TYPE_COPY_SEND;
    reqMsg.descriptor.type = MACH_MSG_PORT_DESCRIPTOR;
    reqMsg.pid = getpid();

    struct wsRPCRunningAppsRequest rpcReq;
    memset(&rpcReq, 0, sizeof(rpcReq));
    rpcReq.code = kWSRunningAppsQuery;
    rpcReq.len = sizeof(rpcReq) - sizeof(struct wsRPCBase);
    rpcReq.maxApps = WS_MAX_RUNNING_APPS;
    rpcReq.includeBackground = 1;
    memcpy(reqMsg.data, &rpcReq, sizeof(rpcReq));
    reqMsg.len = sizeof(rpcReq);

    pid_t foundPid = 0;
    if(mach_msg((mach_msg_header_t *)&reqMsg, MACH_SEND_MSG | MACH_SEND_TIMEOUT,
                sizeof(reqMsg) - sizeof(mach_msg_trailer_t), 0, MACH_PORT_NULL,
                200, MACH_PORT_NULL) == MACH_MSG_SUCCESS) {
        ReceiveMessage reply;
        memset(&reply, 0, sizeof(reply));
        if(mach_msg((mach_msg_header_t *)&reply, MACH_RCV_MSG | MACH_RCV_TIMEOUT,
                    0, sizeof(reply), replyPort, 200, MACH_PORT_NULL) == MACH_MSG_SUCCESS) {
            if(reply.len >= sizeof(struct wsRPCRunningAppsReplyHeader)) {
                const struct wsRPCRunningAppsReplyHeader *hdr =
                    (const struct wsRPCRunningAppsReplyHeader *)reply.data;
                if(outActivePID)
                    *outActivePID = (pid_t)hdr->activePID;
                uint32_t count = hdr->count;
                size_t avail = (reply.len - sizeof(*hdr)) / sizeof(struct wsRPCRunningAppInfo);
                if(count > avail)
                    count = (uint32_t)avail;
                const struct wsRPCRunningAppInfo *entries =
                    (const struct wsRPCRunningAppInfo *)(reply.data + sizeof(*hdr));
                for(uint32_t i = 0; i < count; i++) {
                    if(entries[i].pid <= 0)
                        continue;
                    if(bundleID != nil && entries[i].bundleID[0] != '\0' &&
                       strcmp(entries[i].bundleID, [bundleID UTF8String]) == 0) {
                        foundPid = (pid_t)entries[i].pid;
                        break;
                    }
                    if(bundlePath != nil && entries[i].path[0] != '\0' &&
                       strcmp(entries[i].path, [bundlePath UTF8String]) == 0) {
                        foundPid = (pid_t)entries[i].pid;
                        break;
                    }
                }
            }
        }
    }

    mach_port_deallocate(mach_task_self(), replyPort);
    mach_port_deallocate(mach_task_self(), port);
    return foundPid;
}

static void _LSActivateAppPID(pid_t pid)
{
    if(pid <= 0)
        return;
    mach_port_t port = _LSWindowServerPort();
    if(port == MACH_PORT_NULL)
        return;

    PortMessage msg;
    memset(&msg, 0, sizeof(msg));
    msg.header.msgh_remote_port = port;
    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    msg.header.msgh_id = MSG_ID_RPC;
    msg.header.msgh_size = sizeof(msg) - sizeof(mach_msg_trailer_t);
    msg.pid = getpid();

    struct wsRPCSimple rpc;
    memset(&rpc, 0, sizeof(rpc));
    rpc.base.code = kWSApplicationActivate;
    rpc.base.len = sizeof(rpc) - sizeof(struct wsRPCBase);
    rpc.val1 = (uint32_t)pid;
    memcpy(msg.data, &rpc, sizeof(rpc));
    msg.len = sizeof(rpc);

    mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG | MACH_SEND_TIMEOUT,
             sizeof(msg) - sizeof(mach_msg_trailer_t), 0, MACH_PORT_NULL,
             200, MACH_PORT_NULL);
    mach_port_deallocate(mach_task_self(), port);
}

static void _LSHideAppPID(pid_t pid)
{
    if(pid <= 0)
        return;
    mach_port_t port = _LSWindowServerPort();
    if(port == MACH_PORT_NULL)
        return;

    Message msg;
    memset(&msg, 0, sizeof(msg));
    msg.header.msgh_remote_port = port;
    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    msg.header.msgh_id = MSG_ID_INLINE;
    msg.header.msgh_size = sizeof(msg) - sizeof(mach_msg_trailer_t);
    msg.code = CODE_APP_HIDE;
    msg.pid = pid;
    strncpy(msg.bundleID, "com.ravynos.launchservices", sizeof(msg.bundleID) - 1);
    memcpy(msg.data, &pid, sizeof(pid));
    msg.len = sizeof(pid);

    mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG | MACH_SEND_TIMEOUT,
             sizeof(msg) - sizeof(mach_msg_trailer_t), 0, MACH_PORT_NULL,
             200, MACH_PORT_NULL);
    mach_port_deallocate(mach_task_self(), port);
}

static pid_t _LSQueryLaunchdJobPID(const char *label)
{
    if(label == NULL || label[0] == '\0')
        return 0;
    launch_data_t req = launch_data_alloc(LAUNCH_DATA_DICTIONARY);
    launch_data_dict_insert(req, launch_data_new_string(label), LAUNCH_KEY_GETJOB);
    launch_data_t resp = launch_msg(req);
    launch_data_free(req);
    if(resp == NULL)
        return 0;

    pid_t pid = 0;
    if(launch_data_get_type(resp) == LAUNCH_DATA_DICTIONARY) {
        launch_data_t pidData = launch_data_dict_lookup(resp, LAUNCH_JOBKEY_PID);
        if(pidData != NULL && launch_data_get_type(pidData) == LAUNCH_DATA_INTEGER)
            pid = (pid_t)launch_data_get_integer(pidData);
    }
    launch_data_free(resp);
    return pid;
}

static OSStatus _LSCheckAndHandleLaunchFlags(NSTask *task, LSLaunchFlags launchFlags, pid_t *outPid)
{
    int _launchd = 0;
    int err = 0;
    size_t hash = 0;
    pid_t childPid = 0;
    pid_t prevActivePID = 0;

    if(outPid) *outPid = 0;

    if(getenv("__LAUNCHD_FD") != NULL)
        _launchd = (int)strtoul(getenv("__LAUNCHD_FD"), NULL, 10);

    BOOL directLaunch = NO;   /* set when launchd is unreachable */

    if(launchFlags & kLSLaunchDontSwitch)
        _LSFindRunningAppPID(nil, nil, &prevActivePID);

    /* Ensure task arguments are NSStrings before passing to NSTask or launchd. */
    NSMutableArray *stringArgs = [NSMutableArray array];
    for(id rawArg in [task arguments]) {
        NSString *s = _LSArgAsString(rawArg);
        if(s != nil)
            [stringArgs addObject:s];
    }
    [task setArguments:stringArgs];

    /* Propagate launch-flag hints into child environment. */
    NSMutableDictionary *childEnv = [NSMutableDictionary dictionary];
    if([task environment] != nil)
        [childEnv addEntriesFromDictionary:[task environment]];
    if(launchFlags & kLSLaunchNewInstance)
        [childEnv setObject:@"1" forKey:@"RAVYN_LS_NEW_INSTANCE"];
    if(launchFlags & kLSLaunchDontSwitch)
        [childEnv setObject:@"1" forKey:@"RAVYN_LS_DONT_SWITCH"];
    if(launchFlags & kLSLaunchAndHide)
        [childEnv setObject:@"1" forKey:@"RAVYN_LS_HIDE_ON_LAUNCH"];
    if(launchFlags & kLSLaunchAndHideOthers)
        [childEnv setObject:@"1" forKey:@"RAVYN_LS_HIDE_OTHERS"];
    [task setEnvironment:childEnv];

    char *launchdLabel = NULL;
    if(_launchd) {
        launch_data_t job = launch_data_alloc(LAUNCH_DATA_DICTIONARY);
        launch_data_t args = launch_data_alloc(LAUNCH_DATA_ARRAY);

        const char *p = [[task launchPath] UTF8String];
        if(p == NULL) {
            launch_data_free(args);
            launch_data_free(job);
            return kLSDataErr;
        }
        launch_data_t s = launch_data_new_string(p);
        launch_data_array_set_index(args, s, 0);
        hash = xpc_data_hash((const uint8_t *)p, strlen(p));
        NSArray *ta = [task arguments];
        for(NSUInteger x = 0; x < [ta count]; ++x) {
            const char *argStr = [[ta objectAtIndex:x] UTF8String];
            if(argStr == NULL)
                continue;
            launch_data_t sa = launch_data_new_string(argStr);
            launch_data_array_set_index(args, sa, 1 + x);
            hash += xpc_data_hash((const uint8_t *)argStr, strlen(argStr));
        }
        launch_data_dict_insert(job, args, LAUNCH_JOBKEY_PROGRAMARGUMENTS);
        launch_data_dict_insert(job, launch_data_new_bool(true), LAUNCH_JOBKEY_RUNATLOAD);

        NSDictionary *env = [task environment];
        BOOL hasXDGRuntime = NO;
        launch_data_t envDict = launch_data_alloc(LAUNCH_DATA_DICTIONARY);
        for(NSString *k in env) {
            NSString *v = [env objectForKey:k];
            if(![k isKindOfClass:[NSString class]] || ![v isKindOfClass:[NSString class]])
                continue;
            if([k isEqualToString:@"XDG_RUNTIME_DIR"])
                hasXDGRuntime = YES;
            const char *ks = [k UTF8String];
            const char *vs = [v UTF8String];
            if(ks && vs)
                launch_data_dict_insert(envDict, launch_data_new_string(vs), ks);
        }
        if(!hasXDGRuntime) {
            char *xdgdir = NULL;
            asprintf(&xdgdir, "/tmp/runtime.%d", getuid());
            if(xdgdir != NULL) {
                launch_data_dict_insert(envDict, launch_data_new_string(xdgdir), "XDG_RUNTIME_DIR");
                free(xdgdir);
            }
        }
        launch_data_dict_insert(job, envDict, LAUNCH_JOBKEY_ENVIRONMENTVARIABLES);

        pthread_mutex_lock(&gLSChildrenLock);
        uint64_t seq = ++gLSLaunchSeq;
        pthread_mutex_unlock(&gLSChildrenLock);

        if(launchFlags & kLSLaunchNewInstance) {
            asprintf(&launchdLabel, "task.%lx.%d.%llu.%s", hash, (int)getpid(),
                     (unsigned long long)seq, [[[task launchPath] lastPathComponent] UTF8String]);
        } else {
            asprintf(&launchdLabel, "task.%lx.%s", hash, [[[task launchPath] lastPathComponent] UTF8String]);
        }
        launch_data_dict_insert(job, launch_data_new_string(launchdLabel), LAUNCH_JOBKEY_LABEL);

        launch_data_t request = launch_data_alloc(LAUNCH_DATA_DICTIONARY);
        launch_data_dict_insert(request, job, LAUNCH_KEY_SUBMITJOB);
        launch_data_t response = launch_msg(request);
        launch_data_free(request);

        /* launch_msg can answer NULL (dead launchd socket); treat as unreachable
         * and fall through to direct exec below. */
        if(response == NULL) {
            err = ENOTCONN;
            directLaunch = YES;
        } else {
            err = launch_data_get_errno(response);
            launch_data_free(response);

            if(err == EEXIST) {
                if(launchFlags & kLSLaunchNewInstance) {
                    directLaunch = YES;
                } else {
                    request = launch_data_alloc(LAUNCH_DATA_DICTIONARY);
                    launch_data_dict_insert(request, launch_data_new_string(launchdLabel),
                        LAUNCH_KEY_STARTJOB);
                    launch_data_t startResp = launch_msg(request);
                    launch_data_free(request);
                    if(startResp != NULL) {
                        err = launch_data_get_errno(startResp);
                        launch_data_free(startResp);
                    }
                }
            } else if(err != 0) {
                directLaunch = YES;
            }

            if(!directLaunch && (err == 0 || err == EEXIST)) {
                childPid = _LSQueryLaunchdJobPID(launchdLabel);
                if(childPid > 0)
                    _LSTrackChildPID(childPid);
            }
        }
    }

    if(!_launchd || directLaunch) {
        [task setStandardInput:[[NSFileHandle alloc] initWithFileDescriptor:0]];
        [task setStandardOutput:[[NSFileHandle alloc] initWithFileDescriptor:1]];
        [task setStandardError:[[NSFileHandle alloc] initWithFileDescriptor:2]];
        @try {
            [task launch];
        } @catch (NSException *ex) {
            free(launchdLabel);
            if(errno == EACCES || errno == EPERM)
                return kLSNoLaunchPermissionErr;
            return kLSNoExecutableErr;
        }
        childPid = [task processIdentifier];
        _LSTrackChildPID(childPid);
    }

    if(outPid) *outPid = childPid;

    if((launchFlags & kLSLaunchAndHide) && childPid > 0)
        _LSHideAppPID(childPid);

    if((launchFlags & kLSLaunchDontSwitch) && prevActivePID > 0 && prevActivePID != childPid)
        _LSActivateAppPID(prevActivePID);

    if(launchFlags & kLSLaunchAndWaitForExit) {
        if(!_launchd || directLaunch) {
            [task waitUntilExit];
            _LSUntrackChildPID(childPid);
        } else {
            /* Poll launchd job until its PID exits (or job disappears). */
            for(int attempt = 0; attempt < 3000; attempt++) {
                pid_t curPid = _LSQueryLaunchdJobPID(launchdLabel);
                if(curPid <= 0)
                    break;
                if(kill(curPid, 0) != 0 && errno == ESRCH)
                    break;
                usleep(20000);
            }
            _LSUntrackChildPID(childPid);
        }
    }

    free(launchdLabel);
    return 0;
}

// Some apps can't handle a local file URL with 'localhost', so remove it
NSArray *_LSCleanFileURLs(NSArray *inItemURLs)
{
    NSMutableArray *outItemURLs = [NSMutableArray arrayWithCapacity:[inItemURLs count]];

    NSEnumerator *urls = [inItemURLs objectEnumerator];
    while(NSURL *url = [urls nextObject]) {
        if([[url host] isEqualToString:@"localhost"])
            url = [[NSURL alloc] initWithScheme:[url scheme] host:nil
                path:[@"//" stringByAppendingString:[url path]]];
        [outItemURLs addObject:url];
    }
    return outItemURLs;
}

/* Hand the documents to the WindowServer, which routes them to the running
 * instance of the app (or launches it with the documents as arguments).
 * That is the single place that knows about the running applications, so
 * every launch shares one document-routing path. */
static BOOL _LSOpenDocumentsWithWindowServer(NSString *bundlePath, NSArray *itemURLs)
{
    mach_port_t port = MACH_PORT_NULL;
    Message msg;
    size_t used = 0;
    unsigned i;
    const char *bundle = [bundlePath UTF8String];
    BOOL ok = NO;

    if(bootstrap_port == MACH_PORT_NULL)
        bootstrap_init();
    if(bootstrap_look_up(bootstrap_port, WINDOWSERVER_SVC_NAME, &port) != KERN_SUCCESS)
        return NO;

    memset(&msg, 0, sizeof(msg));
    msg.header.msgh_remote_port = port;
    msg.header.msgh_bits = MACH_MSGH_BITS_SET(MACH_MSG_TYPE_COPY_SEND, 0, 0, 0);
    msg.header.msgh_id = MSG_ID_INLINE;
    msg.header.msgh_size = sizeof(msg) - sizeof(mach_msg_trailer_t);
    msg.code = CODE_OPEN_DOCUMENTS;
    msg.pid = getpid();
    strncpy(msg.bundleID, "com.ravynos.launchservices", sizeof(msg.bundleID) - 1);

    if(bundle != NULL) {
        size_t l = strlen(bundle) + 1;
        if(l > sizeof(msg.data)) {
            /* bootstrap_look_up added a send right to this task; every exit
             * path has to give it back. */
            mach_port_deallocate(mach_task_self(), port);
            return NO;
        }
        memcpy(msg.data, bundle, l);
        used = l;
    }
    for(i = 0; i < [itemURLs count]; i++) {
        NSString *path = [[itemURLs objectAtIndex:i] path];
        const char *p = [path UTF8String];
        size_t l;
        if(p == NULL)
            continue;
        l = strlen(p) + 1;
        if(used + l > sizeof(msg.data))
            break;
        memcpy(msg.data + used, p, l);
        used += l;
    }
    msg.len = (unsigned)used;

    ok = (mach_msg((mach_msg_header_t *)&msg, MACH_SEND_MSG | MACH_SEND_TIMEOUT,
                   sizeof(msg) - sizeof(mach_msg_trailer_t), 0, MACH_PORT_NULL,
                   200 /* ms timeout */, MACH_PORT_NULL) == MACH_MSG_SUCCESS);
    mach_port_deallocate(mach_task_self(), port);
    return ok;
}

static OSStatus _LSOpenAllWithSpecifiedApp(const LSLaunchURLSpec *inLaunchSpec, CFURLRef _Nullable *outLaunchedURL)
{
    if(inLaunchSpec == NULL || inLaunchSpec->appURL == NULL)
        return kLSDataErr;

    NSURL *appURL = LSSafeNSURLFromCFURL(inLaunchSpec->appURL);
    if(appURL == nil || [appURL isFileURL] == NO)
        return kLSDataErr;

    /* inLaunchSpec->itemURLs is a CFArrayRef that may be a raw CF object;
     * messaging it as NSArray crashes (measured: -objectEnumerator/-count
     * return garbage that dies in retain). Copy the elements into a real
     * NSArray once with the CF API and use that below. */
    NSMutableArray *realItems = [NSMutableArray array];
    CFArrayRef cfItems = inLaunchSpec->itemURLs;
    if(cfItems != NULL) {
        CFIndex cfCount = CFArrayGetCount(cfItems);
        for(CFIndex cfIdx = 0; cfIdx < cfCount; cfIdx++) {
            CFURLRef itemRef = (CFURLRef)CFArrayGetValueAtIndex(cfItems, cfIdx);
            if(itemRef == NULL) {
                fprintf(stdout, "[LSNIL] itemURLs[%ld] of %ld is NULL "
                        "(app=%s)\n", (long)cfIdx, (long)cfCount,
                        [appURL.path fileSystemRepresentation] ?: "?");
                continue;
            }
            NSURL *safeItem = LSSafeNSURLFromCFURL(itemRef);
            if(safeItem != nil)
                [realItems addObject:safeItem];
        }
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *appPath = [appURL path];
    if(appPath == nil || [appPath length] == 0)
        return kLSDataErr;

    BOOL isDir = NO;
    BOOL exists = [fm fileExistsAtPath:appPath isDirectory:&isDir];
    if(exists == NO)
        return kLSApplicationNotFoundErr;

    LSLaunchFlags flags = inLaunchSpec->launchFlags;
    OSStatus rc = 0;

    if(isDir == YES) {
        NSBundle *app = [NSBundle bundleWithPath:appPath];
        NSString *exePath = [app executablePath];
        if(exePath == nil || ![fm fileExistsAtPath:exePath]) {
            if([[appPath pathExtension] caseInsensitiveCompare:@"app"] != NSOrderedSame)
                return kLSNotAnApplicationErr;
            return kLSNoExecutableErr;
        }
        if([fm isExecutableFileAtPath:exePath] == NO)
            return kLSNoLaunchPermissionErr;

        if(outLaunchedURL != NULL)
            *outLaunchedURL = (__bridge_retained CFURLRef)[NSURL fileURLWithPath:exePath];

        NSString *bundleID = [app bundleIdentifier];
        if(!(flags & kLSLaunchNewInstance) && !(flags & kLSLaunchAndWaitForExit)) {
            if([realItems count] > 0 && !(flags & kLSLaunchDontSwitch) && !(flags & kLSLaunchAndHide)) {
                if(_LSOpenDocumentsWithWindowServer(appPath, realItems))
                    return 0;
            } else if([realItems count] == 0) {
                pid_t runningPid = _LSFindRunningAppPID(appPath, bundleID, NULL);
                if(runningPid > 0) {
                    if(flags & kLSLaunchAndHide)
                        _LSHideAppPID(runningPid);
                    else if(!(flags & kLSLaunchDontSwitch))
                        _LSActivateAppPID(runningPid);
                    return 0;
                }
            }
        }

        NSMutableArray *args = [NSMutableArray new];
        if(inLaunchSpec->taskArgs) {
            CFIndex argc = CFArrayGetCount(inLaunchSpec->taskArgs);
            for(CFIndex idx = 0; idx < argc; idx++) {
                NSString *s = LSSafeNSStringFromCFString((CFStringRef)CFArrayGetValueAtIndex(inLaunchSpec->taskArgs, idx));
                if(s != nil)
                    [args addObject:s];
            }
        } else {
            NSArray *progArgs = [[app infoDictionary] objectForKey:@"ProgramArguments"];
            if([progArgs isKindOfClass:[NSArray class]])
                [args addObjectsFromArray:progArgs];
        }
        for(NSURL *item in _LSCleanFileURLs(realItems)) {
            [args addObject:[item isFileURL] ? [item path] : [item absoluteString]];
        }
        NSTask *task = [NSTask new];
        if(inLaunchSpec->taskEnv)
            [task setEnvironment:(__bridge NSDictionary *)inLaunchSpec->taskEnv];
        [task setArguments:args];
        [task setLaunchPath:exePath];
        rc = _LSCheckAndHandleLaunchFlags(task, flags, NULL);
    } else {
        if([fm isExecutableFileAtPath:appPath] == NO)
            return kLSNoLaunchPermissionErr;

        if(outLaunchedURL != NULL)
            *outLaunchedURL = (__bridge_retained CFURLRef)[NSURL fileURLWithPath:appPath];

        NSMutableArray *args = [NSMutableArray new];
        if(inLaunchSpec->taskArgs) {
            CFIndex argc = CFArrayGetCount(inLaunchSpec->taskArgs);
            for(CFIndex idx = 0; idx < argc; idx++) {
                NSString *s = LSSafeNSStringFromCFString((CFStringRef)CFArrayGetValueAtIndex(inLaunchSpec->taskArgs, idx));
                if(s != nil)
                    [args addObject:s];
            }
        }

        LSAppRecord *appRecord = nil;
        if(LSFindRecordInDatabase(appURL, &appRecord) == YES && [appRecord arguments] != nil)
            [args addObjectsFromArray:[appRecord arguments]];

        if([realItems count] == 0) {
            for(NSInteger i = (NSInteger)[args count] - 1; i >= 0; --i) {
                NSString *arg = [args objectAtIndex:(NSUInteger)i];
                if([arg caseInsensitiveCompare:@"%U"] == NSOrderedSame ||
                   [arg caseInsensitiveCompare:@"%F"] == NSOrderedSame) {
                    [args removeObjectAtIndex:(NSUInteger)i];
                }
            }
            NSTask *task = [NSTask new];
            if(inLaunchSpec->taskEnv)
                [task setEnvironment:(__bridge NSDictionary*)inLaunchSpec->taskEnv];
            [task setArguments:args];
            [task setLaunchPath:appPath];
            return _LSCheckAndHandleLaunchFlags(task, flags, NULL);
        }

        NSEnumerator *items = [_LSCleanFileURLs(realItems) objectEnumerator];
        while(NSURL *item = [items nextObject]) {
            BOOL found = NO;
            NSMutableArray *copyargs = [args mutableCopy];
            for(NSUInteger i = 0; i < [copyargs count]; ++i) {
                NSString *cur = [copyargs objectAtIndex:i];
                if([cur caseInsensitiveCompare:@"%U"] == NSOrderedSame) {
                    [copyargs replaceObjectAtIndex:i withObject:[item absoluteString]];
                    found = YES;
                } else if([cur caseInsensitiveCompare:@"%F"] == NSOrderedSame) {
                    [copyargs replaceObjectAtIndex:i withObject:[item path]];
                    found = YES;
                }
            }

            if(found == NO)
                [copyargs addObject:[item isFileURL] ? [item path] : [item absoluteString]];

            NSTask *task = [NSTask new];
            if(inLaunchSpec->taskEnv)
                [task setEnvironment:(__bridge NSDictionary *)inLaunchSpec->taskEnv];
            [task setArguments:copyargs];
            [task setLaunchPath:appPath];

            rc = _LSCheckAndHandleLaunchFlags(task, flags, NULL);
            if(rc != 0)
                return rc;
        }
    }
    return rc;
}

static BOOL _acceptsThing(NSArray *things, NSString *aThing)
{
    if(![things isKindOfClass:[NSArray class]] || aThing == nil)
        return NO;
    for(id obj in things) {
        if(![obj isKindOfClass:[NSString class]])
            continue;
        NSString *currentThing = (NSString *)obj;
        if([currentThing isEqualToString:@"*"] ||
           [currentThing isEqualToString:@"*/*"] ||
           [currentThing caseInsensitiveCompare:aThing] == NSOrderedSame) {
            return YES;
        }
    }
    return NO;
}

static BOOL _acceptsRole(NSString *role, LSRolesMask rolesMask)
{
    if(rolesMask == 0)
        return NO;

    NSString *norm = @"editor";
    if([role isKindOfClass:[NSString class]]) {
        NSString *trimmed = [[role stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        if([trimmed length] > 0)
            norm = trimmed;
    }

    if([norm isEqualToString:@"none"] ||
       [norm isEqualToString:@"qlgenerator"] ||
       [norm isEqualToString:@"mdimporter"])
        return NO;

    if(rolesMask == kLSRolesAll)
        return YES;
    if([norm isEqualToString:@"shell"])
        return (rolesMask & kLSRolesShell) ? YES : NO;
    if([norm isEqualToString:@"viewer"])
        return (rolesMask & kLSRolesViewer) ? YES : NO;
    if([norm isEqualToString:@"editor"])
        return (rolesMask & (kLSRolesEditor | kLSRolesViewer)) ? YES : NO;
    return NO;
}

Boolean LSIsNSBundle(CFURLRef cfurl)
{
    if(cfurl == NULL)
        return NO;
    NSURL *url = LSSafeNSURLFromCFURL(cfurl);
    if([[url scheme] isEqualToString:@"file"] &&
       [[url pathExtension] caseInsensitiveCompare:@"app"] == NSOrderedSame) {
       return YES;
    }
    return NO;
}

Boolean LSIsAppDir(CFURLRef cfurl)
{
    if(cfurl == NULL)
        return NO;
    NSURL *url = LSSafeNSURLFromCFURL(cfurl);
    if([[url scheme] isEqualToString:@"file"] &&
       [[url pathExtension] caseInsensitiveCompare:@"appdir"] == NSOrderedSame) {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *appRunPath = [[url URLByAppendingPathComponent:@"AppRun"] path];
    if([fm fileExistsAtPath:appRunPath] && [fm isExecutableFileAtPath:appRunPath])
        return YES;
    }
    return NO;
}

static NSString *_LSSniffMIMETypeForFile(NSString *path)
{
    if(path == nil || [path length] == 0)
        return nil;
    int fd = open([path fileSystemRepresentation], O_RDONLY);
    if(fd < 0)
        return nil;
    uint8_t buf[256];
    ssize_t n = read(fd, buf, sizeof(buf));
    close(fd);
    if(n <= 0)
        return nil;

    if(n >= 5 && memcmp(buf, "%PDF-", 5) == 0)
        return @"application/pdf";
    if(n >= 8 && memcmp(buf, "\x89PNG\r\n\x1a\n", 8) == 0)
        return @"image/png";
    if(n >= 3 && buf[0] == 0xFF && buf[1] == 0xD8 && buf[2] == 0xFF)
        return @"image/jpeg";
    if(n >= 6 && (memcmp(buf, "GIF87a", 6) == 0 || memcmp(buf, "GIF89a", 6) == 0))
        return @"image/gif";
    if(n >= 4 && (memcmp(buf, "PK\x03\x04", 4) == 0))
        return @"application/zip";
    if(n >= 2 && memcmp(buf, "#!", 2) == 0)
        return @"text/plain";

    NSString *prefix = [[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSUTF8StringEncoding];
    if(prefix != nil) {
        NSString *lower = [[prefix stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
        if([lower hasPrefix:@"<!doctype html"] || [lower hasPrefix:@"<html"])
            return @"text/html";
        if([lower hasPrefix:@"<?xml"])
            return @"text/xml";
        BOOL printable = YES;
        for(ssize_t i = 0; i < n; i++) {
            uint8_t c = buf[i];
            if(c == 0 || (c < 0x20 && c != '\t' && c != '\n' && c != '\r')) {
                printable = NO;
                break;
            }
        }
        if(printable)
            return @"text/plain";
    }
    return @"application/octet-stream";
}

//------------------------------------------------------------------------
//    PUBLIC API
//------------------------------------------------------------------------

OSStatus LSOpenCFURLRef(CFURLRef inURL, CFURLRef _Nullable *outLaunchedURL)
{
    if(outLaunchedURL != NULL)
        *outLaunchedURL = NULL;
    if(inURL == NULL)
        return kLSDataErr;

    LSLaunchURLSpec spec;
    memset(&spec, 0, sizeof(spec));
    spec.itemURLs = CFArrayCreate(NULL, (const void **)&inURL, 1, &kCFTypeArrayCallBacks);
    spec.launchFlags = kLSLaunchDefaults;
    OSStatus rc = LSOpenFromURLSpec(&spec, outLaunchedURL);
    CFRelease(spec.itemURLs);
    return rc;
}

OSStatus LSOpenFromURLSpec(const LSLaunchURLSpec *inLaunchSpec, CFURLRef _Nullable *outLaunchedURL)
{
    if(outLaunchedURL != NULL)
        *outLaunchedURL = NULL;
    if(inLaunchSpec == NULL)
        return kLSDataErr;

    _LSInitializeDatabase();

    CFArrayRef taskArgs = NULL;
    CFDictionaryRef taskEnv = NULL;

    if(inLaunchSpec->launchFlags & kLSALaunchTaskEnvIsValid)
        taskEnv = inLaunchSpec->taskEnv;
    else
        taskEnv = (__bridge_retained CFDictionaryRef)[[NSPlatform currentPlatform] environment];

    if(inLaunchSpec->launchFlags & kLSALaunchTaskArgsIsValid)
        taskArgs = inLaunchSpec->taskArgs;

    if(inLaunchSpec->appURL) {
        LSLaunchURLSpec spec;
        memset(&spec, 0, sizeof(spec));
        spec.appURL = inLaunchSpec->appURL;
        spec.itemURLs = inLaunchSpec->itemURLs;
        spec.launchFlags = inLaunchSpec->launchFlags;
        spec.taskArgs = taskArgs;
        spec.taskEnv = taskEnv;
        OSStatus rc = _LSOpenAllWithSpecifiedApp(&spec, outLaunchedURL);
        if(!(inLaunchSpec->launchFlags & kLSALaunchTaskEnvIsValid) && taskEnv != NULL)
            CFRelease(taskEnv);
        return rc;
    }

    /* NOTE: enumerate with the CF API, not -objectEnumerator: the CFArray
     * arriving here is toll-free bridged but our -objectEnumerator path
     * does not survive the bridge (measured: it returns a bad pointer
     * that crashes in retain). */
    CFArrayRef cfItems = inLaunchSpec->itemURLs;
    CFIndex nItems = cfItems != NULL ? CFArrayGetCount(cfItems) : 0;
    if(nItems == 0) {
        if(!(inLaunchSpec->launchFlags & kLSALaunchTaskEnvIsValid) && taskEnv != NULL)
            CFRelease(taskEnv);
        return kLSDataErr;
    }

    OSStatus overallStatus = 0;
    for(CFIndex itemIdx = 0; itemIdx < nItems; itemIdx++) {
        NSURL *item = LSSafeNSURLFromCFURL((CFURLRef)CFArrayGetValueAtIndex(cfItems, itemIdx));
        if(item == nil) {
            overallStatus = kLSDataErr;
            break;
        }
        CFURLRef *slotOut = (itemIdx == 0) ? outLaunchedURL : NULL;
        NSString *scheme = [[item scheme] lowercaseString];
        if(scheme != nil && ![scheme isEqualToString:@"file"]) {
            NSArray *handlers = LSFindAppsForURLSchemeWithRole(scheme, kLSRolesAll, nil);
            NSURL *handler = [handlers firstObject];
            if(handler != nil) {
                LSLaunchURLSpec spec;
                memset(&spec, 0, sizeof(spec));
                spec.appURL = (__bridge_retained CFURLRef)handler;
                const void *itemPtr = (__bridge const void *)item;
                spec.itemURLs = CFArrayCreate(NULL, &itemPtr, 1, &kCFTypeArrayCallBacks);
                spec.launchFlags = inLaunchSpec->launchFlags;
                spec.taskArgs = taskArgs;
                spec.taskEnv = taskEnv;
                OSStatus rc = _LSOpenAllWithSpecifiedApp(&spec, slotOut);
                CFRelease(spec.appURL);
                CFRelease(spec.itemURLs);
                if(rc != 0) {
                    overallStatus = rc;
                    break;
                }
                continue;
            }
            overallStatus = kLSApplicationNotFoundErr;
            break;
        }

        if(LSIsNSBundle((__bridge CFURLRef)item)) {
            LSLaunchURLSpec spec;
            memset(&spec, 0, sizeof(spec));
            spec.appURL = (__bridge_retained CFURLRef)item;
            spec.itemURLs = NULL;
            spec.launchFlags = inLaunchSpec->launchFlags;
            spec.taskArgs = taskArgs;
            spec.taskEnv = taskEnv;
            OSStatus rc = _LSOpenAllWithSpecifiedApp(&spec, slotOut);
            CFRelease(spec.appURL);
            if(rc != 0) {
                overallStatus = rc;
                break;
            }
        } else if(LSIsAppDir((__bridge CFURLRef)item)) {
            LSLaunchURLSpec spec;
            memset(&spec, 0, sizeof(spec));
            spec.appURL = (__bridge_retained CFURLRef)([item URLByAppendingPathComponent:@"AppRun"]);
            spec.itemURLs = NULL;
            spec.launchFlags = inLaunchSpec->launchFlags;
            spec.taskArgs = taskArgs;
            spec.taskEnv = taskEnv;
            OSStatus rc = _LSOpenAllWithSpecifiedApp(&spec, slotOut);
            CFRelease(spec.appURL);
            if(rc != 0) {
                overallStatus = rc;
                break;
            }
        } else {
            NSFileManager *fm = [NSFileManager defaultManager];
            NSString *itemPath = [item path];
            BOOL isDir = NO;
            if(itemPath == nil || ![fm fileExistsAtPath:itemPath isDirectory:&isDir]) {
                overallStatus = kLSDataUnavailableErr;
                break;
            }

            NSString *uti = nil;
            if(isDir) {
                uti = @"public.folder";
            } else if([[item pathExtension] length] > 0) {
                uti = (__bridge_transfer NSString *)UTTypeCreatePreferredIdentifierForTag(
                    kUTTagClassFilenameExtension, (__bridge CFStringRef)[item pathExtension], NULL);
            } else {
                NSString *mime = _LSSniffMIMETypeForFile(itemPath);
                if(mime != nil) {
                    uti = (__bridge_transfer NSString *)UTTypeCreatePreferredIdentifierForTag(
                        kUTTagClassMIMEType, (__bridge CFStringRef)mime, NULL);
                }
                if(uti == nil)
                    uti = @"public.data";
            }

            if(uti == nil) {
                overallStatus = kLSApplicationNotFoundErr;
                break;
            }

            NSMutableArray *appCandidates = [NSMutableArray arrayWithCapacity:6];
            NSMutableArray *conforms = [NSMutableArray arrayWithCapacity:20];

            [conforms addObject:uti];
            for(NSUInteger x = 0; x < [conforms count]; ++x) {
                NSString *cur = [conforms objectAtIndex:x];
                NSArray *parents = (__bridge_transfer NSArray *)UTTypeCopyConformsTo((__bridge CFStringRef)cur);
                if(parents != nil) {
                    for(NSString *p in parents) {
                        if(![conforms containsObject:p])
                            [conforms addObject:p];
                    }
                }
            }

            int rc = kLSApplicationNotFoundErr;
            for(NSUInteger x = 0; x < [conforms count]; ++x) {
                if(LSFindAppsForUTI([conforms objectAtIndex:x], &appCandidates) == 0 &&
                   [appCandidates count] > 0) {
                    rc = 0;
                    break;
                }
            }
            if(rc != 0 || [appCandidates count] == 0) {
                overallStatus = kLSApplicationNotFoundErr;
                break;
            }

            LSLaunchURLSpec spec;
            memset(&spec, 0, sizeof(spec));
            spec.appURL = (__bridge_retained CFURLRef)[[appCandidates firstObject] copy];
            spec.itemURLs = (__bridge_retained CFArrayRef)[NSArray arrayWithObject:item];
            spec.launchFlags = inLaunchSpec->launchFlags;
            spec.taskArgs = taskArgs;
            spec.taskEnv = taskEnv;
            OSStatus openRc = _LSOpenAllWithSpecifiedApp(&spec, slotOut);
            CFRelease(spec.appURL);
            CFRelease(spec.itemURLs);
            if(openRc != 0) {
                overallStatus = openRc;
                break;
            }
        }
    }

    if(!(inLaunchSpec->launchFlags & kLSALaunchTaskEnvIsValid) && taskEnv != NULL)
        CFRelease(taskEnv);
    return overallStatus;
}

OSStatus LSRegisterURL(CFURLRef inURL, Boolean inUpdate)
{
    // Per Apple, inURL must be a file URL that refers to an app bundle
    // or executable. This version will also accept a .desktop file as
    // a special case.
    _LSInitializeDatabase();

    NSURL *appURL = (__bridge NSURL *)inURL;
    if([appURL isFileURL] == NO)
        return kLSDataErr;

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *appPath = [appURL path];
    BOOL isDir;
    BOOL exists = [fm fileExistsAtPath:appPath isDirectory:&isDir];
    BOOL isDesktopFile = [appPath hasSuffix:@".desktop"];

    if(exists == NO)
        return kLSNoExecutableErr;

    if(isDir == YES) {
        NSBundle *app = [NSBundle bundleWithPath:appPath];
        if([fm isExecutableFileAtPath:[app executablePath]] == NO)
            return kLSNoExecutableErr;
    } else {
        if( isDesktopFile == NO && [fm isExecutableFileAtPath:appPath] == NO)
            return kLSNoExecutableErr;
    }

    NSDictionary *attributes = [fm fileAttributesAtPath:appPath traverseLink:NO];

    // Does this app exist in the database already?
    LSAppRecord *appRecord = [[LSAppRecord alloc] initWithURL:appURL];
    LSAppRecord *appRecordInDB = [LSAppRecord new];

    // Use the parsed appRecord to handle .desktop files: the Exec=
    // is not the same as the appURL. Sigh.
    BOOL inDatabase = LSFindRecordInDatabase([appRecord URL], &appRecordInDB);

    if(inDatabase == YES && inUpdate == NO && [appRecord modificationDate] == [attributes fileModificationDate])
        return 0; // Date hasn't changed and "force update" not specified

    // Either record did not exist, file has been modified, or an update is forced
    BOOL rc = _LSAddRecordToDatabase(appRecord, inDatabase);
    return (rc == true) ? 0 : kLSServerCommunicationErr;
}

OSStatus LSCanURLAcceptURL(CFURLRef inItemURL, CFURLRef inTargetURL, LSRolesMask inRoleMask, LSAcceptanceFlags inFlags, Boolean *outAcceptsItem)
{
    (void)inFlags;
    if(outAcceptsItem == NULL || inItemURL == NULL || inTargetURL == NULL)
        return -50; /* paramErr */
    *outAcceptsItem = NO;
    _LSInitializeDatabase();

    NSURL *appURL = LSSafeNSURLFromCFURL(inTargetURL);
    if(appURL == nil || [appURL isFileURL] == NO)
        return kLSDataErr;

    LSAppRecord *appRecord = nil;
    if(LSFindRecordInDatabase(appURL, &appRecord) == NO || appRecord == nil) {
        if([[NSFileManager defaultManager] fileExistsAtPath:[appURL path]])
            appRecord = [[LSAppRecord alloc] initWithURL:appURL];
        if(appRecord == nil)
            return kLSApplicationNotFoundErr;
    }

    NSURL *itemURL = LSSafeNSURLFromCFURL(inItemURL);
    if(itemURL == nil)
        return kLSDataErr;

    NSString *itemScheme = [[itemURL scheme] lowercaseString];
    if(itemScheme == nil || [itemScheme isEqualToString:@"file"]) {
        NSString *ext = [itemURL pathExtension];
        CFStringRef uti = NULL;
        BOOL isDir = NO;
        NSString *itemPath = [itemURL path];
        if(itemPath != nil && [[NSFileManager defaultManager] fileExistsAtPath:itemPath isDirectory:&isDir] && isDir) {
            if([ext caseInsensitiveCompare:@"app"] == NSOrderedSame)
                uti = (__bridge_retained CFStringRef)@"com.apple.application-bundle";
            else
                uti = (__bridge_retained CFStringRef)@"public.folder";
        } else if([ext length] > 0) {
            uti = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension,
                (__bridge CFStringRef)ext, NULL);
        } else if(itemPath != nil) {
            NSString *mime = _LSSniffMIMETypeForFile(itemPath);
            if(mime != nil)
                uti = UTTypeCreatePreferredIdentifierForTag(kUTTagClassMIMEType,
                    (__bridge CFStringRef)mime, NULL);
            if(uti == NULL)
                uti = (__bridge_retained CFStringRef)@"public.data";
        }

        NSString *utiStr = uti ? (__bridge NSString *)uti : nil;
        CFArrayRef mimeTags = uti ? UTTypeCopyAllTagsWithClass(uti, kUTTagClassMIMEType) : NULL;

        NSEnumerator *docTypes = [[appRecord documentTypes] objectEnumerator];
        NSDictionary *docType;
        while((docType = [docTypes nextObject]) != nil) {
            if(![docType isKindOfClass:[NSDictionary class]])
                continue;
            if(!_acceptsRole([docType objectForKey:(__bridge NSString *)kCFBundleTypeRoleKey], inRoleMask))
                continue;

            BOOL matched = NO;
            NSArray *ctypes = [docType objectForKey:(__bridge NSString *)kLSItemContentTypesKey];
            if([ctypes isKindOfClass:[NSArray class]] && [ctypes count] > 0 && uti != NULL) {
                for(NSString *declaredUTI in ctypes) {
                    if(![declaredUTI isKindOfClass:[NSString class]])
                        continue;
                    if([declaredUTI isEqualToString:@"*"] ||
                       UTTypeConformsTo(uti, (__bridge CFStringRef)declaredUTI)) {
                        matched = YES;
                        break;
                    }
                }
            }
            if(!matched && [ext length] > 0) {
                NSArray *exts = [docType objectForKey:(__bridge NSString *)kCFBundleTypeExtensionsKey];
                if(_acceptsThing(exts, ext))
                    matched = YES;
            }
            if(!matched && mimeTags != NULL) {
                NSArray *mimes = [docType objectForKey:@"CFBundleTypeMIMETypes"];
                if([mimes isKindOfClass:[NSArray class]] && [mimes count] > 0) {
                    CFIndex mc = CFArrayGetCount(mimeTags);
                    for(CFIndex mi = 0; mi < mc; mi++) {
                        NSString *m = (__bridge NSString *)CFArrayGetValueAtIndex(mimeTags, mi);
                        if(_acceptsThing(mimes, m)) {
                            matched = YES;
                            break;
                        }
                    }
                }
            }
            if(matched) {
                *outAcceptsItem = YES;
                break;
            }
        }
        (void)utiStr;
        if(mimeTags != NULL) CFRelease(mimeTags);
        if(uti != NULL) CFRelease(uti);
    } else {
        NSEnumerator *appSchemes = [[appRecord URLSchemes] objectEnumerator];
        NSDictionary *appScheme;
        while((appScheme = [appSchemes nextObject]) != nil) {
            if(![appScheme isKindOfClass:[NSDictionary class]])
                continue;
            if(_acceptsThing([appScheme objectForKey:(__bridge NSString *)kCFBundleURLSchemesKey], itemScheme) &&
               _acceptsRole([appScheme objectForKey:(__bridge NSString *)kCFBundleTypeRoleKey], inRoleMask)) {
                *outAcceptsItem = YES;
                break;
            }
        }
    }

    return 0;
}

extern "C" OSStatus LSGetApplicationForURL(CFURLRef inURL, LSRolesMask inRoleMask,
    void *outAppRef, CFURLRef *outAppURL);

extern "C" CFArrayRef LSCopyAllRoleHandlersForURLScheme(CFStringRef inURLScheme, LSRolesMask inRoleMask)
{
    if(inURLScheme == NULL)
        return NULL;
    _LSInitializeDatabase();
    NSString *scheme = [LSSafeNSStringFromCFString(inURLScheme) lowercaseString];
    if(scheme == nil || [scheme length] == 0)
        return (__bridge_retained CFArrayRef)[NSArray array];
    NSMutableArray *bundleIDs = [NSMutableArray array];
    LSFindAppsForURLSchemeWithRole(scheme, inRoleMask, bundleIDs);
    return (__bridge_retained CFArrayRef)[NSMutableArray arrayWithArray:bundleIDs];
}

extern "C" CFArrayRef LSCopyAllHandlersForURLScheme(CFStringRef inURLScheme)
{
    return LSCopyAllRoleHandlersForURLScheme(inURLScheme, kLSRolesAll);
}

extern "C" CFStringRef LSCopyDefaultHandlerForURLScheme(CFStringRef inURLScheme)
{
    CFArrayRef handlers = LSCopyAllRoleHandlersForURLScheme(inURLScheme, kLSRolesAll);
    if(handlers == NULL)
        return NULL;
    CFStringRef result = NULL;
    if(CFArrayGetCount(handlers) > 0) {
        result = (CFStringRef)CFArrayGetValueAtIndex(handlers, 0);
        CFRetain(result);
    }
    CFRelease(handlers);
    return result;
}

/* 10.6+: default application for a URL. */
extern "C" CFURLRef LSCopyDefaultApplicationURLForURL(CFURLRef inURL, LSRolesMask inRoleMask, CFErrorRef *outError)
{
    if(outError) *outError = NULL;
    CFURLRef appURL = NULL;
    OSStatus rc = LSGetApplicationForURL(inURL, inRoleMask, NULL, &appURL);
    if(rc != 0)
        return NULL;
    return appURL;
}

/* Scan registered apps for one handling any UTI in utis OR MIME type in mimeType. */
static NSArray *LSFindAppsForContentTypesOrMIME(NSArray *utis, NSString *mimeType, LSRolesMask inRoleMask) {
    NSMutableArray *found = [NSMutableArray array];
    sqlite3 *pDB = 0;
    if(sqlite3_open([[LaunchServices database] UTF8String], &pDB) != SQLITE_OK) {
        sqlite3_close(pDB);
        return found;
    }
    sqlite3_stmt *stmt = NULL;
    if(sqlite3_prepare_v2(pDB, "SELECT apprecord FROM applications", -1, &stmt, NULL) != SQLITE_OK) {
        sqlite3_close(pDB);
        return found;
    }
    while(sqlite3_step(stmt) == SQLITE_ROW) {
        NSData *blob = [[NSData alloc]
            initWithBytes:sqlite3_column_blob(stmt, 0)
            length:sqlite3_column_bytes(stmt, 0)];
        LSAppRecord *rec = [NSKeyedUnarchiver unarchiveObjectWithData:blob];
        if(rec == nil) continue;
        for(NSDictionary *docType in [rec documentTypes]) {
            if(![docType isKindOfClass:[NSDictionary class]])
                continue;
            if(!_acceptsRole([docType objectForKey:(__bridge NSString *)kCFBundleTypeRoleKey], inRoleMask))
                continue;
            BOOL matched = NO;
            if(mimeType != nil) {
                NSArray *mimes = [docType objectForKey:@"CFBundleTypeMIMETypes"];
                if([mimes count] && _acceptsThing(mimes, mimeType))
                    matched = YES;
            }
            if(!matched && [utis count]) {
                NSArray *ctypes = [docType objectForKey:(__bridge NSString *)kLSItemContentTypesKey];
                NSArray *exts = [docType objectForKey:(__bridge NSString *)kCFBundleTypeExtensionsKey];
                for(NSString *u in utis) {
                    if([ctypes count]) {
                        if(_acceptsThing(ctypes, u)) {
                            matched = YES;
                            break;
                        }
                        for(NSString *declared in ctypes) {
                            if([declared isKindOfClass:[NSString class]] &&
                               UTTypeConformsTo((__bridge CFStringRef)u, (__bridge CFStringRef)declared)) {
                                matched = YES;
                                break;
                            }
                        }
                        if(matched) break;
                    }
                    if([exts count]) {
                        CFArrayRef tags = UTTypeCopyAllTagsWithClass((__bridge CFStringRef)u, kUTTagClassFilenameExtension);
                        if(tags != NULL) {
                            for(NSString *ext in (__bridge NSArray *)tags) {
                                if(_acceptsThing(exts, ext)) {
                                    matched = YES;
                                    break;
                                }
                            }
                            CFRelease(tags);
                        }
                    }
                    if(matched) break;
                }
            }
            if(matched) {
                if([rec URL] != nil && ![found containsObject:[rec URL]])
                    [found addObject:[rec URL]];
                break;
            }
        }
    }
    sqlite3_finalize(stmt);
    sqlite3_close(pDB);
    return found;
}

extern "C" CFURLRef LSCopyApplicationForMIMEType(CFStringRef inMIMEType, LSRolesMask inRoleMask, CFErrorRef *outError)
{
    if (outError) *outError = NULL;
    if (inMIMEType == NULL) return NULL;
    _LSInitializeDatabase();
    NSString *mime = [LSSafeNSStringFromCFString(inMIMEType) lowercaseString];
    CFArrayRef utis = UTTypeCreateAllIdentifiersForTag(kUTTagClassMIMEType, (__bridge CFStringRef)mime, NULL);
    NSArray *utiList = utis ? (__bridge NSArray *)utis : nil;
    NSArray *apps = LSFindAppsForContentTypesOrMIME(utiList, mime, inRoleMask);
    NSURL *handlerURL = [apps firstObject];
    if (utis) CFRelease(utis);
    return handlerURL ? (__bridge_retained CFURLRef)handlerURL : NULL;
}

extern "C" CFURLRef LSCopyDefaultApplicationURLForContentType(CFStringRef inContentType, LSRolesMask inRoleMask, CFErrorRef *outError)
{
    if (outError) *outError = NULL;
    if (inContentType == NULL) return NULL;
    _LSInitializeDatabase();
    NSString *uti = LSSafeNSStringFromCFString(inContentType);
    NSArray *apps = LSFindAppsForContentTypesOrMIME(uti ? @[uti] : nil, nil, inRoleMask);
    NSURL *handlerURL = [apps firstObject];
    return handlerURL ? (__bridge_retained CFURLRef)handlerURL : NULL;
}

typedef struct {
    uint8_t opaque[80];
} RavynLSFSRef;

typedef struct {
    uint32_t flags;
    uint32_t filetype;
    uint32_t creator;
    uint32_t extension;
} RavynLSItemInfoRecord;

static NSString *LSPathFromFSRef(const void *inRef) {
    if (inRef == NULL) return nil;
    const RavynLSFSRef *ref = (const RavynLSFSRef *)inRef;
    const char *p = (const char *)ref->opaque;
    if (memchr(p, '\0', sizeof(ref->opaque)) == NULL || p[0] == '\0')
        return nil;
    return [NSString stringWithUTF8String:p];
}

static void LSFillFSRefFromPath(NSString *path, void *outRef) {
    if (outRef == NULL) return;
    RavynLSFSRef *ref = (RavynLSFSRef *)outRef;
    memset(ref, 0, sizeof(*ref));
    if (path != nil) {
        const char *utf8 = [path UTF8String];
        if (utf8 != NULL)
            strlcpy((char *)ref->opaque, utf8, sizeof(ref->opaque));
    }
}

extern "C" OSStatus LSGetApplicationForInfo(OSType inType, OSType inCreator,
    CFStringRef inExtension, LSRolesMask inRoleMask, void *outAppRef, CFURLRef *outAppURL)
{
    (void)inType;
    (void)inCreator;
    if (outAppURL) *outAppURL = NULL;
    _LSInitializeDatabase();

    NSURL *handlerURL = nil;
    if (inExtension != NULL) {
        NSString *ext = [LSSafeNSStringFromCFString(inExtension) lowercaseString];
        if ([ext hasPrefix:@"."])
            ext = [ext substringFromIndex:1];
        if ([ext length] > 0) {
            CFArrayRef utis = UTTypeCreateAllIdentifiersForTag(
                kUTTagClassFilenameExtension, (__bridge CFStringRef)ext, NULL);
            NSArray *utiList = utis ? (__bridge NSArray *)utis : nil;
            NSArray *apps = LSFindAppsForContentTypesOrMIME(utiList, nil, inRoleMask);
            handlerURL = [apps firstObject];
            if (utis) CFRelease(utis);

            if (handlerURL == nil) {
                /* Direct extension fallback across registered documentTypes. */
                sqlite3 *pDB = 0;
                if (sqlite3_open([[LaunchServices database] UTF8String], &pDB) == SQLITE_OK) {
                    sqlite3_stmt *stmt = NULL;
                    if (sqlite3_prepare_v2(pDB, "SELECT apprecord FROM applications", -1, &stmt, NULL) == SQLITE_OK) {
                        while (sqlite3_step(stmt) == SQLITE_ROW && handlerURL == nil) {
                            NSData *blob = [[NSData alloc]
                                initWithBytes:sqlite3_column_blob(stmt, 0)
                                length:sqlite3_column_bytes(stmt, 0)];
                            LSAppRecord *rec = [NSKeyedUnarchiver unarchiveObjectWithData:blob];
                            if (rec == nil) continue;
                            for (NSDictionary *docType in [rec documentTypes]) {
                                if (!_acceptsRole([docType objectForKey:(__bridge NSString *)kCFBundleTypeRoleKey], inRoleMask))
                                    continue;
                                NSArray *exts = [docType objectForKey:(__bridge NSString *)kCFBundleTypeExtensionsKey];
                                if ([exts count] && _acceptsThing(exts, ext)) {
                                    handlerURL = [rec URL];
                                    break;
                                }
                            }
                        }
                        sqlite3_finalize(stmt);
                    }
                    sqlite3_close(pDB);
                }
            }
        }
    }

    if (handlerURL == nil)
        return kLSApplicationNotFoundErr;
    if (outAppRef != NULL)
        LSFillFSRefFromPath([handlerURL path], outAppRef);
    if (outAppURL != NULL)
        *outAppURL = (__bridge_retained CFURLRef)handlerURL;
    return 0;
}

extern "C" OSStatus LSGetApplicationForURL(CFURLRef inURL, LSRolesMask inRoleMask,
    void *outAppRef, CFURLRef *outAppURL)
{
    if(outAppURL) *outAppURL = NULL;
    if(inURL == NULL)
        return -50; /* paramErr */
    _LSInitializeDatabase();

    NSURL *url = LSSafeNSURLFromCFURL(inURL);
    if(url == nil)
        return kLSDataErr;

    NSURL *handlerURL = nil;
    NSString *scheme = [[url scheme] lowercaseString];
    if(scheme != nil && ![scheme isEqualToString:@"file"]) {
        NSArray *apps = LSFindAppsForURLSchemeWithRole(scheme, inRoleMask, nil);
        handlerURL = [apps firstObject];
    } else {
        NSString *ext = [url pathExtension];
        NSString *path = [url path];
        NSString *mime = nil;
        NSMutableArray *utis = [NSMutableArray array];

        BOOL isDir = NO;
        if(path != nil && [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDir] && isDir) {
            if([ext caseInsensitiveCompare:@"app"] == NSOrderedSame)
                [utis addObject:@"com.apple.application-bundle"];
            else
                [utis addObject:@"public.folder"];
        } else if([ext length] > 0) {
            CFArrayRef all = UTTypeCreateAllIdentifiersForTag(kUTTagClassFilenameExtension,
                (__bridge CFStringRef)ext, NULL);
            if(all != NULL) {
                for(CFIndex i = 0; i < CFArrayGetCount(all); i++)
                    [utis addObject:(__bridge NSString *)CFArrayGetValueAtIndex(all, i)];
                CFRelease(all);
            }
            if([utis count] == 0) {
                CFStringRef dyn = UTTypeCreatePreferredIdentifierForTag(
                    kUTTagClassFilenameExtension, (__bridge CFStringRef)ext, NULL);
                if(dyn != NULL) {
                    [utis addObject:(__bridge_transfer NSString *)dyn];
                }
            }
        } else if(path != nil) {
            mime = _LSSniffMIMETypeForFile(path);
            if(mime != nil) {
                CFStringRef muti = UTTypeCreatePreferredIdentifierForTag(
                    kUTTagClassMIMEType, (__bridge CFStringRef)mime, NULL);
                if(muti != NULL)
                    [utis addObject:(__bridge_transfer NSString *)muti];
            }
            if([utis count] == 0)
                [utis addObject:@"public.data"];
        }

        if([utis count] > 0 || mime != nil) {
            NSArray *apps = LSFindAppsForContentTypesOrMIME(utis, mime, inRoleMask);
            handlerURL = [apps firstObject];
        }
        if(handlerURL == nil && [ext length] > 0) {
            return LSGetApplicationForInfo(0, 0, (__bridge CFStringRef)ext, inRoleMask, outAppRef, outAppURL);
        }
    }

    if(handlerURL == nil)
        return kLSApplicationNotFoundErr;
    if(outAppRef != NULL)
        LSFillFSRefFromPath([handlerURL path], outAppRef);
    if(outAppURL != NULL)
        *outAppURL = (__bridge_retained CFURLRef)handlerURL;
    return 0;
}

extern "C" OSStatus LSGetApplicationForItem(const void *inItemRef, LSRolesMask inRoleMask,
    void *outAppRef, CFURLRef *outAppURL)
{
    if (outAppURL) *outAppURL = NULL;
    NSString *path = LSPathFromFSRef(inItemRef);
    if (path == nil)
        return kLSApplicationNotFoundErr;
    NSURL *itemURL = [NSURL fileURLWithPath:path];
    return LSGetApplicationForURL((__bridge CFURLRef)itemURL, inRoleMask, outAppRef, outAppURL);
}

extern "C" OSStatus LSCanRefAcceptItem(const void *inItemFSRef, const void *inTargetRef,
    LSRolesMask inRoleMask, LSAcceptanceFlags inFlags, Boolean *outAcceptsItem)
{
    if(outAcceptsItem == NULL)
        return -50;
    *outAcceptsItem = false;
    NSString *itemPath = LSPathFromFSRef(inItemFSRef);
    NSString *targetPath = LSPathFromFSRef(inTargetRef);
    if(itemPath == nil || targetPath == nil)
        return -50;
    NSURL *itemURL = [NSURL fileURLWithPath:itemPath];
    NSURL *targetURL = [NSURL fileURLWithPath:targetPath];
    return LSCanURLAcceptURL((__bridge CFURLRef)itemURL, (__bridge CFURLRef)targetURL,
                             inRoleMask, inFlags, outAcceptsItem);
}

extern "C" OSStatus LSCopyItemAttribute(CFURLRef inItemURL, LSRolesMask inRoleMask,
    CFStringRef inAttributeName, CFTypeRef *outValue)
{
    (void)inRoleMask;
    if (outValue) *outValue = NULL;
    if (inItemURL == NULL || inAttributeName == NULL || outValue == NULL)
        return -50; /* paramErr */

    NSURL *url = LSSafeNSURLFromCFURL(inItemURL);
    NSString *path = [url path];
    if (path == nil)
        return kLSApplicationNotFoundErr;

    struct stat st;
    if (stat([path UTF8String], &st) != 0)
        return -43; /* fnfErr */

    NSString *attr = LSSafeNSStringFromCFString(inAttributeName);
    NSString *name = [path lastPathComponent];
    NSString *ext = [path pathExtension];

    if ([attr isEqualToString:@"LSItemDisplayName"] || [attr isEqualToString:@"LSItemFSName"]) {
        *outValue = (__bridge_retained CFTypeRef)[name copy];
        return 0;
    }
    if ([attr isEqualToString:@"LSItemExtension"]) {
        *outValue = (__bridge_retained CFTypeRef)[ext copy];
        return 0;
    }
    if ([attr isEqualToString:@"LSItemIsInvisible"]) {
        *outValue = ([name hasPrefix:@"."]) ? kCFBooleanTrue : kCFBooleanFalse;
        return 0;
    }
    if ([attr isEqualToString:@"LSItemExtensionIsHidden"]) {
        *outValue = kCFBooleanFalse;
        return 0;
    }
    if ([attr isEqualToString:@"LSItemSize"]) {
        int64_t sz = (int64_t)st.st_size;
        *outValue = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &sz);
        return 0;
    }
    if ([attr isEqualToString:@"LSItemContentType"]) {
        if (S_ISDIR(st.st_mode)) {
            if ([ext caseInsensitiveCompare:@"app"] == NSOrderedSame)
                *outValue = (__bridge_retained CFStringRef)@"com.apple.application-bundle";
            else
                *outValue = (__bridge_retained CFStringRef)@"public.folder";
            return 0;
        }
        if ([ext length] > 0) {
            CFStringRef uti = UTTypeCreatePreferredIdentifierForTag(
                kUTTagClassFilenameExtension, (__bridge CFStringRef)ext, NULL);
            if (uti != NULL) {
                *outValue = uti;
                return 0;
            }
        }
        *outValue = (__bridge_retained CFStringRef)@"public.data";
        return 0;
    }
    return kLSApplicationNotFoundErr;
}

extern "C" OSStatus LSCopyItemInfoForURL(CFURLRef inURL, uint32_t inWhichInfo, void *outItemInfo)
{
    (void)inWhichInfo;
    if (inURL == NULL || outItemInfo == NULL)
        return -50;
    NSURL *url = LSSafeNSURLFromCFURL(inURL);
    NSString *path = [url path];
    if (path == nil)
        return -43;
    struct stat st;
    if (stat([path UTF8String], &st) != 0)
        return -43;

    RavynLSItemInfoRecord *rec = (RavynLSItemInfoRecord *)outItemInfo;
    memset(rec, 0, sizeof(*rec));
    if (S_ISDIR(st.st_mode)) {
        rec->flags |= 0x00000002u; /* kLSItemInfoIsContainer */
        if ([[path pathExtension] caseInsensitiveCompare:@"app"] == NSOrderedSame) {
            rec->flags |= 0x00000004u; /* kLSItemInfoIsPackage */
            rec->flags |= 0x00000008u; /* kLSItemInfoIsApplication */
        }
    } else {
        rec->flags |= 0x00000001u; /* kLSItemInfoIsPlainFile */
    }
    if ([[path lastPathComponent] hasPrefix:@"."])
        rec->flags |= 0x00000040u; /* kLSItemInfoIsInvisible */
    return 0;
}

extern "C" OSStatus LSOpenFSRef(const void *inRef, void *outLaunchedRef)
{
    NSString *path = LSPathFromFSRef(inRef);
    if (path == nil)
        return -43;
    NSURL *url = [NSURL fileURLWithPath:path];
    CFURLRef launched = NULL;
    OSStatus rc = LSOpenCFURLRef((__bridge CFURLRef)url, outLaunchedRef ? &launched : NULL);
    if (rc == 0 && outLaunchedRef != NULL) {
        if (launched != NULL) {
            NSURL *lurl = (__bridge NSURL *)launched;
            LSFillFSRefFromPath([lurl path], outLaunchedRef);
            CFRelease(launched);
        } else {
            LSFillFSRefFromPath(path, outLaunchedRef);
        }
    }
    return rc;
}
