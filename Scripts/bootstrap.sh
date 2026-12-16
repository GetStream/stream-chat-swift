#!/usr/bin/env bash
# shellcheck source=/dev/null
# Usage: ./bootstrap.sh
# This script will:
#   - install SwiftLint, SwiftFormat, SwiftGen
#   - link git hooks
#   - install allure dependencies if `INSTALL_ALLURE` environment variable is provided
#   - install sonar-scanner if `INSTALL_SONAR` environment variable is provided
# If you get `zsh: permission denied: ./bootstrap.sh` error, please run `chmod +x bootstrap.sh` first

function puts {
  echo
  echo -e "👉 ${1}"
}

# Set bash to Strict Mode (http://redsymbol.net/articles/unofficial-bash-strict-mode/)
set -Eeuo pipefail

trap "echo ; echo ❌ The Bootstrap script failed to finish without error. See the log above to debug. ; echo" ERR

source ./Githubfile

# Usage: reuse_version <name> <version> <version command...>
reuse_version() {
  local name=$1 version=$2 output pattern
  shift 2
  [[ ${RUNNER_ENVIRONMENT:-} == self-hosted ]] || return 1
  output=$("$@" 2>/dev/null) || return 1
  pattern=${version//./\\.}
  grep -Eq "(^|[^[:alnum:].+-])v?${pattern}([^[:alnum:].+-]|$)" <<< "$output" || return 1
  puts "Reuse $name v$version"
}

# These tools do not expose a version command. Match their pinned binaries.
reuse_binary() {
  local name=$1 checksum=$2 binary
  [[ ${RUNNER_ENVIRONMENT:-} == self-hosted ]] || return 1
  binary=$(command -v "$name") || return 1
  [[ $(shasum -a 256 "$binary" | awk '{print $1}') == "$checksum" ]] || return 1
  puts "Reuse $name"
}

if [ "${GITHUB_ACTIONS:-}" != "true" ]; then
  puts "Set up git hooks"
  bundle install
  bundle exec lefthook install
fi

OS="$(uname -s)"

if [[ ${GITHUB_ACTIONS:-} == true && $OS != Linux ]] && ! command -v xcbeautify >/dev/null; then
  puts "Install xcbeautify v${XCBEAUTIFY_VERSION} for Xcode test output"
  DOWNLOAD_URL="https://github.com/cpisciotta/xcbeautify/releases/download/${XCBEAUTIFY_VERSION}/xcbeautify-${XCBEAUTIFY_VERSION}-universal-apple-macosx.zip"
  DOWNLOAD_PATH="/tmp/xcbeautify-${XCBEAUTIFY_VERSION}.zip"
  wget "$DOWNLOAD_URL" -O "$DOWNLOAD_PATH"
  shasum -a 256 -c - <<< "$XCBEAUTIFY_SHA256  $DOWNLOAD_PATH"
  unzip -o "$DOWNLOAD_PATH" -d "/tmp/xcbeautify-${XCBEAUTIFY_VERSION}"
  sudo install -m 755 "/tmp/xcbeautify-${XCBEAUTIFY_VERSION}/release/xcbeautify" /usr/local/bin/xcbeautify
  xcbeautify --version
fi

# Linux runners only lint the code. SwiftGen and Sourcery have no Linux build.
if [[ $OS == Linux && ${SKIP_SWIFT_BOOTSTRAP:-} != true ]]; then
  puts "Install SwiftLint v${SWIFT_LINT_VERSION}"
  DOWNLOAD_URL="https://github.com/realm/SwiftLint/releases/download/${SWIFT_LINT_VERSION}/swiftlint_linux_amd64.zip"
  DOWNLOAD_PATH="/tmp/swiftlint-${SWIFT_LINT_VERSION}.zip"
  wget "$DOWNLOAD_URL" -O "$DOWNLOAD_PATH"
  shasum -a 256 -c - <<< "$SWIFT_LINT_LINUX_SHA256  $DOWNLOAD_PATH"
  unzip -o "$DOWNLOAD_PATH" -d "/tmp/swiftlint-${SWIFT_LINT_VERSION}"
  # The dynamic binary needs libxml2.so.2, which Ubuntu 26.04 lacks.
  sudo install -m 755 "/tmp/swiftlint-${SWIFT_LINT_VERSION}/swiftlint-static" /usr/local/bin/swiftlint
  swiftlint version

  puts "Install SwiftFormat v${SWIFT_FORMAT_VERSION}"
  DOWNLOAD_URL="https://github.com/nicklockwood/SwiftFormat/releases/download/${SWIFT_FORMAT_VERSION}/swiftformat_linux.zip"
  DOWNLOAD_PATH="/tmp/swiftformat-${SWIFT_FORMAT_VERSION}.zip"
  wget "$DOWNLOAD_URL" -O "$DOWNLOAD_PATH"
  shasum -a 256 -c - <<< "$SWIFT_FORMAT_LINUX_SHA256  $DOWNLOAD_PATH"
  unzip -o "$DOWNLOAD_PATH" -d "/tmp/swiftformat-${SWIFT_FORMAT_VERSION}"
  sudo install -m 755 "/tmp/swiftformat-${SWIFT_FORMAT_VERSION}/swiftformat_linux" /usr/local/bin/swiftformat
  swiftformat --version
fi

if [[ $OS != Linux && ${SKIP_SWIFT_BOOTSTRAP:-} != true ]]; then
  if ! reuse_version swiftlint "$SWIFT_LINT_VERSION" swiftlint version; then
    puts "Install SwiftLint v${SWIFT_LINT_VERSION}"
    DOWNLOAD_URL="https://github.com/realm/SwiftLint/releases/download/${SWIFT_LINT_VERSION}/SwiftLint.pkg"
    DOWNLOAD_PATH="/tmp/SwiftLint-${SWIFT_LINT_VERSION}.pkg"
    wget "$DOWNLOAD_URL" -O "$DOWNLOAD_PATH"
    shasum -a 256 -c - <<< "$SWIFT_LINT_SHA256  $DOWNLOAD_PATH"
    sudo installer -pkg "$DOWNLOAD_PATH" -target /
    swiftlint version
  fi

  if ! reuse_version swiftformat "$SWIFT_FORMAT_VERSION" swiftformat --version; then
    puts "Install SwiftFormat v${SWIFT_FORMAT_VERSION}"
    DOWNLOAD_URL="https://github.com/nicklockwood/SwiftFormat/releases/download/${SWIFT_FORMAT_VERSION}/swiftformat.zip"
    DOWNLOAD_PATH="/tmp/swiftformat-${SWIFT_FORMAT_VERSION}.zip"
    BIN_PATH="/usr/local/bin/swiftformat"
    if brew list --formula swiftformat >/dev/null 2>&1; then
      brew uninstall swiftformat
    fi
    wget "$DOWNLOAD_URL" -O "$DOWNLOAD_PATH"
    shasum -a 256 -c - <<< "$SWIFT_FORMAT_SHA256  $DOWNLOAD_PATH"
    unzip -o "$DOWNLOAD_PATH" -d "/tmp/swiftformat-${SWIFT_FORMAT_VERSION}"
    sudo mv "/tmp/swiftformat-${SWIFT_FORMAT_VERSION}/swiftformat" "$BIN_PATH"
    sudo chmod +x "$BIN_PATH"
    swiftformat --version
  fi

  if ! reuse_version swiftgen "$SWIFT_GEN_VERSION" swiftgen --version; then
    puts "Install SwiftGen v${SWIFT_GEN_VERSION}"
    DOWNLOAD_URL="https://github.com/SwiftGen/SwiftGen/releases/download/${SWIFT_GEN_VERSION}/swiftgen-${SWIFT_GEN_VERSION}.zip"
    DOWNLOAD_PATH="/tmp/swiftgen-${SWIFT_GEN_VERSION}.zip"
    INSTALL_DIR="/usr/local/lib/swiftgen"
    BIN_PATH="/usr/local/bin/swiftgen"
    wget "$DOWNLOAD_URL" -O "$DOWNLOAD_PATH"
    shasum -a 256 -c - <<< "$SWIFT_GEN_SHA256  $DOWNLOAD_PATH"
    sudo rm -rf "$INSTALL_DIR"
    sudo install -d -m 755 /usr/local/lib "$INSTALL_DIR"
    sudo unzip -o "$DOWNLOAD_PATH" -d "$INSTALL_DIR"
    sudo chmod -R a+rX "$INSTALL_DIR"
    sudo rm -f "$BIN_PATH"
    sudo ln -s "$INSTALL_DIR/bin/swiftgen" "$BIN_PATH"
    swiftgen --version
  fi

  if ! reuse_version sourcery "$SOURCERY_VERSION" sourcery --version; then
    puts "Install Sourcery v${SOURCERY_VERSION}"
    DOWNLOAD_URL="https://github.com/krzysztofzablocki/Sourcery/releases/download/${SOURCERY_VERSION}/sourcery-${SOURCERY_VERSION}.zip"
    DOWNLOAD_PATH="/tmp/sourcery-${SOURCERY_VERSION}.zip"
    INSTALL_DIR="/usr/local/lib/sourcery"
    BIN_PATH="/usr/local/bin/sourcery"
    wget "$DOWNLOAD_URL" -O "$DOWNLOAD_PATH"
    shasum -a 256 -c - <<< "$SOURCERY_SHA256  $DOWNLOAD_PATH"
    sudo rm -rf "$INSTALL_DIR"
    sudo install -d -m 755 /usr/local/lib "$INSTALL_DIR"
    sudo unzip -o "$DOWNLOAD_PATH" -d "$INSTALL_DIR"
    sudo chmod -R a+rX "$INSTALL_DIR"
    sudo rm -f "$BIN_PATH"
    sudo ln -s "$INSTALL_DIR/bin/sourcery" "$BIN_PATH"
    sourcery --version
  fi
fi

if [[ ${INSTALL_SONAR-default} == true ]]; then
  if reuse_version sonar-scanner "$SONAR_VERSION" ./fastlane/sonar/bin/sonar-scanner --version; then
    :
  elif reuse_version sonar-scanner "$SONAR_VERSION" sonar-scanner --version; then
    sonar_home=$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve().parent.parent)' "$(command -v sonar-scanner)")
    rm -rf fastlane/sonar
    ln -sfn "$sonar_home" fastlane/sonar
  else
    puts "Install sonar scanner v${SONAR_VERSION}"
    SONAR_PLATFORM="macosx-x64"
    SONAR_CHECKSUM="$SONAR_SHA256"
    if [[ $OS == Linux ]]; then SONAR_PLATFORM="linux-x64"; SONAR_CHECKSUM="$SONAR_LINUX_SHA256"; fi
    DOWNLOAD_URL="https://binaries.sonarsource.com/Distribution/sonar-scanner-cli/sonar-scanner-cli-${SONAR_VERSION}-${SONAR_PLATFORM}.zip"
    wget "${DOWNLOAD_URL}" -O ./fastlane/sonar.zip
    shasum -a 256 -c - <<< "$SONAR_CHECKSUM  ./fastlane/sonar.zip"
    cd fastlane
    unzip sonar.zip
    rm sonar.zip
    cd ..
    rm -rf fastlane/sonar
    mv "fastlane/sonar-scanner-${SONAR_VERSION}-${SONAR_PLATFORM}" fastlane/sonar
    chmod +x ./fastlane/sonar/bin/sonar-scanner
  fi
