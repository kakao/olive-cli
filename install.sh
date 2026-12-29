#!/bin/bash
set -e

# functions
print_highlighted() {
    color=$1
    message=$2

    echo ""
    if [ -t 1 ]; then
        printf '\033[1;%sm%s\033[0m\n' "$color" "$message"
    else
        echo "$message"
    fi
}

install_package_if_absent() {
    package=$1

    # Check if the package is installed
    if ! command -v "$package" >/dev/null 2>&1; then
      print_highlighted 33 "$package is not installed."

      # Determine OS
      if [[ "$OSTYPE" == "linux-gnu"* ]]; then
        # Linux
        echo "Install $package, and run this script again."
        exit 1
      elif [[ "$OSTYPE" == "darwin"* ]]; then
        # Mac OSX
        if ! command -v brew >/dev/null 2>&1; then
          echo "Homebrew is not installed either. Install $package, and run this script again."
          exit 1
        fi
        brew install "$package"
      else
        # Unknown.
        echo "Your OS is not supported for this script."
        exit 1
      fi
    fi
}

mkdir_if_absent() {
    directory=$1

    # If the directory doesn't exist, create it
    if [ ! -d "$directory" ]; then
        echo "Directory doesn't exist: $directory"
        echo "Creating directory: $directory"
        mkdir -p "$directory"
    fi
}

