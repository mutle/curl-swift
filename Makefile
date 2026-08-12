default: test

test:
	swift test

test-portability:
	sh Scripts/test-android-build.sh

format:
	find . -type f -name "*.swift" -not -path '*/Package.swift' -exec sed -i '' -e '1,/^import/{/^\/\/.*/d;}' -e '/./,$$!d' {} \;
	swift-format --in-place --recursive --configuration ./.swift-format.json ./

.PHONY: format test test-portability
