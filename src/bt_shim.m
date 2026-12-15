// Minimal CoreBluetooth shim for the Mac CLI, plus audio-transfer session.
// Two one-shot APIs share one delegate:
//  - a30_bt_run: connect, subscribe control notify, write one frame,
//    forward notify values to a C callback until it returns 1. (info)
//  - a30_bt_open_session / write / pump / close: subscribe control and
//    audio characteristics, let Zig drive writes and pacing. (replay)
// Handles are never hardcoded; characteristics are chosen by exact
// UUID with first-match fallbacks, and candidates are logged to stderr.
#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#include <string.h>
#include <stdio.h>
#include <time.h>

typedef int (*a30_cb)(const unsigned char *data, int len, void *ctx);
typedef void (*a30_sess_cb)(int kind, const unsigned char *data, int len, void *ctx);

@interface A30Delegate : NSObject <CBCentralManagerDelegate, CBPeripheralDelegate>
@property(nonatomic, strong) CBPeripheral *periph;
@property(nonatomic, strong) CBCharacteristic *writeChar;
@property(nonatomic, strong) CBCharacteristic *notifyChar;
@property(nonatomic, strong) CBCharacteristic *audioChar;
@property(nonatomic, strong) CBCharacteristic *fallbackWrite;
@property(nonatomic, strong) CBCharacteristic *fallbackNotify;
@property(nonatomic, strong) CBCharacteristic *fallbackAudio;
@property(nonatomic, assign) a30_cb cb;
@property(nonatomic, assign) a30_sess_cb sessCb;
@property(nonatomic, assign) void *ctx;
@property(nonatomic, assign) const unsigned char *frame;
@property(nonatomic, assign) int frameLen;
@property(nonatomic, assign) int done;
@property(nonatomic, assign) int sessionMode;
@property(nonatomic, assign) int ctrlReady;
@property(nonatomic, assign) int audioReady;
@property(nonatomic, assign) int servicesLeft;
@property(nonatomic, assign) int subscribed;
@property(nonatomic, strong) NSString *err;
@end

@implementation A30Delegate

- (NSArray<CBUUID *> *)svcUUIDs {
    return @[
        [CBUUID UUIDWithString:@"041AF5DA-0000-1000-8000-00805F9B34FB"],
        [CBUUID UUIDWithString:@"0209F5DA-0000-1000-8000-00805F9B34FB"],
    ];
}

- (void)centralManagerDidUpdateState:(CBCentralManager *)mgr {
    fprintf(stderr, "[bt] manager state=%ld\n", (long)mgr.state);
    fflush(stderr);
    if (mgr.state != CBManagerStatePoweredOn) {
        self.err = [NSString stringWithFormat:@"bluetooth not powered on (state %ld)", (long)mgr.state];
        self.done = 1;
        return;
    }
    NSArray *connected = [mgr retrieveConnectedPeripheralsWithServices:self.svcUUIDs];
    fprintf(stderr, "[bt] connected peripherals with service: %lu\n", (unsigned long)connected.count);
    for (CBPeripheral *p in connected) {
        fprintf(stderr, "[bt]   connected: %s\n", p.name.UTF8String ?: "(unnamed)");
    }
    CBPeripheral *pick = nil;
    for (CBPeripheral *p in connected) {
        if (p.name && [p.name containsString:@"A30"]) { pick = p; break; }
    }
    if (!pick && connected.count > 0) pick = connected[0];
    if (pick) {
        self.periph = pick;
        pick.delegate = self;
        [mgr connectPeripheral:pick options:nil];
    } else {
        fprintf(stderr, "[bt] scanning (no service filter, match by name)...\n");
        [mgr scanForPeripheralsWithServices:nil options:nil];
    }
}

