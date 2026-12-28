/* Copyright (c) 2006-2007 Christopher J. W. Lloyd
                 2009 Markus Hitter (mah@jump-ing.de)

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE. */

#import <Foundation/NSBundle.h>
#import <Foundation/NSLocale.h>
#import <Foundation/NSMapTable.h>
#import <Foundation/NSString.h>
#import <Foundation/NSPathUtilities.h>
#import <Foundation/NSProcessInfo.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSRaise.h>
#import <Foundation/NSError.h>
#import <Foundation/NSString.h>
#import <Foundation/NSPlatform.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSUserDefaults.h>
#import <objc/runtime.h>
#import <Foundation/NSRaiseException.h>

#import <objc/objc.h>
#import <CoreFoundation/CFBundle.h>
#import <CoreFoundation/CFString.h>
#import <CoreFoundation/CFArray.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSValue.h>
#import <Foundation/NSSet.h>
#include <stdio.h>
#include <fcntl.h>
#include <mach-o/loader.h>
#include <mach-o/fat.h>
#include <libkern/OSByteOrder.h>

typedef void *NSModuleHandle;
#if !defined(OBJC_EXPORT) && defined(OBJC_PUBLIC)
#define OBJC_EXPORT OBJC_PUBLIC
#endif
OBJC_EXPORT NSModuleHandle NSLoadModule(const char *path, NSError **error);
OBJC_EXPORT BOOL NSUnloadModule(NSModuleHandle handle);
OBJC_EXPORT const char *NSLastModuleError(void);
OBJC_EXPORT void *NSSymbolInModule(NSModuleHandle handle, const char *symbol);

#ifdef WIN32
#include <windows.h>
#else
#include <dlfcn.h>
#include <sys/param.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#endif

#if defined(LINUX) || defined(__FreeBSD__)
#include <sys/stat.h>

static inline unsigned int processMaps(char *maps, const char **soNames)
{
    unsigned int count = 0;
    char *cur = maps;
    char *eod = maps + strlen(maps);
    char *lastName = NULL;
    size_t lastNameLength = 0;
    do {
        char *eol = strchr(cur, '\n');
        if (!eol) {
            eol = eod;
        }
        *eol = 0;
#if defined(LINUX)
        char *name = strrchr(cur, ' ');
#else
	char *sp1 = strrchr(cur, ' ');
	*sp1 = 0;
	char *sp2 = strrchr(cur, ' ');
	*sp2 = 0;
	char *name = strrchr(cur, ' ');
#endif
        if (name) {
            name++;
        } else {
            name = cur;
        }
#if defined(LINUX)
        int nameLength = eol - name;
        if (name && nameLength > 2 && (strcmp(eol - 3, ".so") == 0 || strstr(name, ".so.")) &&
#else
        int nameLength = sp2 - name;
        if (name && nameLength > 2 && (strcmp(sp2 - 3, ".so") == 0 || strstr(name, ".so.")) &&
#endif
                (lastName == NULL || lastNameLength != nameLength ||
                 strncmp(lastName, name, lastNameLength) != 0)) {
            lastName = name;
            lastNameLength = nameLength;
            if (soNames) {
                soNames[count] = name;
            }
            count++;
        }
        if (!soNames) {
            *eol = '\n';
#if defined(__FreeBSD__)
	    *sp1 = *sp2 = ' ';
#endif
        }
        cur = eol + 1;
    } while (cur < eod);
    return count;
}


static const char **objc_copyImageNames(unsigned int *count)
{
    *count = 0;
#if defined(LINUX)
    FILE *f = fopen("/proc/self/maps", "r");
#else
    FILE *f = fopen("/proc/curproc/map", "r");
#endif
    if (f) {
#define SLICE_LENGTH 0xFFFE
        long length = 0;
        long pos = 0;
        long lastSlice = 0;
        char *maps = NULL;

        do {
            pos = length;
            length += SLICE_LENGTH;
            maps = realloc(maps, length + 1);
        } while ((lastSlice = fread(maps + pos, 1, SLICE_LENGTH, f)) == SLICE_LENGTH);
        maps[pos + lastSlice] = 0;
        fclose(f);

        *count = processMaps(maps, NULL);
        if (*count > 0) {
            int namesSize = (*count + 1) * sizeof(char*);
            void *mem = calloc(1, namesSize + length + 1);
            const char **names = mem;
            char *newMaps = mem + namesSize;
            memcpy(newMaps, maps, length + 1);
            if (names != NULL) {
                processMaps(newMaps, names);
                return names;
            } else {
                *count = 0;
            }
        }
        free(maps);
    }
    return NULL;
}

#endif //LINUX || __FreeBSD__

#ifdef WIN32
static char *lastErrorString(DWORD error) {
    LPVOID lpMsgBuf;

    FormatMessage(FORMAT_MESSAGE_ALLOCATE_BUFFER |
                  FORMAT_MESSAGE_FROM_SYSTEM |
                  FORMAT_MESSAGE_IGNORE_INSERTS,
                  NULL,
                  error,
                  MAKELANGID(LANG_NEUTRAL, SUBLANG_DEFAULT),	// Default language
                  (LPTSTR) &lpMsgBuf,
                  0,
                  NULL);

    return lpMsgBuf;
}

void OBJCRaiseWin32Failure(const char *name,const char *format,...) {
   DWORD   lastError=GetLastError();
   va_list arguments;

   va_start(arguments,format);

   fprintf(stderr,"ObjC:Win32:%ld,%s:",lastError,name);
   vfprintf(stderr,format,arguments);
   fprintf(stderr,"...\n");
   fflush(stderr);

   fprintf(stderr,"ObjC:Win32: ... %s\n",lastErrorString(lastError));
   fflush(stderr);
   va_end(arguments);
}

// only frameworks need to call this from DllMain, NSLoadModule will do it for loaded object files (i.e. bundles)
int OBJCRegisterDLL(HINSTANCE handle){
   int        i,bufferCapacity=32767;
   uint16_t   buffer[bufferCapacity+1];
   DWORD      bufferSize=GetModuleFileNameW(handle,buffer,bufferCapacity);

   if(bufferSize==0){
    OBJCRaiseWin32Failure("OBJCModuleFailed","OBJCInitializeModule, GetModuleFileName failed");
    return 1;
   }

   for(i=0;i<bufferSize;i++)
    if(buffer[i]=='\\')
     buffer[i]='/';

   int        size=WideCharToMultiByte(CP_UTF8,0,buffer,bufferSize,NULL,0,NULL,NULL);
   char       path[size+1];

   size=WideCharToMultiByte(CP_UTF8,0,buffer,bufferSize,path,size,NULL,NULL);
   path[size]='\0';

    OBJCLinkQueuedModulesToObjectFileWithPath(path);

   return 1;
}

NSModuleHandle NSLoadModule(const char *path, NSError **error) {
   NSModuleHandle handle;

   OBJCResetModuleQueue();

   handle=LoadLibrary(path);

    if(handle!=NULL) {
        OBJCRegisterDLL(handle);
    }
    else {
        if (error != NULL) {
            *error = [NSError errorWithDomain:NSWin32ErrorDomain code:GetLastError() userInfo:nil];
        }
    }

   return handle;
}
#else

NSModuleHandle NSLoadModule(const char *path, NSError **error) {
   NSModuleHandle handle;

    // dlopen doesn't accept partial paths.
    if (path[0] != '/' && path[0] != '.') {
        char buf[MAXPATHLEN];

        if (getcwd(buf, MAXPATHLEN) != NULL) {
            if (strlen(buf) < MAXPATHLEN - (1 + strlen(path))) {
                strncat(buf, "/", 1);
                strncat(buf, path, MAXPATHLEN - (1 + strlen(buf)));
                path = buf;
            } else {
                NSCLog("NSLoadModule: resulting path '%s/%s' exceeds MAXPATHLEN (%d)",
                        buf, path, MAXPATHLEN);
                return NULL;
            }
        } else {
          if (error != NULL) {
              *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:0 userInfo:[NSDictionary dictionaryWithObject:@"NSLoadModule: cannot find cwd and relative path specified" forKey:NSLocalizedDescriptionKey]];
          }
            return NULL;
        }
    }

    handle = dlopen(path, RTLD_NOW | RTLD_GLOBAL);
    if (handle == NULL) {
       if (error != NULL) {
           *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:0 userInfo:[NSDictionary dictionaryWithObject:[NSString stringWithFormat:@"%s", NSLastModuleError()] forKey:NSLocalizedDescriptionKey]];
       }
    }

    return handle;
}
#endif

