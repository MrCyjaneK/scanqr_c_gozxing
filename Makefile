API ?= 22
LIBNAME := libsimple.so
JNI_LIBS := ../../example/android/app/src/main/jniLibs

APPLE_LIB := simple
# Dart opens libsimple.dylib, matching libsimple.so on Android.
APPLE_DYLIB := lib$(APPLE_LIB).dylib
APPLE_OUT := build
APPLE_WORK := $(APPLE_OUT)/_work/$(APPLE_LIB)
APPLE_XCF := $(APPLE_OUT)/$(APPLE_LIB).xcframework
APPLE_MIN_IOS := 15.0
APPLE_MIN_MAC := 13.0

NDK ?= $(ANDROID_NDK)
ifeq ($(NDK),)
  NDK := $(ANDROID_NDK_HOME)
endif
ifeq ($(NDK),)
  NDK := $(ANDROID_HOME)/ndk/$(shell ls "$(ANDROID_HOME)/ndk" 2>/dev/null | tail -1)
endif

LLVM_PREBUILT := $(NDK)/toolchains/llvm/prebuilt
UNAME_S := $(shell uname -s)
UNAME_M := $(shell uname -m)

ifeq ($(UNAME_S),Darwin)
  ifneq ($(wildcard $(LLVM_PREBUILT)/darwin-arm64/bin),)
    HOST_TAG := darwin-arm64
  else
    HOST_TAG := darwin-x86_64
  endif
else ifeq ($(UNAME_M),aarch64)
  ifneq ($(wildcard $(LLVM_PREBUILT)/linux-aarch64/bin),)
    HOST_TAG := linux-aarch64
  else
    HOST_TAG := linux-x86_64
  endif
else
  HOST_TAG := linux-x86_64
endif

CLANG := $(LLVM_PREBUILT)/$(HOST_TAG)/bin
CGO_LDFLAGS_ANDROID := -Wl,-soname,$(LIBNAME) -Wl,-z,max-page-size=16384

ABIS := arm64-v8a armeabi-v7a x86 x86_64

.PHONY: all android apple clean $(addprefix android-,$(ABIS)) apple-build-slice

ifeq ($(UNAME_S),Darwin)
all: android apple
else
all: android
endif

android: $(addprefix android-,$(ABIS))

android-arm64-v8a:
	$(MAKE) abi=arm64-v8a goarch=arm64 clang=aarch64-linux-android$(API)-clang goarm= build-abi

android-armeabi-v7a:
	$(MAKE) abi=armeabi-v7a goarch=arm clang=armv7a-linux-androideabi$(API)-clang goarm=7 build-abi

android-x86:
	$(MAKE) abi=x86 goarch=386 clang=i686-linux-android$(API)-clang goarm= build-abi

android-x86_64:
	$(MAKE) abi=x86_64 goarch=amd64 clang=x86_64-linux-android$(API)-clang goarm= build-abi

.PHONY: build-abi
build-abi:
	@test -n "$(NDK)" && test -d "$(NDK)" || { echo "ANDROID_NDK / ANDROID_NDK_HOME / ANDROID_HOME+ndk not set"; exit 1; }
	@test -x "$(CLANG)/$(clang)" || { echo "missing NDK clang: $(CLANG)/$(clang)"; exit 1; }
	mkdir -p "$(JNI_LIBS)/$(abi)"
	CGO_ENABLED=1 GOOS=android GOARCH=$(goarch) $(if $(goarm),GOARM=$(goarm),) \
		CC="$(CLANG)/$(clang)" \
		CGO_CFLAGS="-fPIC" \
		CGO_LDFLAGS="$(CGO_LDFLAGS_ANDROID)" \
		go build -buildmode=c-shared -o "$(JNI_LIBS)/$(abi)/$(LIBNAME)" .
	rm -f "$(JNI_LIBS)/$(abi)/libsimple.h"

