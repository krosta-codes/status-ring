// Own minimal interposer: answers true for one entitlement, passes everything else through.
#include <Security/Security.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#define DYLD_INTERPOSE(_r,_o) __attribute__((used)) static struct{const void*r;const void*o;} _i_##_o __attribute__((section("__DATA,__interpose"))) = {(const void*)(unsigned long)&_r,(const void*)(unsigned long)&_o};
static CFTypeRef my_copy(SecTaskRef t, CFStringRef e, CFErrorRef *err) {
    if (e && CFStringCompare(e, CFSTR("com.apple.avfoundation.allow-system-wide-context"), 0) == kCFCompareEqualTo) { fprintf(stderr,"[interpose] forged entitlement\n"); return kCFBooleanTrue; }
    return SecTaskCopyValueForEntitlement(t, e, err);
}
DYLD_INTERPOSE(my_copy, SecTaskCopyValueForEntitlement)
