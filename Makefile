APP_NAME=Parakeet Studio
APP_DIR=.build/$(APP_NAME).app

.PHONY: app build package run clean
app: build
	$(MAKE) package

build:
	@test "$$(uname -m)" = "arm64" || (echo "Parakeet Studio requires an Apple silicon Mac." && exit 1)
	swift build -c release --arch arm64

package:
	mkdir -p "$(APP_DIR)/Contents/MacOS"
	cp .build/release/ParakeetStudio "$(APP_DIR)/Contents/MacOS/ParakeetStudio"
	cp Info.plist "$(APP_DIR)/Contents/Info.plist"
	codesign --force --sign - "$(APP_DIR)"
	@echo "Built $(APP_DIR)"

run: app
	open "$(APP_DIR)"

clean:
	swift package clean