apple:
	@command -v go >/dev/null || { echo "[!] go not found"; exit 1; }
	@command -v xcodebuild >/dev/null || { echo "[!] xcodebuild not found"; exit 1; }
	@command -v lipo >/dev/null || { echo "[!] lipo not found"; exit 1; }
	rm -rf "$(APPLE_WORK)" "$(APPLE_XCF)"
	$(MAKE) apple-build-slice label=ios-arm64 goos=ios goarch=arm64 sdk=iphoneos min_ver=-mios-version-min=$(APPLE_MIN_IOS)
	$(MAKE) apple-build-slice label=iossim-arm64 goos=ios goarch=arm64 sdk=iphonesimulator min_ver=-mios-simulator-version-min=$(APPLE_MIN_IOS)
	$(MAKE) apple-build-slice label=macos-arm64 goos=darwin goarch=arm64 sdk=macosx min_ver=-mmacosx-version-min=$(APPLE_MIN_MAC)
	$(MAKE) apple-build-slice label=macos-amd64 goos=darwin goarch=amd64 sdk=macosx min_ver=-mmacosx-version-min=$(APPLE_MIN_MAC)
	mkdir -p "$(APPLE_WORK)/iossim-fat"
	cp "$(APPLE_WORK)/iossim-arm64/$(APPLE_DYLIB)" "$(APPLE_WORK)/iossim-fat/$(APPLE_DYLIB)"
	mkdir -p "$(APPLE_WORK)/macos-fat"
	lipo -create \
		"$(APPLE_WORK)/macos-arm64/$(APPLE_DYLIB)" \
		"$(APPLE_WORK)/macos-amd64/$(APPLE_DYLIB)" \
		-output "$(APPLE_WORK)/macos-fat/$(APPLE_DYLIB)"
	@header_file="$(APPLE_WORK)/ios-arm64/$(APPLE_LIB).h"; \
	if [ ! -f "$$header_file" ]; then echo "[!] Header not found: $$header_file"; exit 1; fi; \
	echo "[+] Header:    $$header_file"; \
	for slice in ios-arm64 iossim-fat macos-fat; do \
		headers_dir="$(APPLE_WORK)/$$slice/include/$(APPLE_LIB)"; \
		mkdir -p "$$headers_dir"; \
		cp -f "$$header_file" "$$headers_dir/$(APPLE_LIB).h"; \
		printf '%s\n' "module $(APPLE_LIB) {" "    header \"$(APPLE_LIB).h\"" "    export *" "}" > "$$headers_dir/module.modulemap"; \
	done; \
	xcodebuild -create-xcframework \
		-library "$(APPLE_WORK)/ios-arm64/$(APPLE_DYLIB)"  -headers "$(APPLE_WORK)/ios-arm64/include" \
		-library "$(APPLE_WORK)/iossim-fat/$(APPLE_DYLIB)" -headers "$(APPLE_WORK)/iossim-fat/include" \
		-library "$(APPLE_WORK)/macos-fat/$(APPLE_DYLIB)"  -headers "$(APPLE_WORK)/macos-fat/include" \
		-output "$(APPLE_XCF)"
	rm -rf "$(APPLE_OUT)/_work"

apple-build-slice:
	@test -n "$(label)" && test -n "$(goos)" && test -n "$(goarch)" && test -n "$(sdk)" || { echo "apple-build-slice: missing args"; exit 1; }
	@set -e; \
	carch="$(if $(filter amd64,$(goarch)),x86_64,$(goarch))"; \
	slice_dir="$(APPLE_WORK)/$(label)"; \
	mkdir -p "$$slice_dir"; \
	sysroot=$$(xcrun --sdk $(sdk) --show-sdk-path); \
	cc=$$(xcrun --sdk $(sdk) --find clang); \
	CGO_ENABLED=1 GOOS=$(goos) GOARCH=$(goarch) \
		CGO_CFLAGS="-arch $$carch -isysroot $$sysroot $(min_ver)" \
		CGO_LDFLAGS="-arch $$carch -isysroot $$sysroot $(min_ver)" \
		CC="$$cc" \
		go build -buildmode=c-archive -o "$$slice_dir/$(APPLE_LIB).a" .; \
	$$cc -dynamiclib \
		-arch $$carch \
		-isysroot $$sysroot \
		$(min_ver) \
		-I "$$slice_dir" \
		-install_name "@rpath/$(APPLE_DYLIB)" \
		-Wl,-headerpad_max_install_names \
		-Wl,-force_load,"$$slice_dir/$(APPLE_LIB).a" \
		-o "$$slice_dir/$(APPLE_DYLIB)" \
		apple.c \
		-framework CoreFoundation \
		-framework Security; \
	echo "[+]  $$slice_dir/$(APPLE_DYLIB)"

clean:
	rm -rf $(JNI_LIBS) $(APPLE_OUT)