fi

puts "Adding DemoApp-StreamDevelopers.xcscheme to the Xcode project"
cp Scripts/DemoApp-StreamDevelopers.xcscheme StreamChat.xcodeproj/xcshareddata/xcschemes/DemoApp-StreamDevelopers.xcscheme

if [[ ${INSTALL_ALLURE-default} == true ]]; then
  if reuse_version allurectl "$ALLURECTL_VERSION" allurectl --version; then
    ln -sf "$(command -v allurectl)" ./fastlane/allurectl
  else
    puts "Install allurectl v${ALLURECTL_VERSION}"
    DOWNLOAD_URL="https://github.com/allure-framework/allurectl/releases/download/${ALLURECTL_VERSION}/allurectl_darwin_amd64"
    wget "${DOWNLOAD_URL}" -O ./fastlane/allurectl
    shasum -a 256 -c - <<< "$ALLURECTL_SHA256  ./fastlane/allurectl"
    chmod +x ./fastlane/allurectl
  fi

  if reuse_binary xcresults "$XCRESULTS_SHA256"; then
    ln -sf "$(command -v xcresults)" ./fastlane/xcresults
  else
    puts "Install xcresults v${XCRESULTS_VERSION}"
    DOWNLOAD_URL="https://github.com/eroshenkoam/xcresults/releases/download/${XCRESULTS_VERSION}/xcresults"
    wget "${DOWNLOAD_URL}" -O ./fastlane/xcresults
    shasum -a 256 -c - <<< "$XCRESULTS_SHA256  ./fastlane/xcresults"
    chmod +x ./fastlane/xcresults
  fi
