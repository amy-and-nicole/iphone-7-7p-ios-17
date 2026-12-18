// locspoof: make locationd (only) see another iPhone model, like the iOS 16 port's iPhone 8 spoof, but per-process
// (camfix-style weak LC_LOAD_DYLIB in /usr/libexec/locationd). Interposes:
//   MGIsDeviceOfType(const uint8_t digest[20])  -> true only for the target's digest
//   MGGetProductType()                           -> target's product value
//   MGCopyAnswer("ProductType"/"HWModelStr")     -> target strings
//   sysctlbyname hw.machine/hw.product/hw.model/hw.target -> target strings
//   MGCopyAnswer/MGGetBoolAnswer("contains-cellular-radio") -> false (v2: as the SE 2, locationd otherwise waits
//   forever on the Intel baseband through libARI/libICEClient; the modem isn't up under 17)
// Device table: libMobileGestalt 17.7 (21H16) 0x1a0216d80, 0x1aa rows x 32 B {sha1[20], ..., +0x18 product value},
// rows sorted by board name (row 28 = D101, this phone). Target chosen by /private/var/db/locspoof (one word:
// ipad7 | se2 | iphone8 | off); default se2, iphone8 on the Qualcomm D10/D11. syslog: "locspoof: ...".
#include <stdint.h>
#include <stddef.h>
typedef const void *CFTypeRef;
extern int memcmp(const void *, const void *, size_t);
extern int strcmp(const char *, const char *);
extern size_t strlen(const char *);
extern void *memcpy(void *, const void *, size_t);
extern int open(const char *, int, ...);
extern long read(int, void *, size_t);
extern int close(int);
extern int sysctlbyname(const char *, void *, size_t *, void *, size_t);
extern void syslog(int, const char *, ...) __asm("_syslog");
extern int MGIsDeviceOfType(const uint8_t *);
extern uint64_t MGGetProductType(void);
extern CFTypeRef MGCopyAnswer(CFTypeRef, CFTypeRef);
extern int MGGetBoolAnswer(CFTypeRef);
extern const CFTypeRef kCFBooleanFalse;
extern CFTypeRef CFStringCreateWithCString(CFTypeRef, const char *, uint32_t);
extern int CFStringGetCString(CFTypeRef, char *, long, uint32_t);
extern long CFGetTypeID(CFTypeRef);
extern long CFStringGetTypeID(void);

struct target { const char *tag, *product, *model; uint8_t digest[20]; uint64_t pt; };
static const struct target targets[] = {
    { "se2", "iPhone12,8", "D79AP",
      { 0xc4,0x59,0xfd,0xb0,0xee,0xf4,0x55,0x58,0x8d,0xbc,0x6f,0x58,0x7c,0x20,0xa5,0x37,0x27,0x92,0xbb,0xf8 }, 0x80bb21e1 },
    { "ipad7", "iPad7,11", "J171AP",
      { 0x4d,0x01,0x3e,0x8f,0xae,0x97,0x6e,0x61,0xa7,0xb3,0xb6,0x9c,0xdb,0x5a,0x01,0x5f,0xa7,0xff,0x04,0xbb }, 0xd9472b31 },
    { "iphone8", "iPhone10,1", "D20AP",
      { 0xa9,0xb0,0x14,0xbc,0x70,0xd7,0xa9,0x91,0xa4,0xdb,0x2d,0x1a,0x54,0x15,0x62,0x86,0x44,0x26,0xb3,0x18 }, 0x89cccc92 },
};
static const struct target *T;   // NULL = off (pass through)
static void hook_spulib(void);


__attribute__((constructor)) static void locspoof_init(void) {
    char buf[32] = { 0 };
    int fd = open("/private/var/db/locspoof", 0);
    if (fd >= 0) { long n = read(fd, buf, sizeof buf - 1); close(fd); if (n < 0) n = 0; buf[n] = 0; }
    for (char *p = buf; *p; p++) if (*p == '\n' || *p == ' ' || *p == '\r') { *p = 0; break; }
    // default: se2 (Intel modem, like the D101/D111) or, on the Qualcomm D10/D11, iphone8 (D20: the same Mav16 modem).
    // The SE 2 identity makes locationd start its Intel baseband client (CLIceController -> libARI), whose registration
    // waits forever on a Qualcomm phone: locationd then answers no client and Maps/Compass hang at launch.
    T = &targets[0];
    { char hm[32] = { 0 }; size_t l = sizeof hm - 1;   // real board: our own sysctlbyname call is not interposed
      if (!sysctlbyname("hw.model", hm, &l, 0, 0) && (!strcmp(hm, "D10AP") || !strcmp(hm, "D11AP"))) T = &targets[2]; }
    if (buf[0]) {
        T = NULL;
        for (unsigned i = 0; i < sizeof targets / sizeof *targets; i++) if (!strcmp(buf, targets[i].tag)) T = &targets[i];
    }
    syslog(5, "locspoof v4: target %s (contains-cellular-radio=false)", T ? T->tag : "off");
    // the iOS 15 AOP rejects some iOS 17 command sizes (e.g. configure 0x06 65 -> 54); without the size probe
    // the motion coprocessor is never configured and locationd gets no compass/device-motion data
    hook_spulib();
}

