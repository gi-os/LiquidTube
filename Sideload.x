#import "LiquidTube.h"
#import <Security/Security.h>

// Let Giovanni sign in to his own account. The app is signed and installed under its own id
// (com.gios.liquidtube) so it can carry his certificate and sit next to the App Store YouTube, but
// Google's sign-in and API keys are tied to YouTube's real id, its keychain group and its app group,
// none of which an ad-hoc signed copy has; with the wrong id Google's sign-in page says "You can't sign in
// to this app because Google can't confirm that it's safe". So the id is answered as the App Store app's,
// to every caller: the system's own frameworks build the user agent and the sign-in web view from it too,
// and an earlier version that answered only YouTube's own code got exactly that refusal. The real signed
// id doesn't change (iOS checks it itself, not through NSBundle). This follows PoomSmart's IAmYouTube
// (MIT), the maintained fix for sideloaded YouTube; nothing here is a toggle, since without it the app
// can't be signed in to.

static NSString *const LTBRealBundleID = @"com.google.ios.youtube";
static NSString *const LTBRealName = @"YouTube";

// MARK: - The genuine bundle id

%hook NSBundle
+ (NSBundle *)bundleWithIdentifier:(NSString *)identifier {
    if ([identifier isKindOfClass:NSString.class] && [identifier isEqualToString:LTBRealBundleID]) return NSBundle.mainBundle;
    return %orig;
}

- (NSString *)bundleIdentifier {
    return self == NSBundle.mainBundle ? LTBRealBundleID : %orig;
}

- (NSDictionary *)infoDictionary {
    NSDictionary *info = %orig;
    if (self != NSBundle.mainBundle || !info[@"CFBundleIdentifier"]) return info;
    // Asked for constantly, so the edited copy is made once.
    static NSDictionary *patched;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *copy = [info mutableCopy];
        copy[@"CFBundleIdentifier"] = LTBRealBundleID;
        if (copy[@"CFBundleDisplayName"]) copy[@"CFBundleDisplayName"] = LTBRealName;
        if (copy[@"CFBundleName"]) copy[@"CFBundleName"] = LTBRealName;
        patched = [copy copy];
    });
    return patched;
}

- (id)objectForInfoDictionaryKey:(NSString *)key {
    if (self != NSBundle.mainBundle || ![key isKindOfClass:NSString.class]) return %orig;
    if ([key isEqualToString:@"CFBundleIdentifier"]) return LTBRealBundleID;
    if ([key isEqualToString:@"CFBundleDisplayName"] || [key isEqualToString:@"CFBundleName"]) return LTBRealName;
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

// The "source" the sign-in requests name themselves by.
%group SSOLogin
%hook SSOClientLogin
+ (NSString *)defaultSourceString { return LTBRealBundleID; }
%end
%end

// Keeps a block of client attestation data out of every request's context: it describes this copy, not the
// App Store app, and the servers refuse requests carrying it (playback stops a few seconds in).
%group HotConfig
%hook YTHotConfig
- (BOOL)clientInfraClientConfigIosEnableFillingEncodedHacksInnertubeContext { return NO; }
%end
%end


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
    if (objc_getClass("SSOClientLogin")) %init(SSOLogin);
    if (objc_getClass("YTHotConfig")) %init(HotConfig);
    if (objc_getClass("SSOKeychainHelper")) %init(SSOKeychainNew);
    if (objc_getClass("SSOKeychainCore")) %init(SSOKeychainOld);
}
