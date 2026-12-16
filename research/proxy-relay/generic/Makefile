ROOT := ..
APP := $(ROOT)/.work/Parachute Live Relay.app
BIN := $(APP)/Contents/MacOS/RelayLab
LOG := $(ROOT)/.work/generic-real-mac.log

.PHONY: all run windows
all:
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
