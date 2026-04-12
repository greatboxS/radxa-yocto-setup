#!/usr/bin/env bash
#
# Radxa ROCK 5C Yocto setup helper
#
# Default target:
#   - Board: Radxa ROCK 5C
#   - SoC:   Rockchip RK3588S
#   - Yocto: Scarthgap (Yocto Project 5.0 LTS)
#
# Rationale for defaults:
#   - The Yocto Project lists Scarthgap (5.0) as the current supported LTS.
#   - Radxa's ROCK 5C Yocto build documentation uses the vendor manifest on
#     the "scarthgap" branch and the machine config
#     "rockchip-rk3588s-rock-5c.conf".
#
# Sources verified on 2026-04-12:
#   - https://docs.yoctoproject.org/4.0.27/ref-manual/release-process.html
#   - https://docs.radxa.com/en/rock5/rock5c/other-os/yocto/build-system

set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${SCRIPT_DIR}/.radxa_yocto.config"

# -----------------------------------------------------------------------------
# Configurable defaults
# -----------------------------------------------------------------------------
DEFAULT_YOCTO_BRANCH="scarthgap"
DEFAULT_MANIFEST_URL="https://github.com/radxa/yocto-manifests.git"
DEFAULT_MANIFEST_NAME="default.xml"
DEFAULT_WORKDIR="${PWD}/yocto-rockchip-sdk"
DEFAULT_BUILD_DIR="build"
DEFAULT_MACHINE_CONF="rockchip-rk3588s-rock-5c.conf"
DEFAULT_IMAGE_TARGET="core-image-minimal"
DEFAULT_SYNC_JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 8)"
DEFAULT_BITBAKE_THREADS=""
DEFAULT_PARALLEL_MAKE_JOBS=""
DEFAULT_AUTO_INSTALL_DEPS="1"
DEFAULT_DEPENDENCIES_STATUS="unknown"
DEFAULT_DEPENDENCIES_LAST_CHECK=""
DEFAULT_DEPENDENCIES_MISSING=""
DEFAULT_REPO_TOOL_STATUS="unknown"

YOCTO_BRANCH="${YOCTO_BRANCH:-$DEFAULT_YOCTO_BRANCH}"
MANIFEST_URL="${MANIFEST_URL:-$DEFAULT_MANIFEST_URL}"
MANIFEST_NAME="${MANIFEST_NAME:-$DEFAULT_MANIFEST_NAME}"
WORKDIR="${WORKDIR:-$DEFAULT_WORKDIR}"
BUILD_DIR="${BUILD_DIR:-$DEFAULT_BUILD_DIR}"
MACHINE_CONF="${MACHINE_CONF:-$DEFAULT_MACHINE_CONF}"
IMAGE_TARGET="${IMAGE_TARGET:-$DEFAULT_IMAGE_TARGET}"
SYNC_JOBS="${SYNC_JOBS:-$DEFAULT_SYNC_JOBS}"
BITBAKE_THREADS="${BITBAKE_THREADS:-$DEFAULT_BITBAKE_THREADS}"
PARALLEL_MAKE_JOBS="${PARALLEL_MAKE_JOBS:-$DEFAULT_PARALLEL_MAKE_JOBS}"
AUTO_INSTALL_DEPS="${AUTO_INSTALL_DEPS:-$DEFAULT_AUTO_INSTALL_DEPS}"
DEPENDENCIES_STATUS="${DEPENDENCIES_STATUS:-$DEFAULT_DEPENDENCIES_STATUS}"
DEPENDENCIES_LAST_CHECK="${DEPENDENCIES_LAST_CHECK:-$DEFAULT_DEPENDENCIES_LAST_CHECK}"
DEPENDENCIES_MISSING="${DEPENDENCIES_MISSING:-$DEFAULT_DEPENDENCIES_MISSING}"
REPO_TOOL_STATUS="${REPO_TOOL_STATUS:-$DEFAULT_REPO_TOOL_STATUS}"

INSTALL_DEPS=0
SYNC_ONLY=0
LINK_CONF_ONLY=0
BUILD_ONLY=0
RUN_BUILD=0
SKIP_SYNC=0
FORCE_REINIT=0
SKIP_DEPS_INSTALL=0

APT_PACKAGES=(
  build-essential
  curl
  chrpath
  cpio
  debianutils
  diffstat
  file
  gawk
  gcc
  git
  iputils-ping
  libacl1
  liblz4-tool
  locales
  python3
  python3-git
  python3-jinja2
  python3-pexpect
  python3-pip
  python3-subunit
  socat
  texinfo
  unzip
  wget
  xz-utils
  zstd
)

