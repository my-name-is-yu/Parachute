APP := Parachute.app
BIN := $(APP)/Contents/MacOS/Parachute
OBJECTS := Display.o Preview.o Camera.o CameraView.o Toast.o Intro.o
FRAMEWORKS := AppKit AVFoundation Carbon CoreGraphics CoreMedia CoreVideo QuartzCore

CXX := clang++
CXXFLAGS := -std=c++17 -O2 -Wall -Wextra -fobjc-arc -MMD -MP
LDFLAGS := -fobjc-arc $(addprefix -framework ,$(FRAMEWORKS)) -Wl,-sectcreate,__TEXT,__info_plist,Info.plist

.PHONY: all run test clean

all: $(BIN)

$(BIN): parachute Info.plist
	mkdir -p $(dir $@)
	cp Info.plist $(APP)/Contents/
	cp parachute $@
	codesign --force --sign - $(APP)

parachute: $(OBJECTS) Info.plist
	$(CXX) $(OBJECTS) $(LDFLAGS) -o $@

%.o: %.mm Makefile
	$(CXX) $(CXXFLAGS) -c $< -o $@

run: $(BIN)
	open $(APP)

test: $(BIN)
	$(BIN) --self-test

clean:
	rm -rf $(APP) parachute *.o *.d

-include $(OBJECTS:.o=.d)
