APP = Parachute.app
BIN = $(APP)/Contents/MacOS/Parachute
LOCAL_APP = $(HOME)/Applications/$(APP)
LOCAL_SIGN_IDENTITY = Parachute Local Development
FRAMEWORKS = AppKit CoreGraphics QuartzCore AVFoundation CoreMedia CoreVideo Carbon ApplicationServices ScreenCaptureKit
OBJECTS = Display.o Preview.o Camera.o VirtualWindows.o

all: $(BIN)

.PHONY: install-local
install-local: $(BIN)
	security find-identity -v -p codesigning | grep -F '"$(LOCAL_SIGN_IDENTITY)"' >/dev/null
	mkdir -p "$(dir $(LOCAL_APP))"
	ditto "$(APP)" "$(LOCAL_APP)"
	codesign --force --sign "$(LOCAL_SIGN_IDENTITY)" "$(LOCAL_APP)"
	codesign --verify --strict "$(LOCAL_APP)"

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
