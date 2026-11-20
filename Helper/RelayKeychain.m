// A separate, reproducibly signed client keeps the login Keychain's application identity
// independent of Relay's interface. Never accept a service name or a keychain path from a caller.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

static OSStatus operate(NSString *action, NSString *account) {
    NSString *service = @"studio.relayswitch.provider";
    BOOL write = [action isEqual:@"put"];
    BOOL remove = [action isEqual:@"remove"];
    BOOL authorize = [action isEqual:@"authorize"];
    BOOL read = [action isEqual:@"read"] || authorize;
    BOOL exists = [action isEqual:@"exists"];
    if (!read && !exists && !write && !remove) return errSecParam;

    // This flag applies only to this short-lived process. Ordinary reads and lookups cannot
    // open SecurityAgent, including when the login keychain is locked or its ACL has changed.
    OSStatus status = SecKeychainSetUserInteractionAllowed(authorize || write || remove);
    if (status != errSecSuccess) return status;
    NSDictionary *query = @{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
                            (__bridge id)kSecAttrAccount:account, (__bridge id)kSecAttrService:service};
    if (write) {
        NSData *input = [[NSFileHandle fileHandleWithStandardInput] readDataToEndOfFile];
        id body = [NSJSONSerialization JSONObjectWithData:input options:0 error:nil];
        if (![body isKindOfClass:NSDictionary.class] || ![body[@"key"] isKindOfClass:NSString.class] ||
            ![body[@"label"] isKindOfClass:NSString.class] || ![body[@"key"] length]) return errSecParam;
        NSMutableDictionary *entry = [query mutableCopy];
        entry[(__bridge id)kSecAttrLabel] = [@"Relay · " stringByAppendingString:body[@"label"]];
        entry[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
        entry[(__bridge id)kSecValueData] = [body[@"key"] dataUsingEncoding:NSUTF8StringEncoding];
        return SecItemAdd((__bridge CFDictionaryRef)entry, NULL);
    }
    if (remove) {
        status = SecItemDelete((__bridge CFDictionaryRef)query);
        return status == errSecItemNotFound ? errSecSuccess : status;
    }

    // These items live in the file-based login keychain. Look up metadata for 'exists',
    // or ask for password bytes once for 'read' or the explicitly requested 'authorize'.
    UInt32 length = 0;
    void *bytes = NULL;
    status = SecKeychainFindGenericPassword(NULL, (UInt32)strlen(service.UTF8String), service.UTF8String,
                (UInt32)strlen(account.UTF8String), account.UTF8String,
                read ? &length : NULL, read ? &bytes : NULL, NULL);
    if (status != errSecSuccess || !read) return status;
    if (!bytes || !length) status = errSecDecode;
    else if (fwrite(bytes, 1, length, stdout) != length) status = errSecIO;
    if (bytes) SecKeychainItemFreeContent(NULL, bytes);
    return status;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        OSStatus status = errSecParam;
        if (argc == 3) {
            NSUUID *idValue = [[NSUUID alloc] initWithUUIDString:[NSString stringWithUTF8String:argv[2]]];
            if (idValue) status = operate([NSString stringWithUTF8String:argv[1]], idValue.UUIDString);
        }
        if (status == errSecSuccess) return 0;
        fprintf(stderr, "%d\n", (int)status);
        return 1;
    }
}
