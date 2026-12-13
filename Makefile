DERIVED := build
SCHEME := FingerCode
APP := $(DERIVED)/Build/Products/Debug/FingerCode.app

.PHONY: project build release dist appcast acknowledgements test lint format run clean claude-check

project:
	xcodegen generate --quiet

build: project
	xcodebuild -project FingerCode.xcodeproj -scheme $(SCHEME) -configuration Debug \
		-derivedDataPath $(DERIVED) -skipPackagePluginValidation -quiet build

# An optimised build, for measurements and for the release bundle.
release: project
	xcodebuild -project FingerCode.xcodeproj -scheme $(SCHEME) -configuration Release \
		-derivedDataPath $(DERIVED) -skipPackagePluginValidation -quiet build

# A signed disk image in dist/. See Tools/dist.sh for SIGN_IDENTITY and NOTARY_PROFILE.
dist:
	Tools/dist.sh

# The update feed for the image `make dist` made, in dist/appcast.xml. See docs/releasing.md.
appcast:
	Tools/appcast.sh

# The licences of linked packages, shown in Help › Acknowledgements. Run after changing a dependency.
acknowledgements:
	Tools/acknowledgements.py

# TEST_ARGS=--no-parallel runs one test at a time, for a machine with few cores.
test:
	swift test --package-path Packages/FingerCodeKit $(TEST_ARGS)

# What the installed Claude Code means for FingerCode, against the fixtures (ADR 0009). No model is used;
# ARGS="--save <folder>" writes its answers as fixtures, ARGS=--summary asks Claude Code for the briefing.
claude-check:
	swift run --package-path Packages/FingerCodeKit claude-code-check $(ARGS)

lint:
	swiftlint lint --quiet --strict
	xcrun swift-format lint --recursive --strict App Packages/FingerCodeKit/Sources Packages/FingerCodeKit/Tests

format:
	xcrun swift-format format --recursive --in-place App Packages/FingerCodeKit/Sources Packages/FingerCodeKit/Tests

run: build
	open $(APP)

clean:
	rm -rf $(DERIVED) FingerCode.xcodeproj Packages/FingerCodeKit/.build