fi

if [[ ${INSTALL_YEETD-default} == true ]]; then
  if ! command -v yeetd >/dev/null || ! reuse_version yeetd "$YEETD_VERSION" pkgutil --pkg-info dev.biscuit.yeetd; then
    PACKAGE="yeetd-normal.pkg"
    puts "Install yeetd v${YEETD_VERSION}"
    wget "https://github.com/biscuitehh/yeetd/releases/download/${YEETD_VERSION}/${PACKAGE}" -O "${PACKAGE}"
    shasum -a 256 -c - <<< "$YEETD_SHA256  ${PACKAGE}"
    sudo installer -pkg ${PACKAGE} -target /
  fi
  if ! pgrep -x yeetd >/dev/null; then
    puts "Running yeetd daemon"
    yeetd &
  fi
fi

if [[ ${INSTALL_GCLOUD-default} == true ]]; then
  if ! reuse_version gcloud "$GCLOUD_VERSION" gcloud --version; then
    puts "Install gcloud v${GCLOUD_VERSION}"
    # The Apple silicon build: every runner that needs gcloud is arm64.
    DOWNLOAD_URL="https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-${GCLOUD_VERSION}-darwin-arm.tar.gz"
    wget "$DOWNLOAD_URL" -O ./fastlane/gcloud.tar.gz
    shasum -a 256 -c - <<< "$GCLOUD_SHA256  ./fastlane/gcloud.tar.gz"
    rm -rf ./fastlane/google-cloud-sdk
    tar -xzf ./fastlane/gcloud.tar.gz -C ./fastlane
    rm ./fastlane/gcloud.tar.gz
    export PATH="$PWD/fastlane/google-cloud-sdk/bin:$PATH"
    if [[ -n ${GITHUB_PATH:-} ]]; then
      echo "$PWD/fastlane/google-cloud-sdk/bin" >> "$GITHUB_PATH"
    fi
    gcloud --version
  fi

  # Editor access required: https://console.cloud.google.com/iam-admin/iam
  printf "%s" "$GOOGLE_APPLICATION_CREDENTIALS" > ./fastlane/gcloud-service-account-key.json
  gcloud auth activate-service-account --key-file="./fastlane/gcloud-service-account-key.json"
  gcloud config set project stream-chat-swift
  gcloud services enable toolresults.googleapis.com
