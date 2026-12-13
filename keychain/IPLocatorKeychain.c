// IPLocatorKeychain: reads and writes IP Locator's VPN items in the login Keychain.
//
// macOS remembers "Always Allow" per program. The app changes with every update, so it would be
// asked again each time; this small program does not change (keychain/build.sh builds it once and
// the binary is kept in the repo), so the answer stays. It serves only IP Locator: the program that
// runs it must be IP Locator's own binary in /Applications or ~/Applications.
//
//   IPLocatorKeychain get <service>      prints the value          exit 0, 1 if there is none
//   IPLocatorKeychain set <service>      stores stdin as the value exit 0
//   IPLocatorKeychain delete <service>                             exit 0
// Exit 2: Keychain error (also when the user denies it), 64: usage, 77: not allowed.
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <libproc.h>
#include <limits.h>
#include <pwd.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static const char *me = "IPLocatorKeychain";

static int allowed_service(const char *s) {
#ifdef IPL_TEST
    return strncmp(s, "ip-locator-test-", 16) == 0;
#else
    return strcmp(s, "iplocator-vpn-username") == 0 || strcmp(s, "iplocator-vpn-password") == 0 || strcmp(s, "iplocator-vpn-totp") == 0;
#endif
}

static int allowed_caller(void) {
#ifdef IPL_TEST
    return 1;
#else
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(getppid(), path, sizeof path) <= 0) return 0;
    if (strcmp(path, "/Applications/IP Locator.app/Contents/MacOS/IPLocator") == 0) return 1;
    // The home folder from the user database, not $HOME, which the caller sets.
    struct passwd *pw = getpwuid(getuid());
    if (!pw || !pw->pw_dir) return 0;
    char mine[PATH_MAX];
    snprintf(mine, sizeof mine, "%s/Applications/IP Locator.app/Contents/MacOS/IPLocator", pw->pw_dir);
    return strcmp(path, mine) == 0;
#endif
}

static CFMutableDictionaryRef query(const char *service) {
    struct passwd *pw = getpwuid(getuid());
    CFMutableDictionaryRef q = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFStringRef s = CFStringCreateWithCString(NULL, service, kCFStringEncodingUTF8);
    CFStringRef a = CFStringCreateWithCString(NULL, pw ? pw->pw_name : "", kCFStringEncodingUTF8);
    CFDictionarySetValue(q, kSecClass, kSecClassGenericPassword);
    CFDictionarySetValue(q, kSecAttrService, s);
    CFDictionarySetValue(q, kSecAttrAccount, a);
    CFRelease(s);
    CFRelease(a);
    return q;
}

static int fail(const char *what, OSStatus st) {
    fprintf(stderr, "%s: %s failed (OSStatus %d)\n", me, what, (int)st);
    return 2;
}

static int get(const char *service) {
    CFMutableDictionaryRef q = query(service);
    CFDictionarySetValue(q, kSecReturnData, kCFBooleanTrue);
    CFDictionarySetValue(q, kSecMatchLimit, kSecMatchLimitOne);
    CFTypeRef out = NULL;
    OSStatus st = SecItemCopyMatching(q, &out);
    CFRelease(q);
    if (st == errSecItemNotFound) return 1;
    if (st != errSecSuccess || !out || CFGetTypeID(out) != CFDataGetTypeID()) {
        if (out) CFRelease(out);
        return fail("read", st);
    }
    fwrite(CFDataGetBytePtr(out), 1, (size_t)CFDataGetLength(out), stdout);
    CFRelease(out);
    return fflush(stdout) == 0 ? 0 : 2;
}

static int set(const char *service) {
    static unsigned char buf[65536];
    size_t n = fread(buf, 1, sizeof buf, stdin);
    if (!feof(stdin)) { fprintf(stderr, "%s: value too long\n", me); return 64; }
    CFDataRef data = CFDataCreate(NULL, buf, (CFIndex)n);
    memset(buf, 0, sizeof buf);
    CFMutableDictionaryRef q = query(service);
    CFMutableDictionaryRef change = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(change, kSecValueData, data);
    OSStatus st = SecItemUpdate(q, change);
    if (st == errSecItemNotFound) {
        CFDictionarySetValue(q, kSecValueData, data);
        st = SecItemAdd(q, NULL);
    }
    CFRelease(change);
    CFRelease(q);
    CFRelease(data);
    return st == errSecSuccess ? 0 : fail("write", st);
}

static int del(const char *service) {
    CFMutableDictionaryRef q = query(service);
    OSStatus st = SecItemDelete(q);
    CFRelease(q);
    return st == errSecSuccess || st == errSecItemNotFound ? 0 : fail("delete", st);
}

int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: %s get|set|delete <service>\n", me); return 64; }
    if (!allowed_caller()) { fprintf(stderr, "%s: only IP Locator may use this\n", me); return 77; }
    if (!allowed_service(argv[2])) { fprintf(stderr, "%s: not one of IP Locator's items: %s\n", me, argv[2]); return 77; }
    if (strcmp(argv[1], "get") == 0) return get(argv[2]);
    if (strcmp(argv[1], "set") == 0) return set(argv[2]);
    if (strcmp(argv[1], "delete") == 0) return del(argv[2]);
    fprintf(stderr, "usage: %s get|set|delete <service>\n", me);
    return 64;
}