- (void)centralManager:(CBCentralManager *)mgr
    didDiscoverPeripheral:(CBPeripheral *)periph
        advertisementData:(NSDictionary<NSString *, id> *)adv
                      RSSI:(NSNumber *)rssi {
    NSString *lname = periph.name.lowercaseString;
    BOOL nameHit = lname && ([lname containsString:@"a30"] || [lname containsString:@"soundcore"]);
    NSArray *svcs = adv[CBAdvertisementDataServiceUUIDsKey];
    BOOL svcHit = NO;
    for (CBUUID *want in self.svcUUIDs) {
        if ([svcs containsObject:want]) svcHit = YES;
    }
    if (!svcHit) {
        for (CBUUID *u in svcs) {
            if ([u.UUIDString.uppercaseString containsString:@"DAF5"]) svcHit = YES;
        }
    }
    if (nameHit || svcHit) {
        fprintf(stderr, "[bt] saw %s (nameHit=%d svcHit=%d rssi=%d)\n",
                periph.name.UTF8String ?: "(unnamed)", nameHit, svcHit, rssi.intValue);
    }
    if (nameHit || svcHit) {
        [mgr stopScan];
        self.periph = periph;
        periph.delegate = self;
        [mgr connectPeripheral:periph options:nil];
    }
}

- (void)centralManager:(CBCentralManager *)mgr didFailToConnectPeripheral:(CBPeripheral *)p
                     error:(NSError *)error {
    self.err = [NSString stringWithFormat:@"connect failed: %s", error.localizedDescription.UTF8String];
    self.done = 1;
}

- (void)centralManager:(CBCentralManager *)mgr didDisconnectPeripheral:(CBPeripheral *)p
                     error:(NSError *)error {
    fprintf(stderr, "[bt] disconnected err=%s\n", error ? error.localizedDescription.UTF8String : "(none)");
    if (!self.done) {
        self.err = @"peripheral disconnected before data";
        self.done = 1;
    }
}

- (void)centralManager:(CBCentralManager *)mgr didConnectPeripheral:(CBPeripheral *)periph {
    fprintf(stderr, "[bt] connected to %s, discovering services\n", periph.name.UTF8String ?: "?");
    fflush(stderr);
    [periph discoverServices:nil];
}

- (void)peripheral:(CBPeripheral *)periph didDiscoverServices:(NSError *)error {
    if (error) { self.err = @"service discovery failed"; self.done = 1; return; }
    self.servicesLeft = (int)periph.services.count;
    for (CBService *s in periph.services) {
        fprintf(stderr, "[bt] service %s\n", s.UUID.UUIDString.UTF8String);
        [periph discoverCharacteristics:nil forService:s];
    }
}

- (void)peripheral:(CBPeripheral *)periph
    didDiscoverCharacteristicsForService:(CBService *)service
                                   error:(NSError *)error {
    for (CBCharacteristic *c in service.characteristics) {
        NSString *u = [c.UUID.UUIDString uppercaseString];
        fprintf(stderr, "[bt]   char %s props=%u svc=%s\n", u.UTF8String,
                (unsigned)c.properties, service.UUID.UUIDString.UTF8String);
        BOOL writable = (c.properties & CBCharacteristicPropertyWrite) ||
                        (c.properties & CBCharacteristicPropertyWriteWithoutResponse);
        BOOL notifiable = (c.properties & CBCharacteristicPropertyNotify) ||
                          (c.properties & CBCharacteristicPropertyIndicate);
        if (writable && !self.fallbackWrite) self.fallbackWrite = c;
        if (notifiable && !self.fallbackNotify) self.fallbackNotify = c;
        if (writable && notifiable && !self.fallbackAudio) self.fallbackAudio = c;
        if ([u isEqualToString:@"7777"] && writable) self.writeChar = c;
        if ([u isEqualToString:@"8888"] && notifiable) self.notifyChar = c;
        if ([u isEqualToString:@"77777777-7777-7777-7777-777777777777"] && writable && notifiable) self.audioChar = c;
    }
    self.servicesLeft -= 1;
    if (self.servicesLeft > 0) return;
    if (!self.writeChar) self.writeChar = self.fallbackWrite;
    if (!self.notifyChar) self.notifyChar = self.fallbackNotify;
    if (!self.audioChar) self.audioChar = self.fallbackAudio;
    if (!self.done && !self.subscribed) {
        self.subscribed = 1;
        fprintf(stderr, "[bt] chosen write=%s notify=%s audio=%s\n",
                self.writeChar.UUID.UUIDString.UTF8String ?: "(none)",
                self.notifyChar.UUID.UUIDString.UTF8String ?: "(none)",
                self.audioChar.UUID.UUIDString.UTF8String ?: "(none)");
        if (self.sessionMode) {
            if (!self.writeChar || !self.notifyChar || !self.audioChar) {
                self.err = @"missing characteristics";
                self.done = 1;
                return;
            }
            [periph setNotifyValue:YES forCharacteristic:self.notifyChar];
            [periph setNotifyValue:YES forCharacteristic:self.audioChar];
        } else if (self.writeChar && self.notifyChar) {
            [periph setNotifyValue:YES forCharacteristic:self.notifyChar];
        } else {
            self.err = @"missing control characteristics";
            self.done = 1;
        }
    }
}

