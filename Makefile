APP = Parachute.app
BIN = $(APP)/Contents/MacOS/Parachute
FRAMEWORKS = AppKit CoreGraphics QuartzCore AVFoundation CoreMedia CoreVideo Carbon

all: $(BIN)

$(BIN): parachute Info.plist
	mkdir -p $(dir $@)
	cp Info.plist $(APP)/Contents/
	cp parachute $@
	codesign --force --sign - $(APP)

parachute: main.cpp Cursor.hpp Display.mm Preview.mm Preview.h Layout.hpp Camera.mm Camera.h Info.plist
	clang++ -std=c++17 -O2 -Wall -Wextra -fobjc-arc $(filter %.cpp %.mm,$^) $(addprefix -framework ,$(FRAMEWORKS)) -Wl,-sectcreate,__TEXT,__info_plist,Info.plist -o $@
