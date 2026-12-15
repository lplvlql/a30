// Minimal CoreBluetooth shim for the Mac CLI.
// One-shot API: connect (system-connected peripheral first, else scan),
// discover characteristics, subscribe to the notify characteristic,
// write one frame, forward notify values to a C callback until it
// returns 1. Handles are never hardcoded; characteristics are chosen
// by UUID suffix with a first-match fallback, and every candidate is
// logged to stderr so hardware iteration shows the truth.
#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#include <string.h>
#include <stdio.h>
#include <time.h>

typedef int (*a30_cb)(const unsigned char *data, int len, void *ctx);

@interface A30Delegate : NSObject <CBCentralManagerDelegate, CBPeripheralDelegate>
@property(nonatomic, strong) CBPeripheral *periph;
@property(nonatomic, strong) CBCharacteristic *writeChar;
@property(nonatomic, strong) CBCharacteristic *notifyChar;
@property(nonatomic, strong) CBCharacteristic *fallbackWrite;
@property(nonatomic, strong) CBCharacteristic *fallbackNotify;
@property(nonatomic, assign) a30_cb cb;
@property(nonatomic, assign) void *ctx;
@property(nonatomic, assign) const unsigned char *frame;
@property(nonatomic, assign) int frameLen;
@property(nonatomic, assign) int done;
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
        if ([u isEqualToString:@"7777"] && writable) self.writeChar = c;
        if ([u isEqualToString:@"8888"] && notifiable) self.notifyChar = c;
    }
    self.servicesLeft -= 1;
    if (self.servicesLeft > 0) return;
    if (!self.writeChar) self.writeChar = self.fallbackWrite;
    if (!self.notifyChar) self.notifyChar = self.fallbackNotify;
    if (self.writeChar && self.notifyChar && !self.done && !self.subscribed) {
        self.subscribed = 1;
        fprintf(stderr, "[bt] chosen write=%s notify=%s\n",
                self.writeChar.UUID.UUIDString.UTF8String,
                self.notifyChar.UUID.UUIDString.UTF8String);
        [periph setNotifyValue:YES forCharacteristic:self.notifyChar];
    }
}

- (void)peripheral:(CBPeripheral *)periph
    didUpdateNotificationStateForCharacteristic:(CBCharacteristic *)characteristic
                                          error:(NSError *)error {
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
    didUpdateValueForCharacteristic:(CBCharacteristic *)characteristic
                              error:(NSError *)error {
    if (characteristic != self.notifyChar) return;
    if (error) { self.err = @"notify read failed"; self.done = 1; return; }
    NSData *d = characteristic.value;
    if (self.cb && self.cb((const unsigned char *)d.bytes, (int)d.length, self.ctx) == 1) {
        self.done = 1;
    }
}

@end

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
    while (!del.done && [[NSDate date] compare:deadline] == NSOrderedAscending) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    }
    int ok = del.done && del.err == nil ? 0 : -1;
    if (!del.done) {
        if (errBuf && errLen > 0) {
            const char *msg = "timeout waiting for device reply";
            snprintf(errBuf, errLen, "%s", msg);
        }
        ok = -1;
    } else if (del.err && errBuf && errLen > 0) {
        snprintf(errBuf, errLen, "%s", del.err.UTF8String);
    }
    if (del.periph) [mgr cancelPeripheralConnection:del.periph];
    return ok;
}
