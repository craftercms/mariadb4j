#!/bin/bash
set -euo pipefail

MARIADB_VERSION=12.3.4
MARIADB_CRAFTER_VERSION=12.3.4
OPENSSL_VERSION=1.1.1w

# Apple Silicon binaries need an arm64 OpenSSL target and the Homebrew prefix
# at /opt/homebrew. Intel Homebrew lives at /usr/local.
ARCH="$(uname -m)"
case "$ARCH" in
	arm64)
		OPENSSL_TARGET="darwin64-arm64-cc"
		OSX_ARCH="arm64"
		# First macOS release that runs arm64. Override to match a newer floor:
		#   OSX_DEPLOYMENT_TARGET=15.0 ./build-mariadb-osx.sh
		OSX_DEPLOYMENT_TARGET="${OSX_DEPLOYMENT_TARGET:-11.0}"
		;;
	x86_64)
		OPENSSL_TARGET="darwin64-x86_64-cc"
		OSX_ARCH="x86_64"
		OSX_DEPLOYMENT_TARGET="${OSX_DEPLOYMENT_TARGET:-10.15}"
		;;
	*)
		echo "Unsupported architecture: $ARCH" >&2
		exit 1
		;;
esac

cecho () {
	if [ "$2" == "info" ] ; then
		COLOR="96m";
	elif [ "$2" == "strong" ] ; then
		COLOR="94m";
	elif [ "$2" == "success" ] ; then
		COLOR="92m";
	elif [ "$2" == "warning" ] ; then
		COLOR="93m";
	elif [ "$2" == "error" ] ; then
		COLOR="91m";
	else #default color
		COLOR="0m";
	fi

	STARTCOLOR="\e[$COLOR";
	ENDCOLOR="\e[0m";

	printf "$STARTCOLOR%b$ENDCOLOR" "$1"
}

# This script is used to build MariaDB on OSX
function preFlightCheck() {
	if ! type -p brew > /dev/null 2>&1; then
		cecho "brew command not found, please install 'brew', aborting.\n" "error"
		exit 1
	fi

	if ! xcrun --sdk macosx --show-sdk-path > /dev/null 2>&1; then
		cecho "macOS SDK not found. Install the Xcode Command Line Tools (xcode-select --install).\n" "error"
		exit 1
	fi

	OSX_SYSROOT="$(xcrun --sdk macosx --show-sdk-path)"
	if [ ! -d "$OSX_SYSROOT" ]; then
		cecho "macOS SDK not found at ${OSX_SYSROOT}.\n" "error"
		exit 1
	fi

	if ! type -p cmake > /dev/null 2>&1; then
		cecho "cmake command not found, will attempt to install.\n" "warning"
		brew install cmake
	fi

	BREW_PREFIX="$(brew --prefix)"
	JEMALLOC_PREFIX="${BREW_PREFIX}/opt/jemalloc"
	if [ ! -d "${JEMALLOC_PREFIX}/include" ]; then
		cecho "jemalloc not found, will attempt to install.\n" "warning"
		brew install jemalloc
	fi
	if [ ! -f "${JEMALLOC_PREFIX}/lib/libjemalloc_pic.a" ]; then
		cecho "Static jemalloc library not found at ${JEMALLOC_PREFIX}/lib/libjemalloc_pic.a.\n" "error"
		exit 1
	fi

	if ! type -p wget > /dev/null 2>&1; then
		cecho "wget command not found, will attempt to install.\n" "warning"
		brew install wget
	fi

	cecho "Building MariaDB ${MARIADB_VERSION} for ${OSX_ARCH} (deployment target ${OSX_DEPLOYMENT_TARGET}, SDK ${OSX_SYSROOT}).\n" "info"
}

function downloadArtifact() {
	url=$1
	artifact=$2
	source=$3
	destination=$4

	if [ -d "$destination" ]; then
		cecho "Using existing ${destination}\n" "info"
		return 0
	fi

	if [ ! -f "$artifact" ]; then
		wget "$url"
	fi
	tar xf "$artifact"
	mv "$source" "$destination"
}

function buildOpenSSL() {
	pushd .
	cd "$HOME/dev/openssl"
	# Prefix is separate from the source tree so libssl.a lands in lib/.
	./Configure "$OPENSSL_TARGET" \
		--prefix="$HOME/dev/openssl-install" \
		no-shared \
		CFLAGS="-isysroot ${OSX_SYSROOT} -mmacosx-version-min=${OSX_DEPLOYMENT_TARGET}" \
		LDFLAGS="-isysroot ${OSX_SYSROOT} -mmacosx-version-min=${OSX_DEPLOYMENT_TARGET}"
	make -j"$(sysctl -n hw.ncpu)"
	make install
	popd
}

