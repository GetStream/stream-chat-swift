MAKEFLAGS += --silent

bootstrap:
	./Scripts/bootstrap.sh

generate:
	sourcery --config Sources/StreamChat/.sourcery.yml

# Versions live in Scripts/vendored-dependencies.json, which each update target writes.
vendored_version = $(shell jq -r '.["$(1)"].version' Scripts/vendored-dependencies.json)

update_dependencies:
	echo "👉 Updating SwiftyGif"
	make update_swiftygif version=$(call vendored_version,SwiftyGif)
	echo "👉 Updating DifferenceKit"
	make update_differencekit version=$(call vendored_version,DifferenceKit)

update_swiftygif: check_version_parameter
	./Scripts/updateDependency.sh $(version) Dependencies/SwiftyGif Sources/StreamChatUI/StreamSwiftyGif SwiftyGif
	./Scripts/removePublicDeclarations.sh Sources/StreamChatUI/StreamSwiftyGif

update_differencekit: check_version_parameter
	./Scripts/updateDependency.sh $(version) Dependencies/DifferenceKit Sources/StreamChatUI/StreamDifferenceKit Sources
	./Scripts/removePublicDeclarations.sh Sources/StreamChatUI/StreamDifferenceKit

check_version_parameter:
	@if [ "$(version)" = "" ]; then\
		echo "❌ Missing version parameter"; \
        exit 1;\
    fi