usage() {
  cat <<EOF
Usage: $SCRIPT_NAME [options]

Setup a Radxa ROCK 5C Yocto workspace using the Radxa vendor manifest.
The script reads repo-local defaults from:
  ${CONFIG_FILE}

Options:
  --branch <name>          Yocto / manifest branch to use.
                           Default: ${YOCTO_BRANCH}
  --manifest-url <url>     Manifest repository URL.
                           Default: ${MANIFEST_URL}
  --manifest-name <file>   Manifest file name passed to "repo init -m".
                           Default: ${MANIFEST_NAME}
  --workdir <path>         Workspace directory.
                           Default: ${WORKDIR}
  --build-dir <name>       Build directory inside the workspace.
                           Default: ${BUILD_DIR}
  --machine-conf <file>    Machine config to link as build/conf/local.conf.
                           Default: ${MACHINE_CONF}
  --image <target>         BitBake image target.
                           Default: ${IMAGE_TARGET}
  --sync-jobs <n>          Parallel jobs for "repo sync".
                           Default: ${SYNC_JOBS}
  --bb-threads <n>         Append BB_NUMBER_THREADS to local.conf.
  --make-jobs <n>          Append PARALLEL_MAKE = "-j <n>" to local.conf.
  --install-deps           Force dependency checking and installation.
  --skip-deps-install      Check dependencies but do not install missing ones.
  --build                  Run bitbake for the selected image after setup.
  --build-only             Skip repo init/sync and run bitbake in the existing workspace.
  --skip-sync              Skip "repo sync" after initialization.
  --sync-only              Only perform repo synchronization.
  --link-conf-only         Only relink build/conf/local.conf.
  --force-reinit           Remove existing .repo/manifests before repo init.
  -h, --help               Show this help text.

Environment overrides:
  YOCTO_BRANCH MANIFEST_URL MANIFEST_NAME WORKDIR BUILD_DIR MACHINE_CONF
  IMAGE_TARGET SYNC_JOBS BITBAKE_THREADS PARALLEL_MAKE_JOBS
  AUTO_INSTALL_DEPS

Examples:
  $SCRIPT_NAME
  $SCRIPT_NAME --branch kirkstone --workdir ~/yocto-radxa-kirkstone
  $SCRIPT_NAME --build
  $SCRIPT_NAME --build-only --image core-image-minimal
  $SCRIPT_NAME --machine-conf rockchip-rk3588s-rock-5c.conf --bb-threads 8 --make-jobs 8
EOF
}

log() {
  printf '[INFO] %s\n' "$*"
}

warn() {
  printf '[WARN] %s\n' "$*" >&2
}

die() {
  printf '[ERROR] %s\n' "$*" >&2
  exit 1
}

on_error() {
  local line="$1"
  die "Command failed near line ${line}."
}

trap 'on_error "${LINENO}"' ERR

load_shared_config() {
  if [[ -f "${CONFIG_FILE}" ]]; then
    # shellcheck disable=SC1090
    . "${CONFIG_FILE}"
  fi

  YOCTO_BRANCH="${YOCTO_BRANCH:-$DEFAULT_YOCTO_BRANCH}"
  MANIFEST_URL="${MANIFEST_URL:-$DEFAULT_MANIFEST_URL}"
  MANIFEST_NAME="${MANIFEST_NAME:-$DEFAULT_MANIFEST_NAME}"
  WORKDIR="${WORKDIR:-$DEFAULT_WORKDIR}"
  BUILD_DIR="${BUILD_DIR:-$DEFAULT_BUILD_DIR}"
  MACHINE_CONF="${MACHINE_CONF:-$DEFAULT_MACHINE_CONF}"
  IMAGE_TARGET="${IMAGE_TARGET:-$DEFAULT_IMAGE_TARGET}"
  SYNC_JOBS="${SYNC_JOBS:-$DEFAULT_SYNC_JOBS}"
  BITBAKE_THREADS="${BITBAKE_THREADS:-$DEFAULT_BITBAKE_THREADS}"
  PARALLEL_MAKE_JOBS="${PARALLEL_MAKE_JOBS:-$DEFAULT_PARALLEL_MAKE_JOBS}"
  AUTO_INSTALL_DEPS="${AUTO_INSTALL_DEPS:-$DEFAULT_AUTO_INSTALL_DEPS}"
  DEPENDENCIES_STATUS="${DEPENDENCIES_STATUS:-$DEFAULT_DEPENDENCIES_STATUS}"
  DEPENDENCIES_LAST_CHECK="${DEPENDENCIES_LAST_CHECK:-$DEFAULT_DEPENDENCIES_LAST_CHECK}"
  DEPENDENCIES_MISSING="${DEPENDENCIES_MISSING:-$DEFAULT_DEPENDENCIES_MISSING}"
  REPO_TOOL_STATUS="${REPO_TOOL_STATUS:-$DEFAULT_REPO_TOOL_STATUS}"
}

