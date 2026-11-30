#!/bin/sh
set -eu
# Run from Docker, at the repo root:
#   docker run --rm -v ./apps:/apps ghcr.io/rinkhals-community/rinkhals/build sh /apps/vanilla-klipper/get-klipper.sh
#
# Klipper comes from Kobra-S1's fork (mainline Klipper plus the Kobra modules),
# the ACE Pro driver, its dashboard and the reference configs from
# Kobra-S1/ACEPRO. Both are pinned below, and scripts/auto-bump-versions.sh
# moves the pins through the "track" block in app.json.

KLIPPER_VERSION=8d09e0c0e07d8edab0d54cbe0962784138c98c45
ACEPRO_VERSION=4f61299b2a361381333895a7892df33673300b17

APP=/apps/vanilla-klipper

rm -rf /work
mkdir -p /work
cd /work

echo "Downloading Klipper (Kobra-S1/klipper-kobra-s1 $KLIPPER_VERSION)..."
wget -q -O klipper.zip "https://github.com/Kobra-S1/klipper-kobra-s1/archive/$KLIPPER_VERSION.zip"
unzip -q -d klipper klipper.zip
KLIPPER=$(echo /work/klipper/*)

echo "Downloading the ACE Pro driver (Kobra-S1/ACEPRO $ACEPRO_VERSION)..."
wget -q -O acepro.zip "https://github.com/Kobra-S1/ACEPRO/archive/$ACEPRO_VERSION.zip"
unzip -q -d acepro acepro.zip
ACEPRO=$(echo /work/acepro/*)

# Klippy
rm -rf "$APP/klippy"
cp -pr "$KLIPPER/klippy" "$APP/klippy"
cp -p "$KLIPPER/scripts/klippy-requirements.txt" "$APP/"
cd "$APP"
patch -p0 < klippy.patch

# Tell Klipper which version it is. It works that out from a git checkout, and
# what we ship is a copy of one commit, so it reported "?" to Moonraker and
# every client behind it. Without a checkout it reads klippy/.version. The name
# is what "git describe" gives for the pinned commit in Kobra-S1's fork
# (V1.3.1-56-g8d09e0c), from a clone that fetches the history only, no files.
# If that fails, the short commit id still beats "?".
describe=
if git clone -q --bare --filter=tree:0 https://github.com/Kobra-S1/klipper-kobra-s1 /work/klipper.git; then
    describe=$(git -C /work/klipper.git describe --tags --long "$KLIPPER_VERSION" || true)
fi
if [ -z "$describe" ]; then
    echo "WARNING: could not work out Klipper's version name, using the commit id" >&2
    describe=$(echo "$KLIPPER_VERSION" | cut -c1-7)
fi
echo "Klipper version: $describe"
echo "$describe" > "$APP/klippy/.version"

# SHAPER_CALIBRATE without numpy: klippy.patch makes shaper_calibrate.py fall
# back to this module, which runs the compiled shaper-calibrate/shaper-calibrate
# (built by shaper-calibrate/build.sh)
cp -p "$APP/shaper-calibrate/shaper_calibrate_native.py" "$APP/klippy/extras/"

# ACE Pro driver
rm -rf "$APP/klippy/extras/ace"
cp -pr "$ACEPRO/extras/ace" "$APP/klippy/extras/ace"
cp -p "$ACEPRO/extras/temperature_ace.py" "$ACEPRO/extras/virtual_pins.py" "$APP/klippy/extras/"

# Tell the ACE driver which version it is. Like Klipper, it works that out from
# a git checkout and logged "ACEPRO driver unknown" for the copy we ship, so
# acepro.patch makes it read extras/ace/.version when there is no git metadata.
# Same form as from a checkout: short commit, then the branch app.json tracks
(cd "$APP" && patch -p0 < acepro.patch)
ACEPRO_BRANCH=$(sed -n 's|.*"repo": *"Kobra-S1/ACEPRO", *"branch": *"\([^"]*\)".*|\1|p' "$APP/app.json")
echo "$(echo "$ACEPRO_VERSION" | cut -c1-8) (${ACEPRO_BRANCH:-dev})" > "$APP/klippy/extras/ace/.version"

# ACE status dashboard, deployed to Moonraker and Mainsail at runtime by app_real.sh
rm -rf "$APP/ace_status_integration"
cp -pr "$ACEPRO/ace_status_integration" "$APP/ace_status_integration"

# Reference configs. ACEPRO ships them set up for tunneled-klipper; this app
# runs Klipper on the printer, so vanilla-cfg.awk enables the on-printer serial
# ports and SD path, comments out the tunneled ones, and leaves the ACE off
# until the user turns it on, as in the configs this app has always shipped.
for f in ace_macros_generic.cfg printer_generic_macros.cfg spoolman_logic.cfg; do
    cp -p "$ACEPRO/config/$f" "$APP/$f"
done
for model in K3 K3M KS1; do
    awk -f "$APP/vanilla-cfg.awk" "$ACEPRO/config/printer_$model.cfg" > "$APP/printer_$model.cfg"
    awk -f "$APP/vanilla-cfg.awk" "$ACEPRO/config/ace_$model.cfg" > "$APP/ace_$model.cfg"
done

rm -rf /work
echo "Done."