fi

if [[ ${INSTALL_IPSW-default} == true ]] && ! reuse_version ipsw "$IPSW_VERSION" ipsw version; then
  puts "Install ipsw v${IPSW_VERSION}"
  FILE="ipsw_${IPSW_VERSION}_macOS_universal.tar.gz"
  wget "https://github.com/blacktop/ipsw/releases/download/v${IPSW_VERSION}/${FILE}" -O "${FILE}"
  shasum -a 256 -c - <<< "$IPSW_SHA256  ${FILE}"
  tar -xzf "$FILE"
  chmod +x ipsw
  sudo mv ipsw /usr/local/bin/
fi

if [[ $OS == Linux ]]; then
  INTERFACE_ANALYZER_ASSET="interface-analyser-linux"
  INTERFACE_ANALYZER_CHECKSUM="$INTERFACE_ANALYZER_LINUX_SHA256"
else
  INTERFACE_ANALYZER_ASSET="interface-analyser"
  INTERFACE_ANALYZER_CHECKSUM="$INTERFACE_ANALYZER_SHA256"
fi

if [[ ${INSTALL_INTERFACE_ANALYZER-default} == true ]] && ! reuse_binary interface-analyser "$INTERFACE_ANALYZER_CHECKSUM"; then
  puts "Install interface-analyser v${INTERFACE_ANALYZER_VERSION}"
  FILE="interface-analyser"
  wget "https://github.com/GetStream/stream-module-interface-analyser/releases/download/v${INTERFACE_ANALYZER_VERSION}/${INTERFACE_ANALYZER_ASSET}" -O "${FILE}"
  shasum -a 256 -c - <<< "$INTERFACE_ANALYZER_CHECKSUM  ${FILE}"
  chmod +x ${FILE}
  sudo mv ${FILE} /usr/local/bin/
fi
