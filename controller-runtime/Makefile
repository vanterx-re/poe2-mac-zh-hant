# PoE2 一鍵繁中 — controller injection runtime (arm64).
GAME_APP ?= $(HOME)/Library/Application Support/Steam/steamapps/common/Path of Exile 2/PathOfExileClient.app
GAME_EXE := $(GAME_APP)/Contents/MacOS/Path of Exile 2
SDK := $(shell xcrun --show-sdk-path)
GEN := build/gen
ARCH := -arch arm64 -mmacosx-version-min=13.0
CFLAGS := -O2 -g -Wall -Wextra -Werror $(ARCH) -I$(GEN) -Isrc
MIGSRC := $(GEN)/mach_excServer.c $(GEN)/mach_excUser.c
LIB_SRC := src/zhctl_main.m src/zhctl_pads.m src/zhctl_steam_input.c src/zhctl_xdev.c src/zhctl_bundles.c \
	src/zhctl_backend.c src/zhctl_gates.c src/zhctl_haptics.c src/zhctl_options.c src/zhctl_settings.m \
	src/zhctl_triggers.c src/zhctl_stats.c src/zhctl_panel.c src/zhctl_hwbp.c src/zhctl_diag.m
FRAMEWORKS := -framework Foundation -framework AppKit -framework CoreGraphics -framework IOKit

.PHONY: all verify launch sigs clean
all: build/libpoe2zhcontroller.dylib build/verify build/launch.sh

$(MIGSRC) $(GEN)/mach_exc.h: | $(GEN)
	cd $(GEN) && mig -arch arm64 -server mach_excServer.c -user mach_excUser.c -header mach_exc.h \
	    -sheader mach_excServer.h "$(SDK)/usr/include/mach/mach_exc.defs"

build $(GEN):
	mkdir -p $@

build/libpoe2zhcontroller.dylib: $(LIB_SRC) src/poe2zh_sigs.h src/zhctl_resolver.h $(MIGSRC) | build
	clang $(CFLAGS) -fobjc-arc -fvisibility=hidden -dynamiclib \
	    -install_name @rpath/libpoe2zhcontroller.dylib -o $@ $(LIB_SRC) $(MIGSRC) $(FRAMEWORKS)
	codesign -f -s - $@

build/verify: tools/zh_verify.c src/zhctl_resolver.h src/poe2zh_sigs.h | build
	clang -O2 -Wall -Wextra -Werror -I src -o $@ tools/zh_verify.c

build/launch.sh: scripts/launch.c | build
	clang $(CFLAGS) -o $@ scripts/launch.c
	codesign -f -s - $@

sigs:
	python3 tools/zh_gen_sigs.py "$(GAME_EXE)" > src/poe2zh_sigs.h

verify: build/verify
	build/verify "$(GAME_EXE)"
	@echo "—— standalone ——"
	build/verify "$(HOME)/Library/Application Support/Path of Exile 2/Path of Exile 2.app/Contents/MacOS/Path of Exile 2"

clean:
	rm -rf build