write_shared_config() {
  cat > "${CONFIG_FILE}" <<EOF
# Radxa Yocto shared configuration
# Generated by ${SCRIPT_NAME} on $(date '+%Y-%m-%d %H:%M:%S %z')
#
# This file is sourced by ${SCRIPT_NAME}. Adjust values here to share the
# active repo setup with other users of this repository.

YOCTO_BRANCH="${YOCTO_BRANCH}"
MANIFEST_URL="${MANIFEST_URL}"
MANIFEST_NAME="${MANIFEST_NAME}"
WORKDIR="${WORKDIR}"
BUILD_DIR="${BUILD_DIR}"
MACHINE_CONF="${MACHINE_CONF}"
IMAGE_TARGET="${IMAGE_TARGET}"
SYNC_JOBS="${SYNC_JOBS}"
BITBAKE_THREADS="${BITBAKE_THREADS}"
PARALLEL_MAKE_JOBS="${PARALLEL_MAKE_JOBS}"
AUTO_INSTALL_DEPS="${AUTO_INSTALL_DEPS}"
DEPENDENCIES_STATUS="${DEPENDENCIES_STATUS}"
DEPENDENCIES_LAST_CHECK="${DEPENDENCIES_LAST_CHECK}"
DEPENDENCIES_MISSING="${DEPENDENCIES_MISSING}"
REPO_TOOL_STATUS="${REPO_TOOL_STATUS}"
EOF
}

parse_args() {
  while (($#)); do
    case "$1" in
      --branch)
        YOCTO_BRANCH="$2"
        shift 2
        ;;
      --manifest-url)
        MANIFEST_URL="$2"
        shift 2
        ;;
      --manifest-name)
        MANIFEST_NAME="$2"
        shift 2
        ;;
      --workdir)
        WORKDIR="$2"
        shift 2
        ;;
      --build-dir)
        BUILD_DIR="$2"
        shift 2
        ;;
      --machine-conf)
        MACHINE_CONF="$2"
        shift 2
        ;;
      --image)
        IMAGE_TARGET="$2"
        shift 2
        ;;
      --sync-jobs)
        SYNC_JOBS="$2"
        shift 2
        ;;
      --bb-threads)
        BITBAKE_THREADS="$2"
        shift 2
        ;;
      --make-jobs)
        PARALLEL_MAKE_JOBS="$2"
        shift 2
        ;;
      --install-deps)
        INSTALL_DEPS=1
        shift
        ;;
      --skip-deps-install)
        SKIP_DEPS_INSTALL=1
        shift
        ;;
      --build)
        RUN_BUILD=1
        shift
        ;;
      --build-only)
        BUILD_ONLY=1
        shift
        ;;
      --skip-sync)
        SKIP_SYNC=1
        shift
        ;;
      --sync-only)
        SYNC_ONLY=1
        shift
        ;;
      --link-conf-only)
        LINK_CONF_ONLY=1
        shift
        ;;
      --force-reinit)
        FORCE_REINIT=1
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "Unknown option: $1"
        ;;
    esac
  done
}

