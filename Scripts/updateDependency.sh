#!/usr/bin/env bash
#
# Usage: ./updateDependency.sh 5.4.2 Dependencies/SwiftyGif Sources/StreamChatUI/StreamSwiftyGif SwiftyGif
#
# This script gets the source code of a dependency of a given library, and copies it to our codebase

ensure_clean_git () {
	if !(git diff-index --quiet HEAD)
	then
		echo "→ Seems like git is not clean in $dependency_directory. Please make sure it is clean, and run it again"
		exit 1
	fi
}

args=("$@")
version=$1
dependency_directory=$2
output_directory=$3
sources_directory=$4

dependency_url=""

if [[ $dependency_directory == *"SwiftyGif"* ]]; then
	dependency_url="git@github.com:alexiscreuzot/SwiftyGif.git"
elif [[ $dependency_directory == *"DifferenceKit"* ]]; then
	dependency_url="git@github.com:ra1028/DifferenceKit.git"
elif [[ $dependency_directory == *"Splash"* ]]; then
	dependency_url="git@github.com:JohnSundell/Splash.git"
elif [[ $dependency_directory == *"MarkdownUI"* ]]; then
	dependency_url="git@github.com:gonzalezreal/swift-markdown-ui.git"
elif [[ $dependency_directory == *"NetworkImage"* ]]; then
	dependency_url="git@github.com:gonzalezreal/NetworkImage.git"
else
	echo "→ Unknown dependency at $dependency_directory"
	exit 1
fi

if ! [[ -d "$dependency_directory" ]]; then
    echo "→ $dependency_directory does not exist in your filesystem. Cloning the repo"
    git clone $dependency_url $dependency_directory || exit 1
fi

current_directory=$(pwd)

cd "$dependency_directory" || exit 1

ensure_clean_git

git fetch --tags
git checkout "$version" || exit 1

ensure_clean_git

cd "$current_directory"

echo "→ Copying source files"
rm -rf $output_directory
mkdir $output_directory
cp -r "$dependency_directory/$sources_directory/." $output_directory || exit 1


# A C library needs its headers
if [[ $output_directory != *"CMark"* ]]; then
	for f in `find $output_directory -type f \( -iname \*.h -o -iname \*.plist \)`
	do
		echo "→ Removing $f"
		rm $f
	done
fi

for f in `find $output_directory \( -name \*.docc -o -name Deprecations.swift \)`
do
	echo "→ Removing $f"
	rm -rf $f
done

rm -rf $dependency_directory

if [[ $dependency_directory == *"DifferenceKit"* ]]; then
    # We currently use customized UIKit extensions in Utils/DifferenceKit+Stream.swift
    rm $output_directory/Extensions/UIKitExtension.swift
fi

if [[ $output_directory == *"CMark"* ]]; then
    # Swift imports the C library through this module, named after its target
    module_name=$(basename $output_directory)
    printf "module $module_name {\n    umbrella header \"cmark_gfm.h\"\n    export *\n}\n" > $output_directory/include/module.modulemap
fi

./Scripts/setVendoredVersion.sh "$(basename "$dependency_directory")" "$version"
