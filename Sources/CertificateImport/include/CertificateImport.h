#import <Security/Security.h>

/// Mirrors SecPKCS12Import's ownership convention.
OSStatus SPImportPKCS12(CFDataRef _Nonnull data, CFDictionaryRef _Nonnull options,
                       CFArrayRef _Nullable * _Nonnull CF_RETURNS_RETAINED items);
