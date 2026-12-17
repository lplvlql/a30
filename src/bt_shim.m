// Minimal CoreBluetooth shim for the Mac CLI's audio-transfer session:
// a30_bt_open_session / write / pump / close subscribe the control and
// audio characteristics and let Zig drive writes and pacing.
// Handles are never hardcoded; characteristics are chosen by exact
// UUID with first-match fallbacks.
#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#include <string.h>
#include <stdio.h>
#include <time.h>

typedef void (*a30_sess_cb)(int kind, const unsigned char *data, int len, void *ctx);

@interface A30Delegate : NSObject <CBCentralManagerDelegate, CBPeripheralDelegate>
@property(nonatomic, strong) CBPeripheral *periph;
@property(nonatomic, strong) CBCharacteristic *writeChar;
@property(nonatomic, strong) CBCharacteristic *notifyChar;
@property(nonatomic, strong) CBCharacteristic *audioChar;
@property(nonatomic, strong) CBCharacteristic *fallbackWrite;
@property(nonatomic, strong) CBCharacteristic *fallbackNotify;
@property(nonatomic, strong) CBCharacteristic *fallbackAudio;
@property(nonatomic, assign) a30_sess_cb sessCb;
@property(nonatomic, assign) void *ctx;
@property(nonatomic, assign) int done;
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
    if (mgr.state != CBManagerStatePoweredOn) {
        self.err = [NSString stringWithFormat:@"bluetooth not powered on (state %ld)", (long)mgr.state];
        self.done = 1;
        return;
    }
    NSArray *connected = [mgr retrieveConnectedPeripheralsWithServices:self.svcUUIDs];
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
    if (!self.done) {
        self.err = @"peripheral disconnected before data";
        self.done = 1;
    }
}

- (void)centralManager:(CBCentralManager *)mgr didConnectPeripheral:(CBPeripheral *)periph {
    [periph discoverServices:nil];
}

- (void)peripheral:(CBPeripheral *)periph didDiscoverServices:(NSError *)error {
    if (error) { self.err = @"service discovery failed"; self.done = 1; return; }
    self.servicesLeft = (int)periph.services.count;
    for (CBService *s in periph.services) {
        [periph discoverCharacteristics:nil forService:s];
    }
}

- (void)peripheral:(CBPeripheral *)periph
    didDiscoverCharacteristicsForService:(CBService *)service
                                   error:(NSError *)error {
    for (CBCharacteristic *c in service.characteristics) {
        NSString *u = [c.UUID.UUIDString uppercaseString];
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
        if (!self.writeChar || !self.notifyChar || !self.audioChar) {
            self.err = @"missing characteristics";
            self.done = 1;
            return;
        }
        [periph setNotifyValue:YES forCharacteristic:self.notifyChar];
        [periph setNotifyValue:YES forCharacteristic:self.audioChar];
    }
}

- (void)peripheral:(CBPeripheral *)periph
    didUpdateNotificationStateForCharacteristic:(CBCharacteristic *)characteristic
                                          error:(NSError *)error {
    if (error) { self.err = @"notify subscribe failed"; self.done = 1; return; }
    if (characteristic == self.notifyChar && characteristic.isNotifying) self.ctrlReady = 1;
    if (characteristic == self.audioChar && characteristic.isNotifying) self.audioReady = 1;
}

- (void)peripheral:(CBPeripheral *)periph
    didUpdateValueForCharacteristic:(CBCharacteristic *)characteristic
                              error:(NSError *)error {
    if (characteristic != self.notifyChar && characteristic != self.audioChar) return;
    if (error) return;
    int kind = characteristic == self.audioChar ? 1 : 0;
    NSData *d = characteristic.value;
    if (self.sessCb) self.sessCb(kind, (const unsigned char *)d.bytes, (int)d.length, self.ctx);
}

// Wakes the run loop when CoreBluetooth can take the next write.
- (void)peripheralIsReadyToSendWriteWithoutResponse:(CBPeripheral *)periph {
}

@end

static A30Delegate *gDel = nil;
static CBCentralManager *gMgr = nil;

// Runs the main run loop until cond holds or the deadline passes; each
// runMode returns as soon as an event is handled, so waits end on the
// event, not on a time slice.
// The deadline is kept on the monotonic clock, so clock changes don't
// move it.
static double nowSec(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}

static void pumpUntil(int (^cond)(void), double seconds) {
    double deadline = nowSec() + seconds;
    double left;
    while (!cond() && (left = deadline - nowSec()) > 0) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:left]];
    }
}

static int finishErr(char *errBuf, int errLen, NSString *err) {
    if (errBuf && errLen > 0) snprintf(errBuf, errLen, "%s", err.UTF8String ?: "unknown error");
    return -1;
}

int a30_bt_open_session(void (*onData)(int, const unsigned char *, int, void *), void *ctx,
                        char *errBuf, int errLen, int timeoutSec) {
    gDel = [[A30Delegate alloc] init];
    gDel.sessCb = onData;
    gDel.ctx = ctx;
    gMgr = [[CBCentralManager alloc] initWithDelegate:gDel
                                                queue:nil
                                              options:@{CBCentralManagerOptionShowPowerAlertKey: @YES}];
    pumpUntil(^{ return gDel.done == 1 || (gDel.ctrlReady && gDel.audioReady); }, timeoutSec);
    if (gDel.done) return finishErr(errBuf, errLen, gDel.err ?: @"session failed");
    if (!(gDel.ctrlReady && gDel.audioReady)) return finishErr(errBuf, errLen, @"timeout opening session");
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

int a30_bt_write_audio(const unsigned char *data, int len) {
    return writeToChar(gDel.audioChar, data, len);
}

int a30_bt_write_control(const unsigned char *data, int len) {
    return writeToChar(gDel.writeChar, data, len);
}

// Waits until cond(arg) holds (1), the deadline passes (0) or the link
// drops (-1).
int a30_bt_wait(int (*cond)(void *), void *arg, int millis) {
    if (!gDel || gDel.done) return -1;
    pumpUntil(^{ return gDel.done == 1 || cond(arg); }, millis / 1000.0);
    if (gDel.done) return -1;
    return cond(arg) ? 1 : 0;
}

// Whether CoreBluetooth can take the next write without response.
int a30_bt_can_write(void) {
    return gDel && gDel.periph.canSendWriteWithoutResponse;
}

void a30_bt_close_session(void) {
    if (gMgr && gDel.periph) [gMgr cancelPeripheralConnection:gDel.periph];
    gMgr = nil;
    gDel = nil;
}