BOOL NSUnloadModule(NSModuleHandle handle) {
#ifdef WIN32
   return NO;
#else
   if (dlclose(handle))
       return NO;

   return YES;
#endif
}

const char *NSLastModuleError(void) {
#ifdef WIN32
   return NULL;
#else
   return dlerror();
#endif
}

void *NSSymbolInModule(NSModuleHandle handle, const char *symbol) {
#ifdef WIN32
   return NULL;
#else
   return dlsym(handle, symbol);
#endif
}

NSString * const NSBundleDidLoadNotification=@"NSBundleDidLoadNotification";
NSString * const NSLoadedClasses=@"NSLoadedClasses";

@implementation NSBundle

static NSMutableArray *_allBundles=nil;
static NSMutableArray *_allFrameworks=nil;

static NSBundle   *mainBundle=nil;
static NSMapTable *nameToBundle=NULL;
static NSMapTable *pathToObject=NULL;

-(void)_setLoaded:(BOOL)loaded {
   _isLoaded=loaded;
}


/*
  Executables support:
    MyProgram.app/Contents/<platform>/MyProgram[.exe]
   or
    MyProgram[.exe]
    MyProgram.app/Contents/
  or
    MyProgram.app/MyProgram[.exe]
    [MyProgram.app/Resources]

 */
