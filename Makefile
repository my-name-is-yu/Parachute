APP = Parachute.app
BIN = $(APP)/Contents/MacOS/Parachute
FRAMEWORKS = AppKit CoreGraphics QuartzCore AVFoundation CoreMedia CoreVideo Carbon
OBJECTS = Display.o Preview.o Camera.o Dock.o

all: $(BIN)

$(BIN): parachute Info.plist $(wildcard Assets/*)
	mkdir -p $(dir $@)
	mkdir -p $(APP)/Contents/Resources
	cp Assets/* $(APP)/Contents/Resources/
	cp Info.plist $(APP)/Contents/
	cp parachute $@
	codesign --force --sign - $(APP)

parachute: $(OBJECTS) Info.plist
	clang++ -fobjc-arc $(OBJECTS) $(addprefix -framework ,$(FRAMEWORKS)) -Wl,-sectcreate,__TEXT,__info_plist,Info.plist -o $@

%.o: %.mm Makefile
	clang++ -std=c++17 -O2 -Wall -Wextra -fobjc-arc -MMD -MP -c $< -o $@

-include $(OBJECTS:.o=.d)
