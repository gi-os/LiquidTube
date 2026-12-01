#import "LiquidTube.h"
#import <dlfcn.h>
#import <Security/Security.h>

// Let Giovanni sign in to his own account. The app is signed and installed under its own id
// (com.gios.liquidtube) so it can carry his certificate and sit next to the App Store YouTube, but
// Google's sign-in and API keys are tied to YouTube's real id, its keychain group and its app group,
// none of which an ad-hoc signed copy has. So YouTube's own reads of those are answered as the App Store
// app would: the genuine bundle id, a keychain group this copy can actually use, and a folder standing in
// for the app group. The real signed id doesn't change (iOS checks it at launch); system frameworks still
// see it. The hook points are the ones PoomSmart's IAmYouTube found; nothing here is a toggle, since
// without it the app can't be signed in to.

static NSString *const LTBRealBundleID = @"com.google.ios.youtube";
static NSString *const LTBRealName = @"YouTube";

// MARK: - Who's asking

// Whether the code that called a hook is the app's own (its executable or one of its frameworks) rather
// than the system's: only the app's reads of the bundle id get the genuine one. /private/var and /var are
// the same place, so both paths are compared without that prefix.
static const char *LTBStripPrivate(const char *path) {
    return (path && strncmp(path, "/private/", 9) == 0) ? path + 8 : path;
}

static BOOL LTBCallerIsApp(void *returnAddress) {
    static const char *bundlePath;
    static size_t bundleLength;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *p = NSBundle.mainBundle.bundlePath.fileSystemRepresentation;
        bundlePath = p ? strdup(LTBStripPrivate(p)) : NULL;
        bundleLength = bundlePath ? strlen(bundlePath) : 0;
    });
    if (!bundleLength || !returnAddress) return NO;
    Dl_info info;
    if (dladdr(returnAddress, &info) == 0 || !info.dli_fname) return NO;
    return strncmp(LTBStripPrivate(info.dli_fname), bundlePath, bundleLength) == 0;
}

#define LTBCaller() __builtin_extract_return_addr(__builtin_return_address(0))

// MARK: - The genuine bundle id, for the app's own reads

%hook NSBundle
- (NSString *)bundleIdentifier {
    void *caller = LTBCaller();
    if (self == NSBundle.mainBundle && LTBCallerIsApp(caller)) return LTBRealBundleID;
    return %orig;
}

- (NSDictionary *)infoDictionary {
    void *caller = LTBCaller();
    NSDictionary *info = %orig;
    if (self != NSBundle.mainBundle || !info[@"CFBundleIdentifier"] || !LTBCallerIsApp(caller)) return info;
    // Asked for constantly, so the edited copy is made once.
    static NSDictionary *patched;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *copy = [info mutableCopy];
        copy[@"CFBundleIdentifier"] = LTBRealBundleID;
        patched = [copy copy];
    });
    return patched;
}

- (id)objectForInfoDictionaryKey:(NSString *)key {
    void *caller = LTBCaller();
    if (self == NSBundle.mainBundle && [key isKindOfClass:NSString.class] &&
        [key isEqualToString:@"CFBundleIdentifier"] && LTBCallerIsApp(caller)) return LTBRealBundleID;
    return %orig;
}
%end

// MARK: - Google's SDKs, each asked for the app's identity its own way

%group VersionUtils
%hook YTVersionUtils
+ (NSString *)appName { return LTBRealName; }
+ (NSString *)appID { return LTBRealBundleID; }
%end
%end

%group CastUtils
%hook GCKBUtils
+ (NSString *)appIdentifier { return LTBRealBundleID; }
%end
%end

%group DeviceInfo
%hook GPCDeviceInfo
+ (NSString *)bundleId { return LTBRealBundleID; }
%end
%end

%group OGLBundleName
%hook OGLBundle
+ (NSString *)shortAppName { return LTBRealName; }
%end
%end

%group VROverlay
%hook GVROverlayView
+ (NSString *)appName { return LTBRealName; }
%end
%end

%group PhenotypeFlags
%hook OGLPhenotypeFlagServiceImpl
- (NSString *)bundleId { return LTBRealBundleID; }
%end
%end

// MARK: - Looks like an App Store install

%group AnalyticsEnv
%hook APMAEU
+ (BOOL)isFAS { return YES; }
%end
%end