static int my_MGIsDeviceOfType(const uint8_t *d) {
    if (!T) return MGIsDeviceOfType(d);
    return d && !memcmp(d, T->digest, 20);
}
static uint64_t my_MGGetProductType(void) { return T ? T->pt : MGGetProductType(); }
static CFTypeRef my_MGCopyAnswer(CFTypeRef key, CFTypeRef opts) {
    if (T && key && CFGetTypeID(key) == CFStringGetTypeID()) {
        char k[64];
        if (CFStringGetCString(key, k, sizeof k, 0x08000100)) {
            if (!strcmp(k, "ProductType")) return CFStringCreateWithCString(0, T->product, 0x08000100);
            if (!strcmp(k, "HWModelStr")) return CFStringCreateWithCString(0, T->model, 0x08000100);
            if (!strcmp(k, "contains-cellular-radio")) return kCFBooleanFalse;   // CF booleans are immortal
        }
    }
    return MGCopyAnswer(key, opts);
}
static int my_MGGetBoolAnswer(CFTypeRef key) {
    if (T && key && CFGetTypeID(key) == CFStringGetTypeID()) {
        char k[64];
        if (CFStringGetCString(key, k, sizeof k, 0x08000100) && !strcmp(k, "contains-cellular-radio")) return 0;
    }
    return MGGetBoolAnswer(key);
}
static int my_sysctlbyname(const char *name, void *old, size_t *oldlen, void *nw, size_t nwlen) {
    const char *v = 0;
    if (T && name && !nw) {
        if (!strcmp(name, "hw.machine") || !strcmp(name, "hw.product")) v = T->product;
        else if (!strcmp(name, "hw.model") || !strcmp(name, "hw.target")) v = T->model;
    }
    if (!v) return sysctlbyname(name, old, oldlen, nw, nwlen);
    size_t n = strlen(v) + 1;
    if (!oldlen) return -1;
    if (old) { if (*oldlen < n) { *oldlen = n; return -1; } memcpy(old, v, n); }
    *oldlen = n;
    return 0;
}


typedef uint32_t kern_return_t;
extern void IOHIDEventGetVendorDefinedData(const void *ev, uint8_t **data, long *len);
// Device-motion fix: the iOS 15 AOP's device-motion report (type 2) is 88 bytes; iOS 17's is 100, the same first 88 bytes
// (flags, u64, mag field 0x10, quaternion 0x1c, rotation rate 0x2c, gravity 0x38, mag bias 0x4c) plus three floats at
// 0x58-0x63. locationd drops anything not exactly 100 bytes ("Bad device motion report"), so hand it a padded copy.
// (Motion-coprocessor replies also start with 2 but are 72 bytes and pass through.)
static uint8_t dmring[64][104];
static uint32_t dmidx;
static void my_IOHIDEventGetVendorDefinedData(const void *ev, uint8_t **data, long *len) {
    IOHIDEventGetVendorDefinedData(ev, data, len);
    if (data && *data && len && *len == 88 && (*data)[0] == 2) {
        uint8_t *b = dmring[__atomic_fetch_add(&dmidx, 1, __ATOMIC_RELAXED) & 63];
        memcpy(b, *data, 88);
        for (int i = 88; i < 100; i++) b[i] = 0;
        *data = b; *len = 100;
        return;
    }
    // Compass calibration (motion-coprocessor reply type 24): iOS 15 AOP 77 bytes, iOS 17 89. iOS 17 inserted the
    // 12-byte pose vec3 at 0x29 (after bias 0x05, biasEstVar 0x11, scale 0x1d); quality/cost/coverage/earthDiffRatio/
    // planarity and the four temperatures move from 0x29 to 0x35.
    if (data && *data && len && *len == 77 && (*data)[0] == 24) {
        uint8_t *b = dmring[__atomic_fetch_add(&dmidx, 1, __ATOMIC_RELAXED) & 63];
        memcpy(b, *data, 0x29);
        for (int i = 0x29; i < 0x35; i++) b[i] = 0;
        memcpy(b + 0x35, *data + 0x29, 77 - 0x29);
        *data = b; *len = 89;
        return;
    }
}