exit_if_not_writable() {
    not_writable=()
    for path in "$@"; do
        if [ -d "$path" ] && [ ! -w "$path" ]; then
            not_writable+=("$path")
        fi
    done

    if [ ${#not_writable[@]} -gt 0 ]; then
        print_highlighted 33 "olive-cli was not installed, because some directories are not writable."
        echo "Run these commands, and run this script again:"
        for path in "${not_writable[@]}"; do
            echo "  sudo chown -R \"$(id -un)\" \"$path\""
        done
        exit 1
    fi
}

verify_sha256() {
    file=$1
    expected=$2

    if command -v sha256sum >/dev/null 2>&1; then
        actual=$(sha256sum "$file" | cut -d ' ' -f 1)
    else
        # Mac OSX
        actual=$(shasum -a 256 "$file" | cut -d ' ' -f 1)
    fi

    if [ "$actual" != "$expected" ]; then
        print_highlighted 33 "SHA-256 mismatch: $file (expected: $expected, actual: $actual)"
        exit 1
    fi
}

get_latest_release() {
    OLIVE_CLI_LATEST_RELEASE=$(curl -sS -D "$TEMP_DIR/headers" "https://api.github.com/repos/kakao/olive-cli/releases/latest")
    # 에러 메시지 감지
    if echo "$OLIVE_CLI_LATEST_RELEASE" | jq -e 'has("message")' > /dev/null; then
      ERR_MSG=$(echo "$OLIVE_CLI_LATEST_RELEASE" | jq -r '.message')
      RATE_LIMIT_RESET=$(grep -i '^x-ratelimit-reset:' "$TEMP_DIR/headers" | tr -dc '0-9')
      if [[ "$ERR_MSG" == *"rate limit exceeded"* ]] && [ -n "$RATE_LIMIT_RESET" ]; then
        # GNU date or Mac OSX date
        RETRY_TIME=$(date -d "@$RATE_LIMIT_RESET" "+%H:%M:%S %Z" 2>/dev/null || date -r "$RATE_LIMIT_RESET" "+%H:%M:%S %Z")
        print_highlighted 33 "olive-cli was not installed, because the GitHub API rate limit for your IP address was exceeded."
        echo "Run this script again after $RETRY_TIME."
      else
        echo "GitHub API error: $ERR_MSG"
      fi
      exit 1
    fi
}

install_ort() {
    ORT_VERSION=$1
    ORT_SHA256=$2
    ORT_RELEASE_URL="https://github.com/oss-review-toolkit/ort/releases/download/$ORT_VERSION/ort-$ORT_VERSION.tgz"
    CLI_PACKAGES_PATH="$HOME/.olive/packages"
    ORT_PATH="$CLI_PACKAGES_PATH/ort"

    echo "You need ort(https://github.com/oss-review-toolkit/ort) to use olive-cli."

    # Check if the package is already installed in global path.
    ORT_COMMAND="ort"
    if command -v $ORT_COMMAND >/dev/null 2>&1; then
        echo "ort is already installed in global path."
        echo "Although the ort is already installed in global path, olive-cli uses the ort in the $ORT_PATH."
    fi

    # Check if the package is already installed in $HOME/.olive/packages/ort.
    if [ -d "$ORT_PATH" ]; then
        echo "ort is already installed in $ORT_PATH."
        read -p "Do you want to replace the ort with v$ORT_VERSION? (y/n) " -r
    if [[ ! $REPLY =~ ^[Yy]$ ]]
        then
          # Remove the downloaded file
          echo "Installation canceled..."
          exit 0
        fi
    # If the package is not installed, ask if the user wants to install it.
    else
        read -p "Do you want to download the ort v$ORT_VERSION to the $ORT_PATH? (y/n) " -r
            if [[ ! $REPLY =~ ^[Yy]$ ]]
            then
                # Remove the downloaded file
                echo "Installation canceled..."
                exit 0
            fi
    fi

    # If $HOME/.olive/packages directory doesn't exist, create it
    mkdir_if_absent "$CLI_PACKAGES_PATH"

    # Download the program using curl
    echo "Downloading ort v$ORT_VERSION from: $ORT_RELEASE_URL..."
    curl -fL "$ORT_RELEASE_URL" -o "$TEMP_DIR/ort.tar.gz"
    verify_sha256 "$TEMP_DIR/ort.tar.gz" "$ORT_SHA256"

    echo "Extract file: $TEMP_DIR/ort.tar.gz"
    tar --no-same-owner -zxf "$TEMP_DIR/ort.tar.gz" -C "$TEMP_DIR"

    # The ort installed by the previous version of this script is owned by root and can only be renamed
    if [ -w "$ORT_PATH" ]; then
        rm -rf "$ORT_PATH"
    elif [ -d "$ORT_PATH" ]; then
        mv "$ORT_PATH" "$ORT_PATH.old.$(date +%Y%m%d%H%M%S)"
    fi
    mv "$TEMP_DIR/ort-$ORT_VERSION" "$ORT_PATH"

    # Set the ort as executable
    chmod +x "$ORT_PATH/bin/ort"

    echo "ort v$ORT_VERSION is installed in $ORT_PATH."
}

install_latest_olive_cli() {
    # if olive-cli already exists, ask if the user wants to replace it
    if [ -f "$OLIVE_CLI_BIN_PATH/olive-cli" ]; then
        read -p "The olive-cli exists. Would you like to replace? (y/n) " -r
        if [[ ! $REPLY =~ ^[Yy]$ ]]
        then
          # Remove the downloaded file
          echo "Installation canceled..."
          exit 0
        fi
    fi

    if [[ "$OSTYPE" == "linux-gnu"* ]]; then
      # Linux
      OLIVE_CLI_ASSET=$(echo "$OLIVE_CLI_LATEST_RELEASE" | jq '.assets[] | select(.name | contains("Linux"))')
    elif [[ "$OSTYPE" == "darwin"* ]]; then
      # Mac OSX
      case "$(uname -m)" in
        arm64) ARCH="ARM64" ;;
        x86_64) ARCH="X64" ;;
      esac
      OLIVE_CLI_ASSET=$(echo "$OLIVE_CLI_LATEST_RELEASE" | jq --arg arch "$ARCH" '.assets[] | select(.name | contains("macOS") and contains($arch))')
    else
      echo "Your OS is not supported for this script."
      exit 1
    fi

    OLIVE_CLI_ARCHIVE_URL=$(echo "$OLIVE_CLI_ASSET" | jq -r '.browser_download_url')
    OLIVE_CLI_SHA256=$(echo "$OLIVE_CLI_ASSET" | jq -r '.digest // "" | ltrimstr("sha256:")')

    # Download the program using curl
    echo "Downloading from: $OLIVE_CLI_ARCHIVE_URL"
    curl -fL "$OLIVE_CLI_ARCHIVE_URL" -o "$TEMP_DIR/olive-cli.tar.gz"
    verify_sha256 "$TEMP_DIR/olive-cli.tar.gz" "$OLIVE_CLI_SHA256"

    # Extract the downloaded file
    echo "Extract file: $TEMP_DIR/olive-cli.tar.gz"
    tar --no-same-owner -zxf "$TEMP_DIR/olive-cli.tar.gz" -C "$TEMP_DIR"

    if [ ! -f "$TEMP_DIR/olive-analyzer.jar" ]; then
      echo "Cannot find olive-analyzer.jar in the downloaded archive."
      exit 1
    fi

    OLIVE_ANALYZER_PATH="$HOME/.olive/packages/olive-analyzer"
    OLIVE_ANALYZER_JAR_PATH="$OLIVE_ANALYZER_PATH/olive-analyzer.jar"
    if [ -f "$OLIVE_ANALYZER_JAR_PATH" ]; then
        read -p "The olive-analyzer.jar exists. Would you like to replace? (y/n) " -r
        if [[ ! $REPLY =~ ^[Yy]$ ]]
        then
          echo "Installation canceled..."
          exit 0
        fi
    fi

    # Set the downloaded program as executable
    echo "Set olive-cli as executable"
    chmod +x "$TEMP_DIR/olive-cli"

    mkdir_if_absent "$OLIVE_CLI_BIN_PATH"
    echo "Move the program to $OLIVE_CLI_BIN_PATH"
    mv "$TEMP_DIR/olive-cli" "$OLIVE_CLI_BIN_PATH/olive-cli"

    OLIVE_CLI_DOCUMENTS_DIR="$HOME/.olive/packages/olive-cli"
    mkdir_if_absent "$OLIVE_CLI_DOCUMENTS_DIR"
    echo "Move the NOTICE.md to $OLIVE_CLI_DOCUMENTS_DIR"
    mv "$TEMP_DIR/NOTICE.md" "$OLIVE_CLI_DOCUMENTS_DIR/NOTICE.md"

    mkdir_if_absent "$OLIVE_ANALYZER_PATH"
    echo "Move olive-analyzer.jar to $OLIVE_ANALYZER_JAR_PATH"
    mv "$TEMP_DIR/olive-analyzer.jar" "$OLIVE_ANALYZER_JAR_PATH"
    echo "olive-analyzer.jar is installed in $OLIVE_ANALYZER_JAR_PATH."

    print_highlighted 32 "Installation completed successfully."

    if [[ ":$PATH:" != *":$OLIVE_CLI_BIN_PATH:"* ]]; then
        case "$SHELL" in
            */zsh) SHELL_PROFILE="~/.zshrc" ;;
            */bash)
                if [[ "$OSTYPE" == "darwin"* ]]; then SHELL_PROFILE="~/.bash_profile"; else SHELL_PROFILE="~/.bashrc"; fi ;;
            *) SHELL_PROFILE="your shell profile" ;;
        esac
        print_highlighted 33 "olive-cli is not in your PATH."
        echo "Run this command, and add it to $SHELL_PROFILE for new terminals:"
        echo '  export PATH="$HOME/.local/bin:$PATH"'
    fi

    PREVIOUS_FILES=""
    if [ -e "/usr/local/bin/olive-cli" ]; then
        PREVIOUS_FILES=" /usr/local/bin/olive-cli /usr/local/share/doc/olive-cli"
    fi
    for path in "$HOME/.olive/packages/ort.old."*; do
        if [ -d "$path" ]; then
            PREVIOUS_FILES="$PREVIOUS_FILES \"$path\""
        fi
    done
    if [ -n "$PREVIOUS_FILES" ]; then
        if [ -e "/usr/local/bin/olive-cli" ]; then
            print_highlighted 33 "The previous olive-cli is still installed and may run instead of the new one."
        else
            print_highlighted 33 "The previous ort is no longer used."
        fi
        echo "Run this command to remove it:"
        echo "  sudo rm -rf$PREVIOUS_FILES"
    fi
}

