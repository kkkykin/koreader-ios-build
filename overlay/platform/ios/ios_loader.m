/* iOS launcher for KOReader.

   Counterpart of base/osx_loader.c. SDL3's iOS support replaces
   `main` with a wrapper that calls UIApplicationMain first; once
   the runloop is up, it invokes our `SDL_main` (this file's main),
   which then boots Lua and hands off to reader.lua.

   Differences vs. macOS:
   - iOS apps have a flat bundle (no Contents/), and the working
     directory at launch is opaque, so we resolve paths via NSBundle.
   - `_NSGetExecutablePath` + `chdir(dirname/../koreader)` would land
     somewhere unrelated to the bundle.
*/

#import <Foundation/Foundation.h>

#include <SDL3/SDL_main.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/syslimits.h>

#include "lua.h"
#include "lualib.h"
#include "lauxlib.h"

#define LOGNAME "iOS loader"
#define LANGUAGE "en_US.UTF-8"
#define LUA_ERROR "failed to run lua chunk: %s\n"

static void ko_ios_open_startup_log(void) {
    NSArray<NSString *> *docs = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    if (docs.count == 0) return;
    NSString *directory = docs.firstObject;
    NSError *error = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:directory
                                 withIntermediateDirectories:YES
                                                  attributes:nil error:&error]) {
        fprintf(stderr, "[%s]: Documents directory failed: %s\n", LOGNAME,
                error.localizedDescription.UTF8String);
        return;
    }
    setenv("KO_HOME", directory.fileSystemRepresentation, 1);
    NSString *log = [directory stringByAppendingPathComponent:@"koreader-startup.log"];
    NSString *previousLog = [directory stringByAppendingPathComponent:@"koreader-startup.previous.log"];
    // rename replaces the older backup atomically and preserves the last run.
    // If rotation fails, leave its log intact and continue without redirecting.
    if (rename(log.fileSystemRepresentation, previousLog.fileSystemRepresentation) != 0
            && errno != ENOENT) {
        fprintf(stderr, "[%s]: startup log rotation failed: %s\n", LOGNAME, strerror(errno));
        return;
    }
    int fd = open(log.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) {
        fprintf(stderr, "[%s]: startup log open failed: %s\n", LOGNAME, strerror(errno));
        return;
    }
    dup2(fd, STDOUT_FILENO);
    dup2(fd, STDERR_FILENO);
    close(fd);
    setvbuf(stdout, NULL, _IOLBF, 0);
    setvbuf(stderr, NULL, _IONBF, 0);
    fprintf(stderr, "\n[%s]: launch %s; log: %s\n", LOGNAME,
            NSDate.date.description.UTF8String, log.fileSystemRepresentation);
}

static int ko_ios_traceback(lua_State *L) {
    luaL_traceback(L, L, lua_tostring(L, 1), 1);
    return 1;
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        ko_ios_open_startup_log();
        NSString *resourcePath = [[NSBundle mainBundle] resourcePath];
        if (!resourcePath) {
            fprintf(stderr, "[%s]: NSBundle resourcePath is nil\n", LOGNAME);
            return EXIT_FAILURE;
        }

        // The asset directory is `app/` rather than `koreader/` because the
        // launcher exec is named `KOReader` and APFS is case-insensitive by
        // default — `KOReader.app/KOReader` (file) and `KOReader.app/koreader/`
        // (dir) would collide.
        NSString *koreaderDir = [resourcePath stringByAppendingPathComponent:@"app"];
        fprintf(stderr, "[%s]: resources: %s\n", LOGNAME, koreaderDir.fileSystemRepresentation);
        if (chdir([koreaderDir fileSystemRepresentation]) != 0) {
            fprintf(stderr, "[%s]: chdir(%s) failed\n", LOGNAME,
                    [koreaderDir fileSystemRepresentation]);
            return EXIT_FAILURE;
        }

        if (setenv("LC_ALL", LANGUAGE, 1) != 0) {
            fprintf(stderr, "[%s]: setenv LC_ALL failed\n", LOGNAME);
            return EXIT_FAILURE;
        }

        /* On iOS the SDL window must match the display, otherwise the
         * default 600x800 emulator window leaves touches outside its
         * bounds doing nothing. Triggering the SDL_FULLSCREEN code path
         * makes SDL query SDL_GetCurrentDisplayMode and size to the
         * actual screen. */
        setenv("SDL_FULLSCREEN", "1", 1);

        /* Disable SDL's synthesis of mouse events from touches. On iOS
         * SDL3 fires both a FINGER_DOWN and a synthetic MOUSE_BUTTON_DOWN
         * for every tap, and the synthesized event isn't reliably tagged
         * with SDL_TOUCH_MOUSEID — so KOReader's input filter accepts
         * both and registers each tap twice. We have the real finger
         * events; we don't need fake mouse ones. */
        setenv("SDL_TOUCH_MOUSE_EVENTS", "0", 1);

        /* Tell Lua plugins (e.g. iosfilepicker.koplugin) we're on iOS.
         * KOReader still self-identifies as the SDL emulator otherwise. */
        setenv("KO_IOS", "1", 1);

        /* Cloud folder picking uses iOS 14 APIs; hide its plugin on
         * older systems while keeping local reading and OPDS available. */
        const char *filepicker = "0";
        if (@available(iOS 14.0, *)) {
            filepicker = "1";
        }
        setenv("KO_IOS_FILEPICKER", filepicker, 1);

        lua_State *L = luaL_newstate();
        if (!L) {
            fprintf(stderr, "[%s]: failed to allocate Lua state\n", LOGNAME);
            return EXIT_FAILURE;
        }
        luaL_openlibs(L);
        lua_createtable(L, argc - 1, 0);
        for (int i = 1; i < argc; ++i) {
            lua_pushstring(L, argv[i]);
            lua_rawseti(L, -2, i);
        }
        lua_setglobal(L, "arg");
        lua_pushcfunction(L, ko_ios_traceback);
        int error_handler = lua_gettop(L);
        fprintf(stderr, "[%s]: loading reader.lua\n", LOGNAME);
        int retval = luaL_loadfile(L, "reader.lua");
        if (!retval) {
            retval = lua_pcall(L, 0, LUA_MULTRET, error_handler);
        }
        if (retval) {
            fprintf(stderr, LUA_ERROR, lua_tostring(L, -1));
        }
        fprintf(stderr, "[%s]: reader.lua returned %d\n", LOGNAME, retval);
        lua_close(L);
        unsetenv("LC_ALL");
        unsetenv("KO_HOME");
        unsetenv("SDL_FULLSCREEN");
        unsetenv("SDL_TOUCH_MOUSE_EVENTS");
        unsetenv("KO_IOS");
        unsetenv("KO_IOS_FILEPICKER");
        return retval;
    }
}
