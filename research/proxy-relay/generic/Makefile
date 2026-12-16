ROOT := ..
APP := $(ROOT)/.work/Parachute Live Relay.app
BIN := $(APP)/Contents/MacOS/RelayLab
APP_TARGET := $(ROOT)/.work/Parachute\ Live\ Relay.app/Contents/MacOS/RelayLab
SOURCES := Info.plist Surface.h Intent.h CDP.h CDPWebSocket.h Probe.h Cursor.h Makefile $(ROOT)/Lab.m $(ROOT)/build.sh \
	$(ROOT)/Info.plist $(ROOT)/Discover.m \
	$(wildcard $(ROOT)/../proxy-window/*.h) \
	$(addprefix $(ROOT)/../proxy-window/,Proxy.m Video.m Workspace.m WorkspaceDisplay.m)
LOG := $(ROOT)/.work/generic-real-mac.log

.PHONY: all run windows hold-display
all: $(APP_TARGET)

hold-display: $(APP_TARGET)
	"$(BIN)" hold-display

$(APP_TARGET): $(SOURCES)
	$(MAKE) -C $(ROOT)
	mkdir -p "$(APP)/Contents/MacOS"
	cp Info.plist "$(APP)/Contents/Info.plist"
	cp "$(ROOT)/.work/Parachute Relay Research.app/Contents/MacOS/RelayLab" "$(BIN)"
	codesign --force --sign - "$(APP)"

run: all
	test -n "$(WID)"
	open -g -n --stdout "$(LOG)" --stderr "$(LOG)" "$(APP)" --args generic "$(WID)" $(FLAGS)

windows: all
	"$(BIN)" windows
