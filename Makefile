APP = Parachute.app
BIN = $(APP)/Contents/MacOS/Parachute
FRAMEWORKS = AppKit CoreGraphics QuartzCore AVFoundation CoreMedia CoreVideo Carbon ApplicationServices ScreenCaptureKit
OBJECTS = Display.o Preview.o Camera.o VirtualWindows.o

all: $(BIN)

$(BIN): parachute Info.plist
	mkdir -p $(dir $@)
	cp Info.plist $(APP)/Contents/
	cp parachute $@
	codesign --force --sign - $(APP)

parachute: $(OBJECTS) Info.plist
	clang++ -fobjc-arc $(OBJECTS) $(addprefix -framework ,$(FRAMEWORKS)) -Wl,-sectcreate,__TEXT,__info_plist,Info.plist -o $@

%.o: %.mm Makefile
	clang++ -std=c++17 -O2 -Wall -Wextra -fobjc-arc -MMD -MP -c $< -o $@

-include $(OBJECTS:.o=.d)
