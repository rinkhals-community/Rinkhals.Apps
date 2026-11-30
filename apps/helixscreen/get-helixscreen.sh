#!/bin/sh
# Rebuilds the helixscreen/ payload of this app from HelixScreen's sources.
# The result is committed, so this only runs when moving to a new version.
#
#   ./get-helixscreen.sh
#
# Needs docker and about 3 GB of disk. The compile takes 15 to 20 minutes.
#
# What comes from where:
#   - assets, ui_xml, config, certs: HelixScreen's own release package for the
#     FlashForge AD5M. That is a fully static ARMv7 build for a framebuffer
#     screen, which is what the Kobra printers need too.
#   - bin/helix-screen: compiled here from the same tag, because every small
#     printer package upstream is built without Anycubic ACE support. The only
#     difference from upstream's build is HELIX_HAS_ACE=1.
# Everything outside helixscreen/ is ours and is left alone.

set -e

HELIXSCREEN_VERSION=1.1.1
# Bump when this app changes without a new HelixScreen version, so that the
# app store offers the update. Back to 1 with every new HelixScreen version.
PACKAGE_REVISION=1
HELIXSCREEN_PACKAGE_SHA256=2e0b1d62d09da30da3ceb2ab27c14259971e51d53923978843da991b18935324

APP=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$APP/../../build/tmp/helixscreen-build}
mkdir -p "$WORK"
cd "$WORK"

echo "Downloading the HelixScreen $HELIXSCREEN_VERSION release package..."
# Since 1.1 the asset name carries no version (helixscreen-ad5m.zip) and the
# files sit at the top of the zip. Saved under a versioned name so that a
# cached package from another version is never reused.
PACKAGE=helixscreen-ad5m-v$HELIXSCREEN_VERSION.zip
[ -f $PACKAGE ] || wget -q -O $PACKAGE \
    "https://github.com/prestonbrown/helixscreen/releases/download/v$HELIXSCREEN_VERSION/helixscreen-ad5m.zip"
echo "$HELIXSCREEN_PACKAGE_SHA256  $PACKAGE" | sha256sum -c -
rm -rf package && mkdir -p package/helixscreen && unzip -q $PACKAGE -d package/helixscreen

echo "Fetching the sources..."
# A checkout left by an earlier run of another version is cloned again
[ -d src ] && [ "$(cat src/.helixscreen-version 2> /dev/null)" != "$HELIXSCREEN_VERSION" ] && rm -rf src
if [ ! -d src ]; then
    git clone -q --depth 1 -b v$HELIXSCREEN_VERSION https://github.com/prestonbrown/helixscreen src
    git -C src submodule update --init --recursive --depth 1
    echo $HELIXSCREEN_VERSION > src/.helixscreen-version
fi

echo "Building the toolchain image..."
# Built every time, from this version's Dockerfile: unchanged layers come from
# docker's cache, and a toolchain change upstream is picked up
docker build -q -t helixscreen/toolchain-ad5m -f src/docker/Dockerfile.ad5m src/docker

echo "Compiling helix-screen with ACE support..."
# The sources are copied into a volume and not bind-mounted, so this also works
# where docker runs in a VM that can't see this folder.
docker volume rm -f helixscreen-build > /dev/null 2>&1 || true
docker volume create helixscreen-build > /dev/null
tar cf - -C src . | docker run --rm -i -v helixscreen-build:/src -w /src helixscreen/toolchain-ad5m tar xf -
docker run --rm -v helixscreen-build:/src -w /src -e HOME=/tmp \
    -e HELIX_GIT_HASH=$(git -C src rev-parse --short HEAD) helixscreen/toolchain-ad5m \
    sh -c 'git config --global --add safe.directory "*"; make PLATFORM_TARGET=ad5m SKIP_OPTIONAL_DEPS=1 HELIX_HAS_ACE=1 -j$(nproc)'

echo "Assembling the payload..."
rm -rf "$APP/helixscreen"
mkdir -p "$APP/helixscreen/bin"
for ITEM in assets ui_xml config certs release_info.json; do
    cp -R package/helixscreen/$ITEM "$APP/helixscreen/"
done
# Shipped by upstream with the AD5M's own first-run settings; app.sh writes ours
rm -f "$APP/helixscreen/config/settings.json"
docker run --rm -v helixscreen-build:/src helixscreen/toolchain-ad5m cat /src/build/ad5m/bin/helix-screen \
    > "$APP/helixscreen/bin/helix-screen"
chmod +x "$APP/helixscreen/bin/helix-screen"
docker volume rm -f helixscreen-build > /dev/null

APP_VERSION=$HELIXSCREEN_VERSION
[ "$PACKAGE_REVISION" != "1" ] && APP_VERSION=$HELIXSCREEN_VERSION-$PACKAGE_REVISION
# -i.bak works with both GNU and BSD (macOS) sed
sed -i.bak "s/\"version\": *\"[^\"]*\"/\"version\": \"$APP_VERSION\"/" "$APP/app.json"
rm -f "$APP/app.json.bak"
echo "Done. Check the result on a printer before committing it."