validate_requested_modes() {
  local exclusive_modes=0

  exclusive_modes=$((SYNC_ONLY + LINK_CONF_ONLY + BUILD_ONLY))
  ((exclusive_modes <= 1)) || die \
    "Only one of --sync-only, --link-conf-only, or --build-only may be used at a time."

  if [[ ${BUILD_ONLY} -eq 1 && ${RUN_BUILD} -eq 1 ]]; then
    die "Use either --build or --build-only, not both."
  fi
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

assert_debian_family() {
  [[ -r /etc/os-release ]] || die "Cannot determine host distribution."
  # shellcheck disable=SC1091
  . /etc/os-release
  [[ "${ID_LIKE:-} ${ID:-}" =~ (debian|ubuntu) ]] || die \
    "Dependency bootstrap currently supports Debian/Ubuntu hosts only."
}

install_dependencies() {
  assert_debian_family
  require_command sudo
  require_command apt-get

  log "Installing Yocto host dependencies for Debian/Ubuntu..."
  sudo apt-get update

  if sudo apt-get install -y "$@"; then
    return
  fi

  warn "Initial apt install failed. Attempting to repair broken package state..."
  sudo apt-get install -f -y

  log "Retrying Yocto host dependency installation..."
  sudo apt-get install -y "$@" || die \
    "apt could not resolve package dependencies automatically. Try running 'sudo apt update && sudo apt upgrade' and then rerun ${SCRIPT_NAME}."
}

join_by_comma() {
  local IFS=','
  printf '%s' "$*"
}

check_and_install_dependencies() {
  assert_debian_family
  require_command dpkg-query

  local -a missing_packages=()
  local package

  for package in "${APT_PACKAGES[@]}"; do
    if ! dpkg-query -W -f='${Status}\n' "${package}" 2>/dev/null | grep -q "install ok installed"; then
      missing_packages+=("${package}")
    fi
  done

  DEPENDENCIES_LAST_CHECK="$(date '+%Y-%m-%d %H:%M:%S %z')"

  if ((${#missing_packages[@]} == 0)); then
    DEPENDENCIES_STATUS="ready"
    DEPENDENCIES_MISSING=""
    log "All required Yocto host packages are already installed."
    return
  fi

  DEPENDENCIES_MISSING="$(join_by_comma "${missing_packages[@]}")"

  if [[ ${SKIP_DEPS_INSTALL} -eq 1 ]] || [[ "${AUTO_INSTALL_DEPS}" != "1" && ${INSTALL_DEPS} -eq 0 ]]; then
    DEPENDENCIES_STATUS="missing"
    warn "Missing required packages: ${DEPENDENCIES_MISSING}"
    return
  fi

  log "Installing missing Yocto host packages: ${DEPENDENCIES_MISSING}"
  install_dependencies "${missing_packages[@]}"
  DEPENDENCIES_STATUS="ready"
  DEPENDENCIES_MISSING=""
}

install_repo_if_missing() {
  if command -v repo >/dev/null 2>&1; then
    REPO_TOOL_STATUS="ready"
    return
  fi

  require_command curl
  require_command chmod

  local repo_bin_dir="${HOME}/.local/bin"
  mkdir -p "${repo_bin_dir}"

  log "Installing the Android 'repo' tool into ${repo_bin_dir}..."
  curl -fsSL https://storage.googleapis.com/git-repo-downloads/repo \
    -o "${repo_bin_dir}/repo"
  chmod 0755 "${repo_bin_dir}/repo"

  case ":${PATH}:" in
    *":${repo_bin_dir}:"*) ;;
    *)
      warn "repo was installed to ${repo_bin_dir}, which is not in PATH."
      warn "Add this to your shell profile if needed:"
      warn "  export PATH=\"${repo_bin_dir}:\$PATH\""
      export PATH="${repo_bin_dir}:${PATH}"
      ;;
  esac

  REPO_TOOL_STATUS="installed-local"
}

prepare_workspace() {
  mkdir -p "${WORKDIR}"
  cd "${WORKDIR}"
}

resolve_oe_init_script() {
  if [[ -f "${WORKDIR}/oe-init-build-env" ]]; then
    printf '%s\n' "${WORKDIR}/oe-init-build-env"
    return
  fi

  if [[ -f "${WORKDIR}/poky/oe-init-build-env" ]]; then
    printf '%s\n' "${WORKDIR}/poky/oe-init-build-env"
    return
  fi

  die "Cannot find oe-init-build-env in ${WORKDIR}."
}

repo_init_workspace() {
  if [[ -d .repo ]] && [[ ${FORCE_REINIT} -eq 0 ]]; then
    log "Existing repo workspace detected in ${WORKDIR}; skipping repo init."
    return
  fi

  if [[ ${FORCE_REINIT} -eq 1 ]]; then
    log "Forcing repo re-initialization in ${WORKDIR}..."
    rm -rf .repo/manifests .repo/manifests.git
  fi

  log "Initializing repo workspace..."
  repo init -u "${MANIFEST_URL}" -b "${YOCTO_BRANCH}" -m "${MANIFEST_NAME}"
}

repo_sync_workspace() {
  if [[ ${SKIP_SYNC} -eq 1 ]]; then
    log "Skipping repo sync as requested."
    return
  fi

  log "Synchronizing Yocto sources..."
  repo sync -c --no-clone-bundle --no-tags -j "${SYNC_JOBS}"
}

ensure_build_conf_dir() {
  mkdir -p "${WORKDIR}/${BUILD_DIR}/conf"
}

prepare_build_environment() {
  local oe_init_script
  oe_init_script="$(resolve_oe_init_script)"

  log "Preparing Yocto build environment in ${WORKDIR}/${BUILD_DIR}..."
  (
    set +u
    cd "${WORKDIR}"
    # shellcheck disable=SC1090
    source "${oe_init_script}" "${BUILD_DIR}" >/dev/null
  )
}

link_machine_conf() {
  ensure_build_conf_dir

  local conf_dir="${WORKDIR}/${BUILD_DIR}/conf"
  local target_conf="${conf_dir}/${MACHINE_CONF}"
  local local_conf="${conf_dir}/local.conf"

  if [[ ! -e "${target_conf}" ]]; then
    die "Machine config not found: ${target_conf}"
  fi

  log "Linking ${MACHINE_CONF} to ${local_conf}..."
  ln -sfn "${MACHINE_CONF}" "${local_conf}"
}

append_parallelism_settings() {
  local conf_dir="${WORKDIR}/${BUILD_DIR}/conf"
  local local_conf="${conf_dir}/local.conf"

  [[ -L "${local_conf}" || -f "${local_conf}" ]] || return

  if [[ -n "${BITBAKE_THREADS}" ]]; then
    if ! grep -Eq '^[[:space:]]*BB_NUMBER_THREADS[[:space:]]*=' "${local_conf}"; then
      printf '\nBB_NUMBER_THREADS = "%s"\n' "${BITBAKE_THREADS}" >> "${local_conf}"
    else
      warn "BB_NUMBER_THREADS already exists in ${local_conf}; leaving it unchanged."
    fi
  fi

  if [[ -n "${PARALLEL_MAKE_JOBS}" ]]; then
    if ! grep -Eq '^[[:space:]]*PARALLEL_MAKE[[:space:]]*=' "${local_conf}"; then
      printf 'PARALLEL_MAKE = "-j %s"\n' "${PARALLEL_MAKE_JOBS}" >> "${local_conf}"
    else
      warn "PARALLEL_MAKE already exists in ${local_conf}; leaving it unchanged."
    fi
  fi
}

run_bitbake_build() {
  local oe_init_script
  oe_init_script="$(resolve_oe_init_script)"

  log "Starting bitbake build for ${IMAGE_TARGET}..."
  (
    set +u
    cd "${WORKDIR}"
    # shellcheck disable=SC1090
    source "${oe_init_script}" "${BUILD_DIR}" >/dev/null
    require_command bitbake
    bitbake "${IMAGE_TARGET}"
  )
}

print_summary() {
  cat <<EOF

Setup complete.

Configuration summary:
  Shared config   : ${CONFIG_FILE}
  Workspace      : ${WORKDIR}
  Build directory: ${BUILD_DIR}
  Manifest URL   : ${MANIFEST_URL}
  Branch         : ${YOCTO_BRANCH}
  Manifest file  : ${MANIFEST_NAME}
  Machine config : ${MACHINE_CONF}
  Image target   : ${IMAGE_TARGET}
  Dependencies   : ${DEPENDENCIES_STATUS}
  Last dep check : ${DEPENDENCIES_LAST_CHECK}
  Repo tool      : ${REPO_TOOL_STATUS}

Next steps:
  1. cd "${WORKDIR}"
  2. source ./oe-init-build-env "${BUILD_DIR}"
  3. bitbake "${IMAGE_TARGET}"

Expected ROCK 5C outputs will be under:
  ${WORKDIR}/${BUILD_DIR}/tmp/deploy/images/
EOF
}

main() {
  load_shared_config
  parse_args "$@"
  validate_requested_modes

  require_command git
  require_command grep
  require_command ln
  require_command mkdir
  require_command rm
  require_command date

  check_and_install_dependencies
  write_shared_config

  [[ "${DEPENDENCIES_STATUS}" == "ready" ]] || die \
    "Required host packages are missing. Re-run without --skip-deps-install or set AUTO_INSTALL_DEPS=\"1\"."

  prepare_workspace

  if [[ ${LINK_CONF_ONLY} -eq 1 ]]; then
    prepare_build_environment
    link_machine_conf
    append_parallelism_settings
    write_shared_config
    print_summary
    return
  fi

  if [[ ${SYNC_ONLY} -eq 1 ]]; then
    install_repo_if_missing
    require_command repo
    repo_sync_workspace
    write_shared_config
    print_summary
    return
  fi

  if [[ ${BUILD_ONLY} -eq 1 ]]; then
    prepare_build_environment
    link_machine_conf
    append_parallelism_settings
    run_bitbake_build
    write_shared_config
    print_summary
    return
  fi

  install_repo_if_missing
  require_command repo
  write_shared_config

  repo_init_workspace
  repo_sync_workspace
  prepare_build_environment
  link_machine_conf
  append_parallelism_settings

  if [[ ${RUN_BUILD} -eq 1 ]]; then
    run_bitbake_build
  fi

  write_shared_config
  print_summary
}

main "$@"
