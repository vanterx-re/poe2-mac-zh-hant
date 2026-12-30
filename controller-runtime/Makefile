# PoE2 一鍵繁中 — 手把執行期（原創實作；完整版由 controller-runtime/src 建置）。
GAME_APP ?= $(HOME)/Library/Application Support/Steam/steamapps/common/Path of Exile 2/PathOfExileClient.app
GAME_EXE := $(GAME_APP)/Contents/MacOS/Path of Exile 2
SDK := $(shell xcrun --show-sdk-path)
ARCH := -arch arm64 -mmacosx-version-min=13.0
CFLAGS := -O2 -Wall -Wextra $(ARCH)

.PHONY: all verify launch clean
all: build/libpoe2zhcontroller.dylib build/verify build/launch.sh

build:
	mkdir -p build

build/libpoe2zhcontroller.dylib: src/stub.c | build
	clang $(CFLAGS) -dynamiclib -install_name @rpath/libpoe2zhcontroller.dylib -o $@ src/stub.c
	codesign -f -s - $@

build/verify: tools/verify_build.c supported-builds.json | build
	clang $(CFLAGS) -o $@ tools/verify_build.c
	codesign -f -s - $@

build/launch.sh: scripts/launch.c | build
	clang $(CFLAGS) -o $@ scripts/launch.c
	codesign -f -s - $@

verify: build/verify
	build/verify "$(GAME_EXE)" supported-builds.json

clean:
	rm -rf build