/* libc compatibility for native dependencies on iOS 12.
 * Apple's newer SDK declares strchrnul, but iOS 12's libSystem lacks it.
 * Link it into the same dylib as its callers to avoid a lazy dyld failure.
 */
__attribute__((visibility("hidden")))
char *strchrnul(const char *string, int character) {
    unsigned char target = (unsigned char)character;
    while (*string && (unsigned char)*string != target) {
        ++string;
    }
    return (char *)string;
}
