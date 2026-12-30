# Run on macOS with the Apple Command Line Tools installed.
APP ?= app
$(APP): program.s ui_macos_arm64.s ui_macos.m
	xcrun --sdk macosx clang -arch arm64 -mmacosx-version-min=12.0 -O2 -fobjc-arc -fblocks \
		-framework AppKit -framework Metal -framework QuartzCore -framework CoreText \
		program.s ui_macos_arm64.s ui_macos.m -o "$@"
