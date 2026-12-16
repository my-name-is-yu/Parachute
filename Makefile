APP = Parachute.app
BIN = $(APP)/Contents/MacOS/Parachute
FRAMEWORKS = AppKit CoreGraphics QuartzCore AVFoundation CoreMedia CoreVideo Carbon
OBJECTS = Display.o Preview.o Camera.o Dock.o

all: $(BIN)

ifeq ($(shell uname -m),arm64)
DOCK_ART = $(APP)/Contents/Resources/Dock.rgba16f
$(DOCK_ART): Tools/PackDock.mm DockRaster.hpp DockSky.hpp $(wildcard Assets/*.png) Makefile
	mkdir -p $(dir $@)
	@set -e; tool=$$(mktemp); trap 'rm -f "$$tool"' EXIT; \
	clang++ -std=c++17 -Wall -Wextra -O2 -fobjc-arc -I. $< -framework AppKit -o "$$tool"; \
	"$$tool" "$@"
endif

$(BIN): parachute Info.plist $(wildcard Assets/*) $(DOCK_ART)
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

.PHONY: test-dock
test-dock:
	@set -e; tmp=$$(mktemp -d); trap 'rm -f "$$tmp/check"; rmdir "$$tmp"' EXIT; \
	clang++ -std=c++17 -Wall -Wextra -O1 -fobjc-arc -I. -fsanitize=address,undefined \
	    -fno-sanitize-recover=all Tests/DockRaster.mm -framework CoreGraphics -framework CoreFoundation -o "$$tmp/check"; \
	"$$tmp/check"

.PHONY: test-dock-lifecycle
test-dock-lifecycle: $(BIN)
	@set -e; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	app="$$tmp/DockTest.app"; cp -R $(APP) "$$app"; \
	plutil -replace CFBundleIdentifier -string local.parachute.dock-test "$$app/Contents/Info.plist"; \
	clang++ -std=c++17 -O2 -Wall -Wextra -fobjc-arc -I. Tests/DockLifecycle.mm Dock.o \
	    -framework AppKit -framework QuartzCore -o "$$app/Contents/MacOS/Parachute"; \
	codesign -fs - "$$app"; "$$app/Contents/MacOS/Parachute"