%group AppStoreEnv
%hook GULAppEnvironmentUtil
+ (BOOL)isFromAppStore { return YES; }
%end
%end

// MARK: - Google sign-in (SSO)

// The sign-in library keeps the app's name and id in two ivars set at init; they're corrected only if
// this version still has them (setting a missing key would throw).
%group SSOConfig
%hook SSOConfiguration
- (id)initWithClientID:(id)clientID supportedAccountServices:(id)services {
    id config = %orig;
    if (config) {
        Class cls = object_getClass(config);
        if (class_getInstanceVariable(cls, "_shortAppName")) [config setValue:LTBRealName forKey:@"_shortAppName"];
        if (class_getInstanceVariable(cls, "_applicationIdentifier")) [config setValue:LTBRealBundleID forKey:@"_applicationIdentifier"];
    }
    return config;
}
%end
%end

// Accounts are kept in the keychain under YouTube's access group, which this copy isn't entitled to. The
// group it does have is whatever the keychain files a new item under, so one probe item is added (or
// found) and its group read back. nil if the keychain refuses, and then YouTube's own answer stands.
static NSString *LTBKeychainGroup(void) {
    static NSString *group;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *query = @{
            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecAttrAccount: @"liquidtube.keychain-group",
            (__bridge id)kSecAttrService: @"liquidtube",
            (__bridge id)kSecReturnAttributes: @YES,
        };
        CFTypeRef result = NULL;
        OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
        if (status == errSecItemNotFound) status = SecItemAdd((__bridge CFDictionaryRef)query, &result);
        if (status == errSecSuccess && result) {
            NSDictionary *attributes = (__bridge_transfer NSDictionary *)result;
            id found = [attributes isKindOfClass:NSDictionary.class] ? attributes[(__bridge id)kSecAttrAccessGroup] : nil;
            if ([found isKindOfClass:NSString.class]) group = found;
        } else if (result) {
            CFRelease(result);
        }
        LTBLog(@"keychain group %@ (status %d)", group ? @"found" : @"not found", (int)status);
    });
    return group;
}

%group SSOKeychainNew
%hook SSOKeychainHelper
+ (NSString *)accessGroup { return LTBKeychainGroup() ?: %orig; }
+ (NSString *)sharedAccessGroup { return LTBKeychainGroup() ?: %orig; }
%end
%end

%group SSOKeychainOld
%hook SSOKeychainCore
+ (NSString *)accessGroup { return LTBKeychainGroup() ?: %orig; }
+ (NSString *)sharedAccessGroup { return LTBKeychainGroup() ?: %orig; }
%end
%end

// MARK: - The app group

// YouTube shares a container with its extensions through an app group this copy doesn't have (and the
// extensions are stripped at signing). Where iOS has no container to give, a folder in Documents stands in.
%hook NSFileManager
- (NSURL *)containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier {
    NSURL *url = %orig;
    if (url || !groupIdentifier) return url;
    NSURL *documents = [self URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;
    NSURL *standIn = [documents URLByAppendingPathComponent:@"AppGroup" isDirectory:YES];
    if (standIn) [self createDirectoryAtURL:standIn withIntermediateDirectories:YES attributes:nil error:nil];
    return standIn;
}
%end

%ctor {
    %init;   // NSBundle and NSFileManager, always present
    if (objc_getClass("YTVersionUtils")) %init(VersionUtils);
    if (objc_getClass("GCKBUtils")) %init(CastUtils);
    if (objc_getClass("GPCDeviceInfo")) %init(DeviceInfo);
    if (objc_getClass("OGLBundle")) %init(OGLBundleName);
    if (objc_getClass("GVROverlayView")) %init(VROverlay);
    if (objc_getClass("OGLPhenotypeFlagServiceImpl")) %init(PhenotypeFlags);
    if (objc_getClass("APMAEU")) %init(AnalyticsEnv);
    if (objc_getClass("GULAppEnvironmentUtil")) %init(AppStoreEnv);
    if (objc_getClass("SSOConfiguration")) %init(SSOConfig);
    if (objc_getClass("SSOKeychainHelper")) %init(SSOKeychainNew);
    if (objc_getClass("SSOKeychainCore")) %init(SSOKeychainOld);
}