function buildMariaDB() {
	pushd .
	mkdir -p "$HOME/dev/mariadb-build"
	cd "$HOME/dev/mariadb-build"

	# When building MariaDB 10.4.31 for Mac, we must patch/fix the code per https://jira.mariadb.org/browse/MDEV-27579
	cp "$SCRIPT_DIR/mysql-${MARIADB_VERSION}.cc" "$HOME/dev/mariadb-source/client/mysql.cc"

	# Fix for https://jira.mariadb.org/browse/MDEV-33581
	# cp "$SCRIPT_DIR/fil0fil-11.3.2.cc" "$HOME/dev/mariadb-source/storage/innobase/fil/fil0fil.cc"
	# cp "$SCRIPT_DIR/xtrabackup-11.3.2.cc" "$HOME/dev/mariadb-source/extra/mariabackup/xtrabackup.cc"

	# mysql_release asks for static jemalloc. MariaDB 12 only honors
	# yes/no/static/auto for WITH_JEMALLOC, and Apple's linker does not
	# search the Homebrew lib dir unless it is on LIBRARY_PATH.
	export LIBRARY_PATH="${JEMALLOC_PREFIX}/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
	export CPATH="${JEMALLOC_PREFIX}/include${CPATH:+:$CPATH}"

	cmake ../mariadb-source \
		-DBUILD_CONFIG=mysql_release \
		-DCMAKE_INSTALL_PREFIX="$HOME/dev/mariadb" \
		-DCMAKE_OSX_ARCHITECTURES="${OSX_ARCH}" \
		-DCMAKE_OSX_SYSROOT="${OSX_SYSROOT}" \
		-DCMAKE_OSX_DEPLOYMENT_TARGET="${OSX_DEPLOYMENT_TARGET}" \
		-DOPENSSL_INCLUDE_DIR="$HOME/dev/openssl-install/include" \
		-DOPENSSL_SSL_LIBRARY="$HOME/dev/openssl-install/lib/libssl.a" \
		-DOPENSSL_CRYPTO_LIBRARY="$HOME/dev/openssl-install/lib/libcrypto.a" \
		-DOPENSSL_LIBRARIES="$HOME/dev/openssl-install/lib/libssl.a" \
		-DCRYPTO_LIBRARY="$HOME/dev/openssl-install/lib/libcrypto.a" \
		-DOPENSSL_ROOT_DIR="$HOME/dev/openssl-install" \
		-DWITH_SSL=yes \
		-DCMAKE_C_FLAGS="-Wno-deprecated-declarations" \
		-DCMAKE_EXE_LINKER_FLAGS="-L${JEMALLOC_PREFIX}/lib" \
		-DWITHOUT_TOKUDB=1 \
		-DDEFAULT_CHARSET=UTF8 \
		-DDEFAULT_COLLATION=utf8_general_ci \
		-DCOMPILATION_COMMENT=CrafterCMS \
		-DWITH_PCRE=bundled \
		-DWITH_READLINE=ON \
		-DWITH_JEMALLOC=static
	make -j"$(sysctl -n hw.ncpu)"
	make install
	popd
}

function copyMariaDBArtifacts() {
	# Copy the artifacts from MariaDB build to DBs/...
	pushd .
	cd "$HOME/dev/mariadb"
	mkdir -p "$TARGET_DIR/bin"
	cp -r scripts "$TARGET_DIR/"
	cp -r share "$TARGET_DIR/"
	cp bin/my_print_defaults "$TARGET_DIR/bin"
	cp bin/mariadb "$TARGET_DIR/bin"
	cp scripts/mariadb-install-db "$TARGET_DIR/bin"
	cp bin/mariadb-secure-installation "$TARGET_DIR/bin"
	cp bin/mariadb-upgrade "$TARGET_DIR/bin"
	cp bin/mariadb-check "$TARGET_DIR/bin"
	cp bin/mariadbd "$TARGET_DIR/bin"
	cp bin/mariadb-dump "$TARGET_DIR/bin"
	cp bin/resolveip "$TARGET_DIR/bin"
	popd

	cecho "Copied ${OSX_ARCH} binaries to ${TARGET_DIR}\n" "success"
	file "$TARGET_DIR/bin/mariadbd"
}

function main() {
	cd ~
	mkdir -p dev
	cd dev
	downloadArtifact "https://www.openssl.org/source/openssl-${OPENSSL_VERSION}.tar.gz" "openssl-${OPENSSL_VERSION}.tar.gz" "openssl-${OPENSSL_VERSION}" openssl
	downloadArtifact "https://mirror.nodesdirect.com/mariadb/mariadb-${MARIADB_VERSION}/source/mariadb-${MARIADB_VERSION}.tar.gz" "mariadb-${MARIADB_VERSION}.tar.gz" "mariadb-${MARIADB_VERSION}" mariadb-source

	buildOpenSSL
	buildMariaDB
	copyMariaDBArtifacts
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="$SCRIPT_DIR/mariaDB4j-db-mac64-$MARIADB_CRAFTER_VERSION/src/main/resources/ch/vorburger/mariadb4j/mariadb-$MARIADB_CRAFTER_VERSION/osx/"

pushd .
preFlightCheck
main "$@"
popd
