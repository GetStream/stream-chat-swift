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
	echo "👉 Updating Splash"
	make update_splash version=$(call vendored_version,Splash)
	echo "👉 Updating MarkdownUI"
	make update_markdownui version=$(call vendored_version,MarkdownUI)
	echo "👉 Updating cmark-gfm"
	make update_cmark version=$(call vendored_version,cmark-gfm)
	echo "👉 Updating NetworkImage"
	make update_networkimage version=$(call vendored_version,NetworkImage)

update_swiftygif: check_version_parameter
	./Scripts/updateDependency.sh $(version) Dependencies/SwiftyGif Sources/StreamChatUI/StreamSwiftyGif SwiftyGif
	./Scripts/removePublicDeclarations.sh Sources/StreamChatUI/StreamSwiftyGif

update_differencekit: check_version_parameter
	./Scripts/updateDependency.sh $(version) Dependencies/DifferenceKit Sources/StreamChatUI/StreamDifferenceKit Sources
	./Scripts/removePublicDeclarations.sh Sources/StreamChatUI/StreamDifferenceKit

# Splash is no longer maintained, and an update drops the local changes listed in AGENTS.md: put them back.
update_splash: check_version_parameter
	./Scripts/updateDependency.sh $(version) Dependencies/Splash Sources/StreamChatAI/StreamSplash Sources/Splash
	./Scripts/removePublicDeclarations.sh Sources/StreamChatAI/StreamSplash

# MarkdownUI's Swift sources go into StreamChatAI. Its cmark-gfm is older than upstream's, so update_cmark takes cmark-gfm
# from github/cmark-gfm instead. StreamChatAI requires iOS 15, above the package's minimum, so its vendored declarations
# get an @available attribute. An update drops the local changes listed in AGENTS.md: put them back.
update_markdownui: check_version_parameter
	./Scripts/updateDependency.sh $(version) Dependencies/MarkdownUI Sources/StreamChatAI/StreamMarkdownUI Sources/MarkdownUI
	./Scripts/removePublicDeclarations.sh Sources/StreamChatAI/StreamMarkdownUI
	./Scripts/prefixCSymbols.sh stream_ Sources/StreamChatAICMark Sources/StreamChatAI/StreamMarkdownUI
	./Scripts/addAvailability.py "iOS 15.0, macOS 12.0, *" Sources/StreamChatAI/StreamMarkdownUI

update_cmark: check_version_parameter
	./Scripts/updateCMark.sh $(version)

update_networkimage: check_version_parameter
	./Scripts/updateDependency.sh $(version) Dependencies/NetworkImage Sources/StreamChatAI/StreamNetworkImage Sources/NetworkImage
	./Scripts/removePublicDeclarations.sh Sources/StreamChatAI/StreamNetworkImage
	./Scripts/addAvailability.py "iOS 15.0, macOS 12.0, *" Sources/StreamChatAI/StreamNetworkImage

check_version_parameter:
	@if [ "$(version)" = "" ]; then\
		echo "❌ Missing version parameter"; \
        exit 1;\
    fi