- (void)peripheral:(CBPeripheral *)periph
    didUpdateNotificationStateForCharacteristic:(CBCharacteristic *)characteristic
                                          error:(NSError *)error {
    if (self.sessionMode) {
        if (error) { self.err = @"notify subscribe failed"; self.done = 1; return; }
        if (characteristic == self.notifyChar && characteristic.isNotifying) self.ctrlReady = 1;
        if (characteristic == self.audioChar && characteristic.isNotifying) self.audioReady = 1;
        fprintf(stderr, "[bt] notify state ctrl=%d audio=%d char=%s\n", self.ctrlReady, self.audioReady,
                characteristic.UUID.UUIDString.UTF8String);
        return;
    }
    if (characteristic != self.notifyChar) return;
    if (error || !characteristic.isNotifying) {
        self.err = @"notify subscribe failed";
        self.done = 1;
        return;
    }
    NSData *data = [NSData dataWithBytes:self.frame length:self.frameLen];
    CBCharacteristicWriteType type = (self.writeChar.properties & CBCharacteristicPropertyWriteWithoutResponse)
        ? CBCharacteristicWriteWithoutResponse : CBCharacteristicWriteWithResponse;
    fprintf(stderr, "[bt] writing %d bytes type=%ld\n", self.frameLen, (long)type);
    [periph writeValue:data forCharacteristic:self.writeChar type:type];
}

- (void)peripheral:(CBPeripheral *)periph
    didWriteValueForCharacteristic:(CBCharacteristic *)characteristic
                             error:(NSError *)error {
    fprintf(stderr, "[bt] write result char=%s err=%s\n",
            characteristic.UUID.UUIDString.UTF8String,
            error ? error.localizedDescription.UTF8String : "(ok)");
    fflush(stderr);
}

- (void)peripheral:(CBPeripheral *)periph
    didUpdateValueForCharacteristic:(CBCharacteristic *)characteristic
                              error:(NSError *)error {
    if (self.sessionMode) {
        if (characteristic != self.notifyChar && characteristic != self.audioChar) return;
        if (error) return;
        int kind = characteristic == self.audioChar ? 1 : 0;
        NSData *d = characteristic.value;
        if (self.sessCb) self.sessCb(kind, (const unsigned char *)d.bytes, (int)d.length, self.ctx);
        return;
    }
    if (characteristic != self.notifyChar) return;
    if (error) { self.err = @"notify read failed"; self.done = 1; return; }
    NSData *d = characteristic.value;
    if (self.cb && self.cb((const unsigned char *)d.bytes, (int)d.length, self.ctx) == 1) {
        self.done = 1;
    }
}

@end

static A30Delegate *gDel = nil;
static CBCentralManager *gMgr = nil;

static void pumpUntil(int (^cond)(void), NSDate *deadline) {
    while (!cond() && [[NSDate date] compare:deadline] == NSOrderedAscending) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
}

static int finishErr(char *errBuf, int errLen, NSString *err) {
    if (errBuf && errLen > 0) snprintf(errBuf, errLen, "%s", err.UTF8String ?: "unknown error");
    return -1;
}

