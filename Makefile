# `make release` reads the signing identity and notary profile from
# release-identity.json:
# {
#   "signingIdentity": "Developer ID Application: ...",
#   "notaryProfile": "..."
# }

CONTAINER := container

.PHONY: install test format release image image-swift container-system

install:
	swift build --package-path MoatCLI -c release

test:
	swift test --package-path MoatKit
	swift test --package-path MoatCLI
	swift test --package-path MoatRelease
	xcodebuild build -project MoatGUI/MoatGUI.xcodeproj -scheme MoatGUI \
		-destination platform=macOS -skipPackagePluginValidation

format:
	swiftformat .

# Set VERBOSE (e.g., `make release VERBOSE=1`) to show each step's output.
VERBOSE :=

# Extra moat-release flags go in ARGS, e.g. `make release ARGS=--dry-run`.
# Build and run separately, not with `swift run` because `swiftly` may set env
# vars that mess with xcodebuild.
release:
	@swift build $(if $(VERBOSE),,--quiet) --package-path MoatRelease
	@$$(swift build --package-path MoatRelease --show-bin-path)/moat-release \
		$(if $(VERBOSE),--verbose) $(ARGS)

# Image builds skip the cache, so they always get the latest Claude Code.
image: container-system
	$(CONTAINER) build --no-cache -t moat:base -f images/moat-base.Containerfile images

image-swift: image
	$(CONTAINER) build --no-cache -t moat:swift -f images/moat-swift.Containerfile images

# Starts container's system if it isn't running. First start prompts to
# download a kernel.
container-system:
	@$(CONTAINER) system status >/dev/null 2>&1 || $(CONTAINER) system start
