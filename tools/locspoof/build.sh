#!/bin/zsh
# build.sh: build locspoof.dylib (arm64) into ../../artifacts/locspoof.dylib, ad hoc signed (OUT=<path> to build elsewhere).
# -not_for_dyld_shared_cache: it interposes (__DATA,__interpose), which the linker refuses for cache-eligible dylibs.
cd ${0:A:h}
out=${OUT:-../../artifacts/locspoof.dylib}
clang -target arm64-apple-ios15.0 -isysroot $(xcrun --sdk macosx --show-sdk-path) -Wno-incompatible-sysroot -nostdlib \
	-dynamiclib -O1 -fno-stack-protector -Wl,-no_warn_inits -Wl,-not_for_dyld_shared_cache \
	-install_name /usr/lib/locspoof.dylib -o $out locspoof.c libSystem.tbd libMobileGestalt.tbd CoreFoundation.tbd IOKit.tbd \
	&& codesign -f -s - $out && echo "built $out"
