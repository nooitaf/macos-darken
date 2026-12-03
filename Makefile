.PHONY: build build-universal package run install test clean

build:
	./scripts/build_app.sh

build-universal:
	./scripts/build_app.sh --universal

package: build-universal
	./scripts/package_release.sh

run: build
	open build/Darken.app

install: build
	rm -rf /Applications/Darken.app
	cp -R build/Darken.app /Applications/Darken.app
	@echo "Installed /Applications/Darken.app"

test:
	@if [ -z "$$DEVELOPER_DIR" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then \
		DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test; \
	else \
		swift test; \
	fi

clean:
	rm -rf .build build dist