// AOP commands. locationd's CLMotionCoprocessorCommander::sendCommandPayload calls slot +0x50 of
// AppleSPUHIDDriverClass::vtbl_v1 (AppleSPULib, shared cache), a thunk to SendCommand(drv, 0x20, in, inlen, out, outlen)
// = IOConnectCallMethod(sel 0, scalar 0x20). The vtable is in AppleSPULib's writable __DATA, so we swap that slot.
extern void *dlopen(const char *, int);
extern void *dlsym(void *, const char *);
extern int mprotect(void *, size_t, int);
typedef kern_return_t (*sendfn)(void *, const void *, size_t, void *, size_t *);
static sendfn orig_send;
// Size probe: the iOS 15 AOP (SPU builder 373) rejects some iOS 17 commands with kIOReturnUnsupported (0xe00002c7);
// its handlers check the input size exactly. For those command bytes, retry with shorter lengths (newer protocol
// revisions append fields) and remember the first length the AOP accepts.
static uint16_t fitlen[256];      // 0 = unknown, 0xffff = no length works
static kern_return_t my_send(void *iface, const void *in, size_t inn, void *out, size_t *outn) {
    uint8_t cmd = (in && inn) ? ((const uint8_t *)in)[0] : 0;
    size_t useln = inn;
    if (in && inn && fitlen[cmd] && fitlen[cmd] != 0xffff && fitlen[cmd] < inn) useln = fitlen[cmd];
    size_t osave = outn ? *outn : 0;
    kern_return_t kr = orig_send(iface, in, useln, out, outn);
    if (kr == 0xe00002c7 && in && inn > 1 && !fitlen[cmd]) {
        for (size_t l = inn - 1; l >= 1; l--) {
            if (outn) *outn = osave;
            kern_return_t k2 = orig_send(iface, in, l, out, outn);
            if (k2 == 0) { fitlen[cmd] = (uint16_t)l; kr = 0; break; }
            if (k2 != 0xe00002c7) { syslog(5, "locspoof: probe cmd 0x%x len %zu -> 0x%x (stop)", cmd, l, k2); break; }
        }
        if (!fitlen[cmd]) fitlen[cmd] = 0xffff;
        syslog(5, "locspoof: probe cmd 0x%x orig len %zu -> fit %u", cmd, inn, fitlen[cmd]);
    }
    return kr;
}
static void hook_spulib(void) {
    void *h = dlopen("/System/Library/Extensions/AppleSPU.kext/PlugIns/AppleSPULib.plugin/AppleSPULib", 2);
    void **vt = h ? (void **)dlsym(h, "_ZN22AppleSPUHIDDriverClass7vtbl_v1E") : 0;
    if (!vt) { syslog(5, "locspoof: no AppleSPULib vtbl_v1"); return; }
    void **slot = (void **)((char *)vt + 0x50);
    orig_send = (sendfn)*slot;
    uintptr_t pg = (uintptr_t)slot & ~(uintptr_t)0x3fff;
    mprotect((void *)pg, 0x4000, 3);
    *slot = (void *)my_send;
    syslog(5, "locspoof: vtbl_v1 %p slot+0x50 %p -> %p", (void *)vt, (void *)orig_send, (void *)my_send);
}
__attribute__((used)) static const struct { const void *rep, *orig; } interposers[] __attribute__((section("__DATA,__interpose"))) = {
    { (const void *)my_MGIsDeviceOfType, (const void *)MGIsDeviceOfType },
    { (const void *)my_MGGetProductType, (const void *)MGGetProductType },
    { (const void *)my_MGCopyAnswer,     (const void *)MGCopyAnswer },
    { (const void *)my_MGGetBoolAnswer,  (const void *)MGGetBoolAnswer },
    { (const void *)my_sysctlbyname,     (const void *)sysctlbyname },
    { (const void *)my_IOHIDEventGetVendorDefinedData, (const void *)IOHIDEventGetVendorDefinedData },
};
