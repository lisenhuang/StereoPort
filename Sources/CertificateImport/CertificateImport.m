#import "CertificateImport.h"
#import <Foundation/Foundation.h>

// Certain PKCS#12 files (including EC exports from LibreSSL) can raise an
// Objective-C exception in SecPKCS12Import's memory-only path on macOS.
// Convert that failure to an OSStatus before control returns to Swift.
OSStatus SPImportPKCS12(CFDataRef data, CFDictionaryRef options, CFArrayRef *items) {
    @try {
        return SecPKCS12Import(data, options, items);
    } @catch (NSException *exception) {
        if (![exception.name isEqualToString:NSInvalidArgumentException]) {
            @throw;
        }
        *items = NULL;
        return errSecDecode;
    }
}