# Start the installation process

OLIVE_CLI_BIN_PATH="$HOME/.local/bin"

# With sudo, olive-cli would be installed for root, or files owned by root would remain in the home directory of the user
if [ "$(id -u)" -eq 0 ] && [ -n "$SUDO_USER" ] && { [ ! -O "$HOME" ] || [[ "$SUDO_COMMAND" == *"$0"* ]]; }; then
    print_highlighted 33 "olive-cli is installed in the home directory of the current user, so sudo is not needed."
    echo "Run this script again without sudo."
    exit 1
fi

exit_if_not_writable "$HOME/.olive" "$HOME/.olive/packages" "$HOME/.olive/packages/olive-analyzer" "$HOME/.olive/packages/olive-cli" "$HOME/.local" "$OLIVE_CLI_BIN_PATH"

mkdir_if_absent "$HOME/.olive"
TEMP_DIR=$(mktemp -d "$HOME/.olive/tmp.XXXXXX")
trap 'rm -rf "$TEMP_DIR"' EXIT

# install required packages
install_package_if_absent curl
install_package_if_absent tar
install_package_if_absent jq

get_latest_release

# install ort (version, SHA-256 of the ort-<version>.tgz)
install_ort "82.1.0" "633fc164fc4150293b8d65335cc222cd83d0c25c668d8cba8a6a2f7144c0d72a"

# install olive-cli
install_latest_olive_cli
