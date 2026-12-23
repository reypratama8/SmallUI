#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

/// Creates a virtual display that lives as long as the returned object.
/// Returns nil if this macOS no longer offers the private CGVirtualDisplay API.
id _Nullable SUCreateVirtualDisplay(uint32_t width, uint32_t height, BOOL hidpi, double hz,
                                    CGSize millimeters, uint32_t vendor,
                                    CGDirectDisplayID *_Nonnull displayID);
