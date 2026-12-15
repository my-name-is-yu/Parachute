#pragma once
#import <AppKit/AppKit.h>

// The one place that names a camera's state. Menus, previews and the camera-off
// screen all use these words and colours, so the same state never reads two ways.
enum class CameraState { Off, Starting, Live, Reconnecting, NotFound, Failed };

inline NSString *cameraStateTitle(CameraState state) {
    switch (state) {
    case CameraState::Off: return @"Off";
    case CameraState::Starting: return @"Starting…";
    case CameraState::Live: return @"Live";
    case CameraState::Reconnecting: return @"Reconnecting…";
    case CameraState::NotFound: return @"Not Found";
    case CameraState::Failed: return @"Couldn't Start";
    }
    return @"Off";
}

// Red is reserved for live video. Waiting states are orange, everything else gray.
inline NSColor *cameraStateColor(CameraState state) {
    switch (state) {
    case CameraState::Live: return NSColor.systemRedColor;
    case CameraState::Starting:
    case CameraState::Reconnecting:
    case CameraState::Failed: return NSColor.systemOrangeColor;
    default: return NSColor.systemGrayColor;
    }
}