+ (NSString *)bundlePathFromModulePath:(NSString *)path
{
    path = [path stringByStandardizingPath];

    NSString *result = nil;
    NSString *directory = [path stringByDeletingLastPathComponent];
    NSString *extension = [[path pathExtension] lowercaseString];
    NSString *name = [[path lastPathComponent] stringByDeletingPathExtension];
    NSRange version = [name rangeOfString:@"."];

    if (version.location != NSNotFound) {
        name = [name substringToIndex:version.location];
    }

    if (![extension isEqualToString:NSPlatformLoadableObjectFileExtension]) {
        // Support for MyProgram.app/MyProgram[.exe]
        if ([[directory lastPathComponent] isEqualToString:[NSString stringWithFormat:@"%@.app", name]] == YES) {
            return directory;
        }
        else {
            NSString *check = [[directory stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"app"];
            
            if ([[NSFileManager defaultManager] fileExistsAtPath:check]) {
                result = check;
            } else {
                result = [[directory stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
            }
        }
    } else {
        NSString *loadablePrefix = NSPlatformLoadableObjectFilePrefix;
        NSString *check;

        if ([loadablePrefix length] > 0 && [name hasPrefix:loadablePrefix]) {
            name = [name substringFromIndex:[loadablePrefix length]];
        }
        
        if ([[directory lastPathComponent] isEqualToString:[NSString stringWithFormat:@"%@.bundle", name]] == YES) {
            return directory;
        }
        else {
            check = [[directory stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"framework"];
            
            if ([[NSFileManager defaultManager] fileExistsAtPath:check]) {
                result = check;
            } else {
                check = [[[directory stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"Frameworks"] stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"framework"]];
                if ([[NSFileManager defaultManager] fileExistsAtPath:check]) {
                    result = check;
                } else {
                    result = [[directory stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
                }
            }
        }
    }
    return result;
}


+(NSBundle *)bundleWithModulePath:(NSString *)path {
   NSBundle *result;

   path=[self bundlePathFromModulePath:path];

   result=[NSBundle bundleWithPath:path];

   [result _setLoaded:YES];

   return result;
}


+ (void)registerFrameworks
{
    if(_allFrameworks != nil)
        return;
    _allFrameworks = [NSMutableArray new];

    unsigned i, count;
    const char **array = objc_copyImageNames(&count);

    for (i = 0; i < count; i++) {
        NSString *path = [NSString stringWithUTF8String:array[i]];
        NSBundle *bundle = [NSBundle bundleWithModulePath:path];

        [_allFrameworks addObject:bundle];
    }
    free(array);
}


+ (void)initialize
{
    if (self == [NSBundle class]) {
        const char *module = getenv("CFProcessPath");
        if (!module) {
#if defined(GCC_RUNTIME_3) || defined(APPLE_RUNTIME_4)
            ssize_t bufSize = MAXPATHLEN;
            char *executablePath = alloca(bufSize + 1);
            if (_NSGetExecutablePath(executablePath, &bufSize) < 0) {
                executablePath = alloca(bufSize + 1);
                _NSGetExecutablePath(executablePath, &bufSize);
            }
            executablePath[bufSize] = 0;
            module = executablePath;
#else
            module = objc_mainImageName();
#endif
        }
        NSString *path = [NSString stringWithUTF8String:module];

        if (module == NULL) {
            NSCLog("+[NSBundle initialize]: module path for process is NULL");
        }

        _allBundles = [NSMutableArray new];
        _allFrameworks = [NSMutableArray new];
        pathToObject = NSCreateMapTable(NSObjectMapKeyCallBacks, NSObjectMapValueCallBacks, 0);
        nameToBundle = NSCreateMapTable(NSObjectMapKeyCallBacks, NSObjectMapValueCallBacks, 0);

        mainBundle = [NSBundle bundleWithModulePath:path];

        /* registerFrameworks() builds an NSBundle for every loaded dyld image and
         * enumerates directories for each one on the FAT32 volume, which costs
         * minutes on TCG.  Nothing in the desktop path needs +allFrameworks, so
         * build it lazily the first time it is actually asked for. */
        _allBundles = [NSMutableArray new];
    }
}


+(NSArray *)allBundles {
   return _allBundles;
}


+(NSArray *)allFrameworks {
   if(_allFrameworks == nil)
    [self registerFrameworks];
   return _allFrameworks;
}


+(NSBundle *)mainBundle {
   return mainBundle;
}


+ (NSBundle *)bundleForClass:(Class)class
{
    NSBundle *bundle = NSMapGet(nameToBundle, NSStringFromClass(class));

    if (bundle == nil) {
#ifdef GCC_RUNTIME_3
        const char *module = NULL;
        Dl_info info;
        if (dladdr(class, &info)) {
            module = info.dli_fname;
        }
#else
        const char *module = class_getImageName(class);
#endif

        if (module == NULL) {
            return [self mainBundle]; // this is correct behaviour for Nil class
        } else {
            NSString *path = [NSString stringWithUTF8String:module];

            bundle = [NSBundle bundleWithModulePath:path];
            NSMapInsert(nameToBundle, NSStringFromClass(class), bundle);
        }
    }

    return bundle;
}


static char kNSBundleModuleHandleKey;

static CFStringRef copyCFStringForNSString(NSString *str) {
   if (str == nil)
    return NULL;
   NSUInteger len = [str length];
   unichar stackBuf[256];
   unichar *buf = (len <= 256) ? stackBuf : NSZoneMalloc(NULL, len * sizeof(unichar));
   if (len > 0)
    [str getCharacters:buf range:NSMakeRange(0, len)];
   CFStringRef res = CFStringCreateWithCharacters(kCFAllocatorDefault, buf, (CFIndex)len);
   if (buf != stackBuf)
    NSZoneFree(NULL, buf);
   return res;
}

static NSString *nsStringForCFString(CFStringRef cfStr) {
   if (cfStr == NULL)
    return nil;
   CFIndex len = CFStringGetLength(cfStr);
   if (len == 0)
    return @"";
   unichar stackBuf[256];
   unichar *buf = (len <= 256) ? stackBuf : NSZoneMalloc(NULL, (NSUInteger)len * sizeof(unichar));
   CFStringGetCharacters(cfStr, CFRangeMake(0, len), buf);
   NSString *res = [NSString stringWithCharacters:buf length:(NSUInteger)len];
   if (buf != stackBuf)
    NSZoneFree(NULL, buf);
   return res;
}

static CFArrayRef copyCFStringArrayFromNSArray(NSArray *arr) {
   if (arr == nil)
    return NULL;
   CFMutableArrayRef cfArr = CFArrayCreateMutable(kCFAllocatorDefault, (CFIndex)[arr count], &kCFTypeArrayCallBacks);
   if (cfArr == NULL)
    return NULL;
   NSEnumerator *e = [arr objectEnumerator];
   id item;
   while ((item = [e nextObject]) != nil) {
    if ([item isKindOfClass:[NSString class]]) {
     CFStringRef s = copyCFStringForNSString((NSString *)item);
     if (s != NULL) {
      CFArrayAppendValue(cfArr, s);
      CFRelease(s);
     }
    }
   }
   return cfArr;
}

static NSArray *nsStringArrayFromCFArray(CFArrayRef cfArr) {
   if (cfArr == NULL)
    return [NSArray array];
   CFIndex count = CFArrayGetCount(cfArr);
   NSMutableArray *result = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
   for (CFIndex i = 0; i < count; i++) {
    CFTypeRef val = CFArrayGetValueAtIndex(cfArr, i);
    if (val != NULL && CFGetTypeID(val) == CFStringGetTypeID()) {
     NSString *s = nsStringForCFString((CFStringRef)val);
     if (s != nil)
      [result addObject:s];
    }
   }
   return result;
}

+(NSBundle *)bundleWithIdentifier:(NSString *)identifier {
   if (identifier == nil || [identifier length] == 0)
    return nil;

   if (mainBundle != nil && [[mainBundle bundleIdentifier] isEqualToString:identifier])
    return mainBundle;

   NSEnumerator *e = [_allBundles objectEnumerator];
   NSBundle *b;
   while ((b = [e nextObject]) != nil) {
    if ([[b bundleIdentifier] isEqualToString:identifier])
     return b;
   }

   e = [[self allFrameworks] objectEnumerator];
   while ((b = [e nextObject]) != nil) {
    if ([[b bundleIdentifier] isEqualToString:identifier])
     return b;
   }

   unsigned count = 0;
   const char **images = objc_copyImageNames(&count);
   if (images != NULL) {
    for (unsigned i = 0; i < count; i++) {
     NSString *modPath = [NSString stringWithUTF8String:images[i]];
     NSBundle *cand = [NSBundle bundleWithModulePath:modPath];
     if ([[cand bundleIdentifier] isEqualToString:identifier]) {
      free(images);
      return cand;
     }
    }
    free(images);
   }

   return nil;
}


- initWithPath:(NSString *)path
{
    NSBundle *realBundle = NSMapGet(pathToObject, path);

    if (realBundle != nil) {
        [self dealloc];
        return [realBundle retain];
    }

    _path = [[path stringByStandardizingPath] retain];
    _resourcePath = [[_path stringByAppendingPathComponent:@"Contents"] stringByAppendingPathComponent:@"Resources"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:_resourcePath]) {
        _resourcePath = [_path stringByAppendingPathComponent:@"Resources"]; 
    }
    [_resourcePath retain];

    _pluginPath = [[_path stringByAppendingPathComponent:@"Contents"] stringByAppendingPathComponent:@"PlugIns"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:_pluginPath]) {
        _pluginPath = [_path stringByAppendingPathComponent:@"PlugIns"];
    }
    [_pluginPath retain];

    _infoDictionary = nil;
    _localizedTables = nil;
    _isLoaded = NO;

    NSMapInsert(pathToObject, path, self);
#ifndef WIN32
// Need to verify this on Win32
    [_allBundles addObject:self];
#endif
    return self;
}

-(void)dealloc
{
	[_path release];
	[_resourcePath release];
	[_pluginPath release];
	[_infoDictionary release];
	[_localizedTables release];
	[super dealloc];
}

+(NSBundle *)bundleWithPath:(NSString *)path {
   return [[[self allocWithZone:NULL] initWithPath:path] autorelease];
}

/* macOS has this (10.6+) and Chrome calls it; the repo's NSBundle only had
   the path-based form. */
+(NSBundle *)bundleWithURL:(NSURL *)url {
   return [self bundleWithPath:[url path]];
}

+(NSString *)pathForResource:(NSString *)name ofType:(NSString *)type inDirectory:(NSString *)path {
	return [[NSBundle bundleWithPath: path] pathForResource:name ofType:type];
}
+(NSArray *)pathsForResourcesOfType:(NSString *)type inDirectory:(NSString *)path {
	return [[NSBundle bundleWithPath: path] pathsForResourcesOfType:type inDirectory: nil];
}
+(NSArray *)preferredLocalizationsFromArray:(NSArray *)localizations {
   return [self preferredLocalizationsFromArray:localizations forPreferences:[NSLocale preferredLanguages]];
}
+(NSArray *)preferredLocalizationsFromArray:(NSArray *)localizations forPreferences:(NSArray *)preferences {
   if (localizations == nil || [localizations count] == 0)
    return [NSArray array];

   CFArrayRef cfLocs = copyCFStringArrayFromNSArray(localizations);
   CFArrayRef cfPrefs = copyCFStringArrayFromNSArray(preferences);
   CFArrayRef cfRes = CFBundleCopyLocalizationsForPreferences(cfLocs, cfPrefs);
   NSArray *result = nsStringArrayFromCFArray(cfRes);
   if (cfRes != NULL) CFRelease(cfRes);
   if (cfPrefs != NULL) CFRelease(cfPrefs);
   if (cfLocs != NULL) CFRelease(cfLocs);

   if ([result count] == 0)
    return [NSArray arrayWithObject:[localizations objectAtIndex:0]];
   return result;
}

-(NSString *)bundlePath {
   return _path;
}

-(NSString *)resourcePath {
   return _resourcePath;
}

-(NSString *)builtInPlugInsPath {
   return _pluginPath;
}

-(NSDictionary *)infoDictionary {
   if(_infoDictionary==nil){

    NSString *path=[[[_path stringByAppendingPathComponent:@"Contents"] stringByAppendingPathComponent:@"Info"] stringByAppendingPathExtension:@"plist"];

    if(![[NSFileManager defaultManager] fileExistsAtPath:path])
     path=nil;

    if(path==nil)
     path=[self pathForResource:@"Info" ofType:@"plist" inDirectory:@"Resources"];
       
    if(![[NSFileManager defaultManager] fileExistsAtPath:path])
        path=[[_path stringByAppendingPathComponent:@"Info"] stringByAppendingPathExtension:@"plist"];

    _infoDictionary=[[NSDictionary allocWithZone:NULL] initWithContentsOfFile:path];

    if(_infoDictionary==nil)
     _infoDictionary=[NSDictionary new];
   }

   return _infoDictionary;
}

-(NSDictionary *)localizedInfoDictionary {
// FIXME: implement, dont uncomment NSUnimplementedMethod.
  // NSUnimplementedMethod();
   return [self infoDictionary];
}

-objectForInfoDictionaryKey:(NSString *)key {
   return [[self infoDictionary] objectForKey:key];
}

-(NSString *)bundleIdentifier {
   id d=[self infoDictionary];
   id r=[d objectForKey:@"CFBundleIdentifier"];
   return r;
}

-(NSString *)developmentLocalization {
   return [[self infoDictionary] objectForKey:@"CFBundleDevelopmentRegion"];
}
-(NSArray *)executableArchitectures {
   NSString *execPath = [self executablePath];
   if (execPath == nil)
    return nil;

   int fd = open([execPath fileSystemRepresentation], O_RDONLY);
   if (fd < 0)
    return nil;

   uint32_t magic = 0;
   ssize_t n = read(fd, &magic, sizeof(magic));
   if (n != sizeof(magic)) {
    close(fd);
    return nil;
   }

   NSMutableArray *archs = [NSMutableArray array];
   if (magic == MH_MAGIC_64) {
    struct mach_header_64 hdr;
    lseek(fd, 0, SEEK_SET);
    if (read(fd, &hdr, sizeof(hdr)) == sizeof(hdr))
     [archs addObject:[NSNumber numberWithInt:hdr.cputype]];
   } else if (magic == MH_MAGIC) {
    struct mach_header hdr;
    lseek(fd, 0, SEEK_SET);
    if (read(fd, &hdr, sizeof(hdr)) == sizeof(hdr))
     [archs addObject:[NSNumber numberWithInt:hdr.cputype]];
   } else if (magic == FAT_MAGIC || magic == FAT_CIGAM) {
    struct fat_header fhdr;
    lseek(fd, 0, SEEK_SET);
    if (read(fd, &fhdr, sizeof(fhdr)) == sizeof(fhdr)) {
     uint32_t count = (magic == FAT_CIGAM) ? OSSwapBigToHostInt32(fhdr.nfat_arch) : fhdr.nfat_arch;
     if (count > 64) count = 64;
     for (uint32_t i = 0; i < count; i++) {
      struct fat_arch arch;
      if (read(fd, &arch, sizeof(arch)) != sizeof(arch))
       break;
      cpu_type_t cputype = (magic == FAT_CIGAM) ? (cpu_type_t)OSSwapBigToHostInt32((uint32_t)arch.cputype) : arch.cputype;
      [archs addObject:[NSNumber numberWithInt:cputype]];
     }
    }
   } else if (magic == FAT_MAGIC_64 || magic == FAT_CIGAM_64) {
    struct fat_header fhdr;
    lseek(fd, 0, SEEK_SET);
    if (read(fd, &fhdr, sizeof(fhdr)) == sizeof(fhdr)) {
     uint32_t count = (magic == FAT_CIGAM_64) ? OSSwapBigToHostInt32(fhdr.nfat_arch) : fhdr.nfat_arch;
     if (count > 64) count = 64;
     for (uint32_t i = 0; i < count; i++) {
      struct fat_arch_64 arch;
      if (read(fd, &arch, sizeof(arch)) != sizeof(arch))
       break;
      cpu_type_t cputype = (magic == FAT_CIGAM_64) ? (cpu_type_t)OSSwapBigToHostInt32((uint32_t)arch.cputype) : arch.cputype;
      [archs addObject:[NSNumber numberWithInt:cputype]];
     }
    }
   }
   close(fd);
   return ([archs count] > 0) ? archs : nil;
}

-(NSArray *)localizations {
   NSMutableArray *result = [NSMutableArray array];
   NSMutableSet *seen = [NSMutableSet set];

   NSArray *plistLocs = [[self infoDictionary] objectForKey:@"CFBundleLocalizations"];
   if ([plistLocs isKindOfClass:[NSArray class]]) {
    NSEnumerator *e = [plistLocs objectEnumerator];
    NSString *loc;
    while ((loc = [e nextObject]) != nil) {
     if ([loc isKindOfClass:[NSString class]] && ![seen containsObject:loc]) {
      [seen addObject:loc];
      [result addObject:loc];
     }
    }
   }

   NSArray *contents = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:_resourcePath error:NULL];
   NSEnumerator *e = [contents objectEnumerator];
   NSString *entry;
   while ((entry = [e nextObject]) != nil) {
    if ([[entry pathExtension] isEqualToString:@"lproj"]) {
     NSString *loc = [entry stringByDeletingPathExtension];
     if (![loc isEqualToString:@"Base"] && ![seen containsObject:loc]) {
      [seen addObject:loc];
      [result addObject:loc];
     }
    }
   }

   NSString *devLoc = [self developmentLocalization];
   if (devLoc != nil && ![seen containsObject:devLoc]) {
    [seen addObject:devLoc];
    [result addObject:devLoc];
   }

   return result;
}
-(NSArray *)preferredLocalizations {
   return [NSBundle preferredLocalizationsFromArray:[self localizations]];
}
-(NSString *)_bundleSubdirectoryNamed:(NSString *)subName {
   NSString *contentsDir = [_path stringByAppendingPathComponent:@"Contents"];
   BOOL isDir = NO;
   if ([[NSFileManager defaultManager] fileExistsAtPath:contentsDir isDirectory:&isDir] && isDir)
    return [contentsDir stringByAppendingPathComponent:subName];
   return [_path stringByAppendingPathComponent:subName];
}
-(NSString *)privateFrameworksPath {
   return [self _bundleSubdirectoryNamed:@"Frameworks"];
}
-(NSString *)sharedFrameworksPath {
   return [self _bundleSubdirectoryNamed:@"SharedFrameworks"];
}
-(NSString *)sharedSupportPath {
   return [self _bundleSubdirectoryNamed:@"SharedSupport"];
}

-(NSString *)pathForAuxiliaryExecutable:(NSString *)executable {
   NSFileManager *fm=[NSFileManager defaultManager];
   NSString *path=[[self executablePath] stringByDeletingLastPathComponent];

   path=[path stringByAppendingPathComponent:executable];
   if ([fm isExecutableFileAtPath:path])
      return path;

   // Try to enhance compatibility with Unix-ish code.
   if ([NSPlatformExecutableFileExtension length]) {
      path=[path stringByAppendingPathExtension:NSPlatformExecutableFileExtension];
      if ([fm isExecutableFileAtPath:path])
         return path;
   }

   return nil;
}

-(Class)principalClass {
   NSString *name=[[self infoDictionary] objectForKey:@"NSPrincipalClass"];

   [self load];

   return (name==nil)?Nil:NSClassFromString(name);
}

-(Class)classNamed:(NSString *)className {
   [self load];

   return NSClassFromString(className);
}

-(BOOL)isLoaded {
   return _isLoaded;
}
-(BOOL)preflightAndReturnError:(NSError **)error {
   if (_isLoaded)
    return YES;
   NSString *execPath = [self executablePath];
   if (execPath == nil || ![[NSFileManager defaultManager] isReadableFileAtPath:execPath]) {
    if (error != NULL) {
     *error = [NSError errorWithDomain:NSCocoaErrorDomain
                                  code:260 /* NSFileReadNoSuchFileError */
                              userInfo:[NSDictionary dictionaryWithObject:@"Bundle executable not found or unreadable"
                                                                   forKey:NSLocalizedDescriptionKey]];
    }
    return NO;
   }
   NSArray *archs = [self executableArchitectures];
   if (archs == nil || [archs count] == 0) {
    if (error != NULL) {
     *error = [NSError errorWithDomain:NSCocoaErrorDomain
                                  code:3584 /* NSExecutableNotLoadableError */
                              userInfo:[NSDictionary dictionaryWithObject:@"Bundle executable is not a valid loadable binary"
                                                                   forKey:NSLocalizedDescriptionKey]];
    }
    return NO;
   }
   return YES;
}

/*
  Frameworks are organized as:
    Versions/Current/*.so
	Frameworks/MyFramework.framework/
  Bundles are organized like OS X with Contents/<operating system>
 */

-(NSString *)_findExecutable {
   NSString *type=[_path pathExtension];
   NSString *name=[[[self infoDictionary] objectForKey:@"CFBundleExecutable"] stringByDeletingPathExtension];
   NSString *checkDir;
   NSArray  *contents;
   NSInteger       i,count;

   if(name==nil)
    name=[[_path lastPathComponent] stringByDeletingPathExtension];

   if([type isEqualToString:@"framework"])
    checkDir=[[[_path stringByDeletingLastPathComponent] stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"Versions"];
   else
    checkDir=[[_path stringByAppendingPathComponent:@"Contents"] stringByAppendingPathComponent:NSPlatformExecutableDirectory];

   contents=[[NSFileManager defaultManager] directoryContentsAtPath:checkDir];
   count=[contents count];

   if(count == 0) {
    checkDir=[[_path stringByAppendingPathComponent:@"Contents"] stringByAppendingPathComponent:NSPlatformAlternateExecutableDirectory];
    contents=[[NSFileManager defaultManager] directoryContentsAtPath:checkDir];
    count=[contents count];
   }

// Need to check for <name>*  versioning
   for(i=0;i<count;i++){
    NSString *check=[contents objectAtIndex:i];

    if([check hasPrefix:name]){
     NSString *ext=[check pathExtension];

     if([ext isEqualToString:NSPlatformLoadableObjectFileExtension] ||
        [ext isEqualToString:NSPlatformExecutableFileExtension])
      return [checkDir stringByAppendingPathComponent:check];
    }
   }
    if ([type isEqualToString:@"app"] == YES) {
        return [[_path stringByAppendingPathComponent:name] stringByAppendingPathExtension:NSPlatformExecutableFileExtension];
    }
    else {
        return [[_path stringByAppendingPathComponent:name] stringByAppendingPathExtension:NSPlatformLoadableObjectFileExtension];
    }
}

-(NSString *)executablePath {
	if(!_executablePath)
	{
		_executablePath=[[self _findExecutable] retain];
	}
	return _executablePath;
}

-(BOOL)load {
    NSError *error = nil;
    BOOL result = [self loadAndReturnError:&error]; 
    
    if (result == NO) {
        NSLog(@"load of %@ FAILED [%@]", [self executablePath] , [error localizedDescription]);
    }
    
    return result;
}

-(BOOL)loadAndReturnError:(NSError **)error {
	if(!_isLoaded){
		NSString *load=[self executablePath];
        NSModuleHandle handle = NSLoadModule([load fileSystemRepresentation], error);
        if(handle == NULL){
            return NO;
        }
        objc_setAssociatedObject(self, &kNSBundleModuleHandleKey, [NSValue valueWithPointer:handle], OBJC_ASSOCIATION_RETAIN);
    }
	_isLoaded=YES;
    return YES;
}

-(BOOL)unload {
   if (!_isLoaded)
    return NO;

   NSValue *val = objc_getAssociatedObject(self, &kNSBundleModuleHandleKey);
   NSModuleHandle handle = (val != nil) ? [val pointerValue] : NULL;
   if (handle != NULL) {
    if (!NSUnloadModule(handle))
     return NO;
    objc_setAssociatedObject(self, &kNSBundleModuleHandleKey, nil, OBJC_ASSOCIATION_RETAIN);
   } else {
#ifndef WIN32
    NSString *execPath = [self executablePath];
    if (execPath != nil) {
     void *h = dlopen([execPath fileSystemRepresentation], RTLD_NOLOAD);
     if (h != NULL) {
      dlclose(h);
      if (dlclose(h) != 0)
       return NO;
     }
    }
#endif
   }
   _isLoaded = NO;
   return YES;
}

-(NSArray *)lookInDirectories {
    if (_lookInDirectories == nil) {
        /* Base.lproj first: Xcode has placed unlocalized resources there since
         * Xcode 4.5, and a bundle built by any current toolchain has nothing
         * under English.lproj.  Without this, -pathForResource:ofType: returns
         * nil for MainMenu.nib and the application starts with no menu bar at
         * all -- which looks like a nib-loading failure and is not one.  The
         * empty string keeps the Resources root in the list for hand-built
         * bundles that place files directly there. */
        _lookInDirectories = [[NSArray alloc] initWithObjects:@"Base.lproj",
                                      @"English.lproj", @"en.lproj", @"", nil];
    }
    return _lookInDirectories;
}

-(NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)ext
{
    NSString *path = [self pathForResource: name ofType: ext inDirectory:nil];
    
    // attention: fileURLWithPath returns a non-nil object for nil input, we don't want that
    return path ? [NSURL fileURLWithPath:path] : nil;
}

-(NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)ext subdirectory:(NSString *)subpath
{
    NSString *path = [self pathForResource: name ofType: ext inDirectory: subpath];
    return path ? [NSURL fileURLWithPath: path] : nil;
}

-(NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)ext subdirectory:(NSString *)subpath localization:(NSString *)localizationName
{
    NSString *path = [self pathForResource: name ofType: ext inDirectory: subpath forLocalization: localizationName];
    return path ? [NSURL fileURLWithPath: path] : nil;
}

-(NSString *)pathForResourceFile:(NSString *)file inDirectory:(NSString *)directory {
   NSArray  *lookIn=[self lookInDirectories];
   NSInteger i,count=[lookIn count];

   for(i=0;i<count;i++){
    NSString *path=[_resourcePath stringByAppendingPathComponent:[lookIn objectAtIndex:i]];
    if(directory!=nil)
     path=[path stringByAppendingPathComponent:directory];

    path=[path stringByAppendingPathComponent:file];

    BOOL value = (access([path UTF8String], F_OK) == 0);

    if(value){
     return path;
    }
   }

   return nil;
}

-(NSString *)pathForResource:(NSString *)name ofType:(NSString *)type inDirectory:(NSString *)directory {
   NSString *file,*path;

	if ([type length] && [[name pathExtension] isEqualToString:type]) {
		// Kill the type form the extension part if it's already there
		name = [name stringByDeletingPathExtension];
	}
    
#if 0 // Disabled - we don't use that and it's increasing the number of files to check for the resource
	if(type && [type length]!=0)
    file=[[name stringByAppendingFormat:@"-%@",NSPlatformResourceNameSuffix] stringByAppendingPathExtension:type];
   else
    file=[name stringByAppendingFormat:@"-%@",NSPlatformResourceNameSuffix];

   if((path=[self pathForResourceFile:file inDirectory:directory])!=nil)
    return path;
#endif

   if(type && [type length]!=0)
    file=[name stringByAppendingPathExtension:type];
   else
	file=name;

   path=[self pathForResourceFile:file inDirectory:directory];

   return path;
}

-(NSString *)pathForResource:(NSString *)name ofType:(NSString *)type inDirectory:(NSString *)path forLocalization:(NSString *)localization {
   if ([type length] && [[name pathExtension] isEqualToString:type])
    name = [name stringByDeletingPathExtension];

   NSString *file = (type && [type length] != 0) ? [name stringByAppendingPathExtension:type] : name;
   if (file == nil)
    return nil;

   if (localization != nil && [localization length] > 0) {
    NSString *lproj = [localization hasSuffix:@".lproj"] ? localization : [localization stringByAppendingPathExtension:@"lproj"];
    NSString *locDir = [_resourcePath stringByAppendingPathComponent:lproj];
    if (path != nil)
     locDir = [locDir stringByAppendingPathComponent:path];
    NSString *candidate = [locDir stringByAppendingPathComponent:file];
    if (access([candidate UTF8String], F_OK) == 0)
     return candidate;
   }

   NSString *baseDir = [_resourcePath stringByAppendingPathComponent:@"Base.lproj"];
   if (path != nil)
    baseDir = [baseDir stringByAppendingPathComponent:path];
   NSString *baseCand = [baseDir stringByAppendingPathComponent:file];
   if (access([baseCand UTF8String], F_OK) == 0)
    return baseCand;

   return [self pathForResource:name ofType:type inDirectory:path];
}

-(NSString *)pathForResource:(NSString *)name ofType:(NSString *)type {
   NSString *result=[self pathForResource:name ofType:type inDirectory:nil];

   return result;
}

-(NSArray *)pathsForResourcesOfType:(NSString *)type inDirectory:(NSString *)path {
	NSMutableArray *result=[NSMutableArray array];
 	NSString       *fullPath=[self resourcePath];

    if(path!=nil)
 	 fullPath=[fullPath stringByAppendingPathComponent:path];

	NSArray  *allFiles=[[NSFileManager defaultManager] directoryContentsAtPath:fullPath];
	NSInteger i,count=[allFiles count];

	for(i=0;i<count;i++){
     NSString *check=[allFiles objectAtIndex:i];

     if([type length] == 0 || [[check pathExtension] isEqualToString:type])
      [result addObject:[fullPath stringByAppendingPathComponent:check]];
	}

   return result;
}

-(NSArray *)pathsForResourcesOfType:(NSString *)type inDirectory:(NSString *)path forLocalization:(NSString *)localization {
   NSMutableArray *result = [NSMutableArray array];
   NSFileManager *fm = [NSFileManager defaultManager];

   NSMutableArray *searchDirs = [NSMutableArray array];
   if (localization != nil && [localization length] > 0) {
    NSString *lproj = [localization hasSuffix:@".lproj"] ? localization : [localization stringByAppendingPathExtension:@"lproj"];
    NSString *locDir = [_resourcePath stringByAppendingPathComponent:lproj];
    if (path != nil)
     locDir = [locDir stringByAppendingPathComponent:path];
    [searchDirs addObject:locDir];
   }
   NSString *baseDir = [_resourcePath stringByAppendingPathComponent:@"Base.lproj"];
   if (path != nil)
    baseDir = [baseDir stringByAppendingPathComponent:path];
   [searchDirs addObject:baseDir];

   NSString *rootDir = (path != nil) ? [_resourcePath stringByAppendingPathComponent:path] : _resourcePath;
   [searchDirs addObject:rootDir];

   NSEnumerator *dirEnum = [searchDirs objectEnumerator];
   NSString *dir;
   while ((dir = [dirEnum nextObject]) != nil) {
    NSArray *allFiles = [fm directoryContentsAtPath:dir];
    NSEnumerator *fileEnum = [allFiles objectEnumerator];
    NSString *check;
    while ((check = [fileEnum nextObject]) != nil) {
     if ([type length] == 0 || [[check pathExtension] isEqualToString:type])
      [result addObject:[dir stringByAppendingPathComponent:check]];
    }
   }

   return result;
}

-(NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table {
   NSString     *result;
   NSDictionary *dictionary;

   if([table length]==0)
    table=@"Localizable";

// NSLocalizedString needs to be thread safe.

   @synchronized(self){
    dictionary=[_localizedTables objectForKey:table];

    if(dictionary==nil){
     NSString     *path;
     NSString     *contents=nil;

     if(_localizedTables==nil)
      _localizedTables=[[NSMutableDictionary alloc] init];

     if((path=[self pathForResource:table ofType:@"strings"])!=nil)
      if((contents=[NSString stringWithContentsOfFile:path])!=nil){
       NS_DURING
        dictionary=[contents propertyListFromStringsFileFormat];
       NS_HANDLER
        dictionary=nil;
       NS_ENDHANDLER
      }

     if(dictionary==nil)
      dictionary=[NSDictionary dictionary];

     [_localizedTables setObject:dictionary forKey:table];
    }
   }

   if((result=[dictionary objectForKey:key])==nil)
	   result=(value!=nil && [value isEqual:@""] == NO)?value:key;

   return result;
}

-(NSString *)description {
   return [NSString stringWithFormat:@"<%@[0x%lx] path: %@ resourcePath: %@ isLoaded: %@>", object_getClass(self), self, _path, _resourcePath, (_isLoaded ? @"YES" : @"NO")];
}

@end

NSString *NSLocalizedString(NSString *key,NSString *comment) {
   return [[NSBundle mainBundle] localizedStringForKey:key value:nil table:nil];
}

NSString *NSLocalizedStringFromTable(NSString *key,NSString *table,NSString *comment) {
   return [[NSBundle mainBundle] localizedStringForKey:key value:nil table:table];
}

NSString *NSLocalizedStringFromTableInBundle(NSString *key,NSString *table,NSBundle *bundle,NSString *comment) {
   return [bundle localizedStringForKey:key value:nil table:table];
}
