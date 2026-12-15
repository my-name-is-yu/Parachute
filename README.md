# Parachute

Parachute is a macOS menu bar app that puts your Mac camera and your iPhone (through Continuity Camera) on two separate virtual displays. Either camera can then be shared like any other screen, and a small floating preview shows what is on each display.

## Requirements

- macOS 14 or later
- Xcode Command Line Tools (`xcode-select --install`)
- An iPhone set up for Continuity Camera, if you want to use it

## Build and run

```sh
make run
```

This builds `Parachute.app` in the repository folder, signs it for local use, and opens it. The app has no Dock icon; it lives in the menu bar.

## Usage

On launch, Parachute adds two 1280 × 720 displays named "Parachute Mac" and "Parachute iPhone". Both cameras start off and both previews start hidden. On first launch, a short panel explains the cursor guard and asks for camera access. Reopen it with **Show Intro Again**, or by opening Parachute again from Finder.

### Cameras

Open the menu bar item and choose **Mac** or **iPhone** to pick a camera. **Start Both Cameras** starts each camera when there is exactly one candidate for it. **Stop Camera** in a submenu, or **Stop Both Cameras**, clears the video on that display. **Control-Option-Command-P** stops both cameras from any app; it never starts one. If the iPhone is not listed, make sure Continuity Camera is available and open the menu again.

If a camera stops on its own, a warning mark appears in the menu bar for a few seconds, and the preview and the submenu say why. The virtual display only shows that the camera is off, because people in your meeting see it. A disconnected camera restarts when it comes back; **Stop Camera** cancels the wait. If camera access is denied, use **Open System Settings** in the submenu or the preview.

### Previews

**Show Both Previews** and **Hide Both Previews** change both previews at once; each submenu also has its own controls. Drag a preview to move it and drag a corner to resize it. Hover over a preview to show its controls: collapse it to a small icon, or hide it. Click the icon to restore the preview. Positions are kept until the app quits.

Previews and short notes such as toasts are left out of screen sharing and screenshots. Turn this off with **Hide Previews from Screen Sharing**. This is best effort: some apps that capture through ScreenCaptureKit on macOS 15 or later may still show them, so check with the app you share from before relying on it.

Hiding a preview does not stop the camera. The virtual display keeps showing video, so anyone you are sharing it with can still see it. Stop the camera to stop the video.

### Cursor

The virtual displays are placed so that they do not touch any real display. If the cursor still ends up on one, Parachute moves it back to where it was and shows "Camera display — moved back" there for a moment. Press **Control-Option-Command-R** at any time to move the cursor to the center of the built-in display.

### Quit

**Quit Parachute** stops both cameras and removes the virtual displays.

## Privacy

Parachute has no network code. Camera frames are drawn only on its two virtual displays and its previews; whether anyone else sees them depends on what you choose to share in your meeting app.

## Development

The app is written in Objective-C++ (C++17) against AppKit, AVFoundation and CoreGraphics, and is built with a plain Makefile.

Run the self-test after quitting the app:

```sh
make test
```

It creates the virtual displays, lists camera candidates, renders a synthetic frame, and exercises the preview controls. It does not start a real camera. The same check runs on every push in GitHub Actions.

### Known limitations

- Virtual displays are created with `CGVirtualDisplay`, a private CoreGraphics API. A macOS update may break it.
- The displays still appear in System Settings > Displays.
