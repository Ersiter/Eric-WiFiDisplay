#import "VirtualDisplay.h"

// Runtime signatures checked against Chromium's virtual_display_util_mac.mm.
// There is no public display-creation API in the macOS 26.4 SDK.
@protocol WFDDescriptor
@property(nonatomic, strong) NSString *name;
@property(nonatomic, strong) id queue;
@property(nonatomic) uint32_t vendorID, productID, serialNum, serialNumber;
@property(nonatomic) uint32_t maxPixelsWide, maxPixelsHigh;
@property(nonatomic) CGPoint redPrimary, greenPrimary, bluePrimary, whitePoint;
@property(nonatomic) CGSize sizeInMillimeters;
@end

@protocol WFDPanel
- (instancetype)initWithDescriptor:(id)d;
- (BOOL)applySettings:(id)s;
- (uint32_t)displayID;
@end
@protocol WFDMode
- (instancetype)initWithWidth:(uint32_t)w height:(uint32_t)h refreshRate:(double)hz;
@end
@protocol WFDSettings
@property(nonatomic, strong) NSArray *modes;
@property(nonatomic) uint32_t hiDPI, rotation;
@end

@implementation WFDVirtualDisplay {
    id<WFDPanel> _panel;
}
+ (BOOL)available {
    Class display = NSClassFromString(@"CGVirtualDisplay");
    Class mode = NSClassFromString(@"CGVirtualDisplayMode");
    Class descriptor = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class settings = NSClassFromString(@"CGVirtualDisplaySettings");
    for (NSString *selector in @[@"setName:", @"setQueue:", @"setVendorID:", @"setProductID:",
          @"setSerialNum:", @"setSerialNumber:", @"setMaxPixelsWide:", @"setMaxPixelsHigh:",
          @"setSizeInMillimeters:", @"setRedPrimary:", @"setGreenPrimary:", @"setBluePrimary:", @"setWhitePoint:"]) {
        if (![descriptor instancesRespondToSelector:NSSelectorFromString(selector)]) return NO;
    }
    return [display instancesRespondToSelector:@selector(initWithDescriptor:)] &&
           [display instancesRespondToSelector:@selector(applySettings:)] &&
           [display instancesRespondToSelector:@selector(displayID)] &&
           [mode instancesRespondToSelector:@selector(initWithWidth:height:refreshRate:)] &&
           [settings instancesRespondToSelector:@selector(setModes:)] &&
           [settings instancesRespondToSelector:@selector(setHiDPI:)] &&
           [settings instancesRespondToSelector:@selector(setRotation:)];
}
- (instancetype)initWithWidth:(uint32_t)w height:(uint32_t)h fps:(double)fps {
    if (!(self = [super init]) || ![WFDVirtualDisplay available]) return nil;
    id<WFDDescriptor> d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    d.queue = dispatch_get_main_queue();
    d.name = @"Eric Wi-Fi Display";
    d.vendorID = 0x4552;
    d.productID = 0x5746;
    d.serialNum = d.serialNumber = arc4random_uniform(UINT32_MAX - 1) + 1;
    d.maxPixelsWide = w;
    d.maxPixelsHigh = h;
    d.sizeInMillimeters = CGSizeMake(w * 25.4 / 110, h * 25.4 / 110);
    d.whitePoint = CGPointMake(0.3127, 0.3290);
    d.redPrimary = CGPointMake(0.64, 0.33);
    d.greenPrimary = CGPointMake(0.30, 0.60);
    d.bluePrimary = CGPointMake(0.15, 0.06);
    id<WFDMode> mode = [(id<WFDMode>)[NSClassFromString(@"CGVirtualDisplayMode") alloc]
        initWithWidth:w height:h refreshRate:fps];
    if (!mode) return nil;
    id<WFDSettings> settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
    settings.hiDPI = 0;
    settings.rotation = 0;
    settings.modes = @[mode];
    _panel = [(id<WFDPanel>)[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
    if (!_panel || ![_panel applySettings:settings] || !_panel.displayID) return nil;
    return self;
}
- (CGDirectDisplayID)displayID { return _panel.displayID; }
@end