int a30_bt_run(const unsigned char *frame, int frameLen,
               int (*onData)(const unsigned char *, int, void *), void *ctx,
               char *errBuf, int errLen, int timeoutSec) {
    A30Delegate *del = [[A30Delegate alloc] init];
    del.cb = onData;
    del.ctx = ctx;
    del.frame = frame;
    del.frameLen = frameLen;
    fprintf(stderr, "[bt] run start, creating manager\n");
    fflush(stderr);
    CBCentralManager *mgr = [[CBCentralManager alloc] initWithDelegate:del
                                                                 queue:nil
                                                               options:@{CBCentralManagerOptionShowPowerAlertKey: @YES}];
    fprintf(stderr, "[bt] manager created, state=%ld\n", (long)mgr.state);
    fflush(stderr);
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeoutSec];
    pumpUntil(^{ return del.done == 1; }, deadline);
    int ok;
    if (!del.done) {
        ok = finishErr(errBuf, errLen, @"timeout waiting for device reply");
    } else if (del.err) {
        ok = finishErr(errBuf, errLen, del.err);
    } else {
        ok = 0;
    }
    if (del.periph) [mgr cancelPeripheralConnection:del.periph];
    return ok;
}

int a30_bt_open_session(void (*onData)(int, const unsigned char *, int, void *), void *ctx,
                        char *errBuf, int errLen, int timeoutSec) {
    gDel = [[A30Delegate alloc] init];
    gDel.sessionMode = 1;
    gDel.sessCb = onData;
    gDel.ctx = ctx;
    fprintf(stderr, "[bt] session open, creating manager\n");
    fflush(stderr);
    gMgr = [[CBCentralManager alloc] initWithDelegate:gDel
                                                queue:nil
                                              options:@{CBCentralManagerOptionShowPowerAlertKey: @YES}];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeoutSec];
    pumpUntil(^{ return gDel.done == 1 || (gDel.ctrlReady && gDel.audioReady); }, deadline);
    if (gDel.done) return finishErr(errBuf, errLen, gDel.err ?: @"session failed");
    if (!(gDel.ctrlReady && gDel.audioReady)) return finishErr(errBuf, errLen, @"timeout opening session");
    fprintf(stderr, "[bt] mtu maxWrite WN=%ld WR=%ld\n",
            (long)[gDel.periph maximumWriteValueLengthForType:CBCharacteristicWriteWithoutResponse],
            (long)[gDel.periph maximumWriteValueLengthForType:CBCharacteristicWriteWithResponse]);
    // Settle any pending write callbacks before returning.
    pumpUntil(^{ return 0; }, [NSDate dateWithTimeIntervalSinceNow:0.3]);
    return 0;
}

static int writeToChar(CBCharacteristic *ch, const unsigned char *data, int len) {
    if (!gDel || !gDel.periph || !ch) return -1;
    NSData *d = [NSData dataWithBytes:data length:len];
    CBCharacteristicWriteType type = (ch.properties & CBCharacteristicPropertyWriteWithoutResponse)
        ? CBCharacteristicWriteWithoutResponse : CBCharacteristicWriteWithResponse;
    [gDel.periph writeValue:d forCharacteristic:ch type:type];
    return 0;
}

static int writeAudioWR(const unsigned char *data, int len) {
    if (!gDel || !gDel.periph || !gDel.audioChar) return -1;
    NSData *d = [NSData dataWithBytes:data length:len];
    [gDel.periph writeValue:d forCharacteristic:gDel.audioChar type:CBCharacteristicWriteWithResponse];
    return 0;
}

int a30_bt_write_audio(const unsigned char *data, int len) {
    return writeToChar(gDel.audioChar, data, len);
}

int a30_bt_write_control(const unsigned char *data, int len) {
    return writeToChar(gDel.writeChar, data, len);
}

void a30_bt_pump(int millis) {
    if (!gDel || gDel.done) return;
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:millis / 1000.0];
    pumpUntil(^{ return gDel.done == 1; }, deadline);
}

int a30_bt_session_failed(void) {
    return gDel && gDel.done && gDel.err != nil;
}

void a30_bt_close_session(void) {
    if (gMgr && gDel.periph) [gMgr cancelPeripheralConnection:gDel.periph];
    gMgr = nil;
    gDel = nil;
}
