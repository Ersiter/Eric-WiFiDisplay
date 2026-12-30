#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN
@interface WFDVirtualDisplay : NSObject
+ (BOOL)available;
- (nullable instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height fps:(double)fps;
@property(readonly) CGDirectDisplayID displayID;
@end
NS_ASSUME_NONNULL_END
