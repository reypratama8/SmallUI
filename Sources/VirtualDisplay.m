#import "VirtualDisplay.h"

// Private CoreGraphics classes, looked up at run time so the app still launches if Apple removes them.
@protocol SUMode
- (instancetype)initWithWidth:(unsigned int)w height:(unsigned int)h refreshRate:(double)r;
@end
@protocol SUSettings
@property unsigned int hiDPI;
@property(retain) NSArray *modes;
@end
@protocol SUDescriptor
@property(retain) dispatch_queue_t queue;
@property(retain) NSString *name;
@property unsigned int maxPixelsWide, maxPixelsHigh, vendorID, productID, serialNum;
@property CGSize sizeInMillimeters;
@end
@protocol SUDisplay
@property(readonly) unsigned int displayID;
- (instancetype)initWithDescriptor:(id)d;
- (BOOL)applySettings:(id)s;
@end

id SUCreateVirtualDisplay(uint32_t w, uint32_t h, BOOL hidpi, double hz, CGSize mm,
                          uint32_t vendor, CGDirectDisplayID *displayID) {
    Class D = NSClassFromString(@"CGVirtualDisplay"), DD = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class S = NSClassFromString(@"CGVirtualDisplaySettings"), M = NSClassFromString(@"CGVirtualDisplayMode");
    if (!D || !DD || !S || !M) return nil;
    @try {
        id<SUDescriptor> d = [DD new];
        d.queue = dispatch_get_main_queue();
        d.name = @"Small UI";
        d.maxPixelsWide = hidpi ? w * 2 : w;
        d.maxPixelsHigh = hidpi ? h * 2 : h;
        d.sizeInMillimeters = mm;
        d.vendorID = vendor;
        d.productID = hidpi ? 1 : 2;
        d.serialNum = w;   // Separate identity per size, so macOS does not restore another size's mode.
        id<SUDisplay> v = [(id<SUDisplay>)[D alloc] initWithDescriptor:d];
        if (!v) return nil;
        id mode = [(id<SUMode>)[M alloc] initWithWidth:w height:h refreshRate:hz];
        id<SUSettings> s = [S new];
        s.hiDPI = hidpi;
        s.modes = @[mode];
        if (![v applySettings:s]) return nil;
        *displayID = v.displayID;
        return v;
    } @catch (NSException *e) {
        NSLog(@"Small UI: virtual display failed: %@", e);
        return nil;
    }
}
