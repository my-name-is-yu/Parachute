APP = Parachute.app
BIN = $(APP)/Contents/MacOS/Parachute
LOCAL_APP = $(HOME)/Applications/$(APP)
LOCAL_SIGN_IDENTITY = Parachute Local Development
FRAMEWORKS = AppKit CoreGraphics QuartzCore AVFoundation CoreMedia CoreVideo Carbon ApplicationServices ScreenCaptureKit Network
OBJECTS = Display.o Preview.o Camera.o VirtualWindows.o ChromeRelay.o
CHROME_ENGINE = $(APP)/Contents/Resources/ChromeEngine
CHROME_SOURCES = $(wildcard ChromeEngine/*)
CHROME_SHARED = $(addprefix research/ai-workspace/evidence/fixture-debugger/,workspace-main.js workspace-bridge.js workspace-router.js)
CHROME_RESOURCES = $(addprefix $(CHROME_ENGINE)/,$(notdir $(CHROME_SOURCES) $(CHROME_SHARED)))

all: $(BIN)

.PHONY: install-local
install-local: $(BIN)
	security find-identity -v -p codesigning | grep -F '"$(LOCAL_SIGN_IDENTITY)"' >/dev/null
	mkdir -p "$(dir $(LOCAL_APP))"
	ditto "$(APP)" "$(LOCAL_APP)"
	codesign --force --sign "$(LOCAL_SIGN_IDENTITY)" "$(LOCAL_APP)"
	codesign --verify --strict "$(LOCAL_APP)"

$(BIN): parachute Info.plist $(CHROME_RESOURCES)
	mkdir -p $(dir $@)
	cp Info.plist $(APP)/Contents/
	cp parachute $@
	codesign --force --sign - $(APP)

$(addprefix $(CHROME_ENGINE)/,$(notdir $(CHROME_SOURCES))): $(CHROME_ENGINE)/%: ChromeEngine/%
	mkdir -p $(CHROME_ENGINE)
	cp $< $@

$(addprefix $(CHROME_ENGINE)/,$(notdir $(CHROME_SHARED))): $(CHROME_ENGINE)/%: research/ai-workspace/evidence/fixture-debugger/%
	mkdir -p $(CHROME_ENGINE)
	cp $< $@

parachute: $(OBJECTS) Info.plist
	clang++ -fobjc-arc $(OBJECTS) $(addprefix -framework ,$(FRAMEWORKS)) -Wl,-sectcreate,__TEXT,__info_plist,Info.plist -o $@

%.o: %.mm Makefile
	clang++ -std=c++17 -O2 -Wall -Wextra -fobjc-arc -MMD -MP -c $< -o $@

-include $(OBJECTS:.o=.d)
