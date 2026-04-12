# Radxa Yocto Setup Script

This repository contains a shared setup script for preparing a Yocto workspace for the Radxa ROCK 5C based on Rockchip RK3588S.

The script defaults to the current Yocto long-term support release, `scarthgap`, and the Radxa vendor manifest for full ROCK 5C support.

Running `./radxa_yocto.sh` now performs these steps by default:

- loads settings from `.radxa_yocto.config` when present
- falls back to built-in defaults when values are not set
- checks required Yocto host dependencies
- installs missing host packages automatically on Debian/Ubuntu hosts
- prepares the Yocto build environment before relinking `build/conf/local.conf`
- saves dependency status and timestamps back into `.radxa_yocto.config`

## Files

- [radxa_yocto.sh](/home/gbs/workspace/radxa_5c/radxa_yocto.sh): main setup helper
- [.radxa_yocto.config](/home/gbs/workspace/radxa_5c/.radxa_yocto.config): shared repo-local configuration

## What `.radxa_yocto.config` does

The script reads `.radxa_yocto.config` before processing command-line arguments.

This makes it useful for:

- sharing the current Yocto branch used by the repo
- documenting the selected manifest repository and manifest file
- keeping the expected workspace and build directory visible to teammates
- recording the active ROCK 5C machine configuration
- preserving optional build parallelism settings
- showing whether dependencies were checked and are currently ready

After the script runs, it writes the effective configuration back to `.radxa_yocto.config`, so the file reflects the current setup.

## Default configuration

```bash
YOCTO_BRANCH="scarthgap"
MANIFEST_URL="https://github.com/radxa/yocto-manifests.git"
MANIFEST_NAME="default.xml"
WORKDIR="$PWD/yocto-rockchip-sdk"
BUILD_DIR="build"
MACHINE_CONF="rockchip-rk3588s-rock-5c.conf"
IMAGE_TARGET="core-image-minimal"
SYNC_JOBS="8"
BITBAKE_THREADS=""
PARALLEL_MAKE_JOBS=""
AUTO_INSTALL_DEPS="1"
DEPENDENCIES_STATUS="unknown"
DEPENDENCIES_LAST_CHECK=""
DEPENDENCIES_MISSING=""
REPO_TOOL_STATUS="unknown"
```

## Usage

Make sure the script is executable:

```bash
chmod +x ./radxa_yocto.sh
```

Use the normal default flow:

```bash
./radxa_yocto.sh
```

Override a setting for a specific run:

```bash
./radxa_yocto.sh --branch kirkstone
./radxa_yocto.sh --workdir "$PWD/yocto-rockchip-sdk-scarthgap"
./radxa_yocto.sh --bb-threads 8 --make-jobs 8
./radxa_yocto.sh --build
./radxa_yocto.sh --build-only --image core-image-minimal
./radxa_yocto.sh --skip-deps-install
```

## Common workflow

Initialize and sync sources:

```bash
./radxa_yocto.sh
```

Run the full setup and build cycle:

```bash
./radxa_yocto.sh --build
```

Build again later without re-syncing:

```bash
./radxa_yocto.sh --build-only
```

Enter the Yocto environment:

```bash
cd "$PWD/yocto-rockchip-sdk"
source ./oe-init-build-env build
```

Build the default image:

```bash
bitbake core-image-minimal
```

## Notes

- The script uses `rockchip-rk3588s-rock-5c.conf` for ROCK 5C.
- By default it tracks the Radxa vendor manifest branch `scarthgap`.
- By default it places the workspace under `"$PWD/yocto-rockchip-sdk"`.
- Command-line options override `.radxa_yocto.config`.
- `.radxa_yocto.config` stores dependency status, last dependency check time, and `repo` tool status.
