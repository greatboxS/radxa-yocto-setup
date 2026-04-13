#!/usr/bin/env bash
#
# Radxa ROCK 5C Yocto setup helper
#
# The script reads repository-local defaults from:
#   .radxa_yocto.config
#
# Qt 6 support is opt-in:
#   - set QT6_MODULES="qtbase qtdeclarative ..."
#   - leave QT6_MODULES empty to keep meta-qt6 disabled

set -Eeuo pipefail
IFS=$'\n\t'

SCRIPT_NAME="$(basename "$0")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${SCRIPT_DIR}/.radxa_yocto.config"

readonly QT6_BBLAYERS_BEGIN="# RADXA_YOCTO_QT6_BEGIN"
readonly QT6_BBLAYERS_END="# RADXA_YOCTO_QT6_END"
readonly LOCAL_CONF_BEGIN="# RADXA_YOCTO_LOCAL_CONF_BEGIN"
readonly LOCAL_CONF_END="# RADXA_YOCTO_LOCAL_CONF_END"

YOCTO_BRANCH="scarthgap"
MANIFEST_URL="https://github.com/radxa/yocto-manifests.git"
MANIFEST_NAME="default.xml"
WORKDIR="${SCRIPT_DIR}/yocto-rockchip-sdk"
BUILD_DIR="build"
MACHINE_CONF="rockchip-rk3588s-rock-5c.conf"
IMAGE_TARGET="core-image-minimal"
SYNC_JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 8)"
BITBAKE_THREADS=""
PARALLEL_MAKE_JOBS=""
QT6_MODULES=""
AUTO_INSTALL_DEPS="1"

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
  chrpath
  cpio
  curl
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
Usage: ${SCRIPT_NAME} [options]

Setup a Radxa ROCK 5C Yocto workspace using the Radxa manifest.
Repository defaults are loaded from:
  ${CONFIG_FILE}

Options:
  --branch <name>          Yocto / manifest branch to use.
                           Default: ${YOCTO_BRANCH}
  --manifest-url <url>     Manifest repository URL.
                           Default: ${MANIFEST_URL}
  --manifest-name <file>   Manifest file passed to "repo init -m".
                           Default: ${MANIFEST_NAME}
  --workdir <path>         Workspace directory.
                           Default: ${WORKDIR}
  --build-dir <name>       Build directory inside the workspace.
                           Default: ${BUILD_DIR}
  --machine-conf <file>    Machine config linked as build/conf/local.conf.
                           Default: ${MACHINE_CONF}
  --image <target>         BitBake image target.
                           Default: ${IMAGE_TARGET}
  --sync-jobs <n>          Parallel jobs for "repo sync".
                           Default: ${SYNC_JOBS}
  --bb-threads <n>         Set BB_NUMBER_THREADS in the managed local.conf block.
  --make-jobs <n>          Set PARALLEL_MAKE = "-j <n>" in the managed block.
  --qt6-modules <list>     Enable meta-qt6 and append Qt modules to IMAGE_INSTALL.
                           Example: --qt6-modules "qtbase qtdeclarative qtmultimedia"
  --no-qt6                 Disable meta-qt6 integration and remove managed Qt lines.
  --install-deps           Force dependency checking and installation.
  --skip-deps-install      Check dependencies but do not install missing ones.
  --build                  Run bitbake for the selected image after setup.
  --build-only             Skip repo init/sync and run bitbake in the existing workspace.
  --skip-sync              Skip "repo sync" after repo init.
  --sync-only              Only perform repo synchronization.
  --link-conf-only         Only relink local.conf and refresh managed config blocks.
  --force-reinit           Remove repo manifest state before repo init.
  -h, --help               Show this help text.


Qt behavior:
  - If QT6_MODULES is empty, meta-qt6 is not enabled.
  - If QT6_MODULES is set and MANIFEST_NAME is still "${MANIFEST_NAME}"
  - You can configure QT6_MODULES in ${CONFIG_FILE} or by CLI.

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

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

require_value() {
  local option="$1"
  local value="${2-}"
  [[ -n "${value}" ]] || die "Option ${option} requires a value."
}

normalize_word_list() {
  local input="${1-}"
  local -a items=()
  local normalized=""

  local IFS=' '
  read -r -a items <<<"${input}"

  if ((${#items[@]} > 0)); then
    normalized="${items[*]}"
  fi

  printf '%s\n' "${normalized}"
}

assert_positive_integer() {
  local name="$1"
  local value="$2"

  [[ "${value}" =~ ^[1-9][0-9]*$ ]] || die "${name} must be a positive integer."
}

load_shared_config() {
  if [[ -f "${CONFIG_FILE}" ]]; then
    # shellcheck disable=SC1090
    . "${CONFIG_FILE}"
  fi

  QT6_MODULES="$(normalize_word_list "${QT6_MODULES}")"
}

parse_args() {
  while (($#)); do
    case "$1" in
      --branch)
        require_value "$1" "${2-}"
        YOCTO_BRANCH="$2"
        shift 2
        ;;
      --manifest-url)
        require_value "$1" "${2-}"
        MANIFEST_URL="$2"
        shift 2
        ;;
      --manifest-name)
        require_value "$1" "${2-}"
        MANIFEST_NAME="$2"
        shift 2
        ;;
      --workdir)
        require_value "$1" "${2-}"
        WORKDIR="$2"
        shift 2
        ;;
      --build-dir)
        require_value "$1" "${2-}"
        BUILD_DIR="$2"
        shift 2
        ;;
      --machine-conf)
        require_value "$1" "${2-}"
        MACHINE_CONF="$2"
        shift 2
        ;;
      --image)
        require_value "$1" "${2-}"
        IMAGE_TARGET="$2"
        shift 2
        ;;
      --sync-jobs)
        require_value "$1" "${2-}"
        SYNC_JOBS="$2"
        shift 2
        ;;
      --bb-threads)
        require_value "$1" "${2-}"
        BITBAKE_THREADS="$2"
        shift 2
        ;;
      --make-jobs)
        require_value "$1" "${2-}"
        PARALLEL_MAKE_JOBS="$2"
        shift 2
        ;;
      --qt6-modules)
        require_value "$1" "${2-}"
        QT6_MODULES="$(normalize_word_list "$2")"
        shift 2
        ;;
      --no-qt6)
        QT6_MODULES=""
        shift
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

validate_settings() {
  assert_positive_integer "SYNC_JOBS" "${SYNC_JOBS}"

  if [[ -n "${BITBAKE_THREADS}" ]]; then
    assert_positive_integer "BITBAKE_THREADS" "${BITBAKE_THREADS}"
  fi

  if [[ -n "${PARALLEL_MAKE_JOBS}" ]]; then
    assert_positive_integer "PARALLEL_MAKE_JOBS" "${PARALLEL_MAKE_JOBS}"
  fi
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
  sudo apt-get install -y "$@" || die \
    "apt could not resolve package dependencies automatically. Try running 'sudo apt update && sudo apt upgrade' and rerun ${SCRIPT_NAME}."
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

  if ((${#missing_packages[@]} == 0)); then
    log "All required Yocto host packages are already installed."
    return
  fi

  warn "Missing required packages: ${missing_packages[*]}"

  if [[ ${SKIP_DEPS_INSTALL} -eq 1 ]] || [[ "${AUTO_INSTALL_DEPS}" != "1" && ${INSTALL_DEPS} -eq 0 ]]; then
    die "Required host packages are missing. Re-run without --skip-deps-install or set AUTO_INSTALL_DEPS=\"1\"."
  fi

  install_dependencies "${missing_packages[@]}"
}

install_repo_if_missing() {
  if command -v repo >/dev/null 2>&1; then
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
      warn "Temporarily adding ${repo_bin_dir} to PATH for this run."
      export PATH="${repo_bin_dir}:${PATH}"
      ;;
  esac
}

prepare_workspace() {
  mkdir -p "${WORKDIR}"
  cd "${WORKDIR}"
}

resolve_manifest_name() {
  local effective_manifest_name="${MANIFEST_NAME}"
  printf '%s\n' "${effective_manifest_name}"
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
  local effective_manifest_name="$1"

  if [[ ${FORCE_REINIT} -eq 1 ]]; then
    log "Forcing repo re-initialization in ${WORKDIR}..."
    rm -rf .repo/manifests .repo/manifests.git
  fi

  log "Initializing repo workspace with manifest ${effective_manifest_name}..."
  repo init -u "${MANIFEST_URL}" -b "${YOCTO_BRANCH}" -m "${effective_manifest_name}"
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

  [[ -e "${target_conf}" ]] || die "Machine config not found: ${target_conf}"

  log "Linking ${MACHINE_CONF} to ${local_conf}..."
  ln -sfn "${MACHINE_CONF}" "${local_conf}"
}

replace_managed_block() {
  local file_path="$1"
  local begin_marker="$2"
  local end_marker="$3"
  local block_content="${4-}"
  local tmp_file
  local in_block=0
  local replaced=0

  [[ -f "${file_path}" ]] || die "Cannot update missing file: ${file_path}"

  tmp_file="$(mktemp)"

  while IFS= read -r line || [[ -n "${line}" ]]; do
    if [[ ${in_block} -eq 0 && "${line}" == "${begin_marker}" ]]; then
      if [[ -n "${block_content}" ]]; then
        printf '%s\n' "${block_content}" >> "${tmp_file}"
      fi
      in_block=1
      replaced=1
      continue
    fi

    if [[ ${in_block} -eq 1 ]]; then
      if [[ "${line}" == "${end_marker}" ]]; then
        in_block=0
      fi
      continue
    fi

    printf '%s\n' "${line}" >> "${tmp_file}"
  done < "${file_path}"

  [[ ${in_block} -eq 0 ]] || die "Managed block in ${file_path} is missing ${end_marker}."

  if [[ ${replaced} -eq 0 && -n "${block_content}" ]]; then
    printf '\n%s\n' "${block_content}" >> "${tmp_file}"
  fi

  mv "${tmp_file}" "${file_path}"
}

configure_qt6_bblayers() {
  local bblayers_conf="${WORKDIR}/${BUILD_DIR}/conf/bblayers.conf"
  local block_content=""

  [[ -f "${bblayers_conf}" ]] || die "Missing bblayers.conf: ${bblayers_conf}"

  if [[ -n "${QT6_MODULES}" ]]; then
    [[ -d "${WORKDIR}/meta-qt6" ]] || die \
      "QT6_MODULES is set but ${WORKDIR}/meta-qt6 is missing. Use a manifest that includes meta-qt6"

    block_content="${QT6_BBLAYERS_BEGIN}
BBLAYERS += \"\${TOPDIR}/../meta-qt6\"
${QT6_BBLAYERS_END}"
    log "Enabling meta-qt6 in bblayers.conf..."
  else
    log "QT6_MODULES is empty; ensuring meta-qt6 is disabled in bblayers.conf."
  fi

  replace_managed_block "${bblayers_conf}" "${QT6_BBLAYERS_BEGIN}" "${QT6_BBLAYERS_END}" "${block_content}"
}

build_local_conf_block() {
  local -a block_lines=("${LOCAL_CONF_BEGIN}")

  if [[ -n "${BITBAKE_THREADS}" ]]; then
    block_lines+=("BB_NUMBER_THREADS = \"${BITBAKE_THREADS}\"")
  fi

  if [[ -n "${PARALLEL_MAKE_JOBS}" ]]; then
    block_lines+=("PARALLEL_MAKE = \"-j ${PARALLEL_MAKE_JOBS}\"")
  fi
  if [[ -n "${QT6_MODULES}" ]]; then
    block_lines+=("QT_EDITION = \"opensource\"")
    block_lines+=("QT_COMMERCIAL_MODULES = \"0\"")
    block_lines+=("QT_COMMERCIAL_GIT_PROTOCOL = \"https\"")
    block_lines+=("IMAGE_INSTALL:append = \" ${QT6_MODULES}\"")
  fi

  block_lines+=("${LOCAL_CONF_END}")
  printf '%s\n' "${block_lines[@]}"
}

configure_local_conf() {
  local local_conf="${WORKDIR}/${BUILD_DIR}/conf/local.conf"
  local local_conf_target
  local block_content

  [[ -L "${local_conf}" || -f "${local_conf}" ]] || die "Missing local.conf: ${local_conf}"

  local_conf_target="$(readlink -f "${local_conf}")"
  [[ -n "${local_conf_target}" ]] || die "Cannot resolve local.conf target from ${local_conf}"

  block_content="$(build_local_conf_block)"
  replace_managed_block "${local_conf_target}" "${LOCAL_CONF_BEGIN}" "${LOCAL_CONF_END}" "${block_content}"
}

refresh_build_configuration() {
  link_machine_conf
  configure_qt6_bblayers
  configure_local_conf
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
  local effective_manifest_name="$1"
  local qt_modules_summary="disabled"

  if [[ -n "${QT6_MODULES}" ]]; then
    qt_modules_summary="${QT6_MODULES}"
  fi

  cat <<EOF

Setup complete.

Configuration summary:
  Config file     : ${CONFIG_FILE}
  Workspace       : ${WORKDIR}
  Build directory : ${BUILD_DIR}
  Manifest URL    : ${MANIFEST_URL}
  Branch          : ${YOCTO_BRANCH}
  Manifest file   : ${effective_manifest_name}
  Machine config  : ${MACHINE_CONF}
  Image target    : ${IMAGE_TARGET}
  Qt 6 modules    : ${qt_modules_summary}

Next steps:
  1. cd "${WORKDIR}"
  2. source ./oe-init-build-env "${BUILD_DIR}"
  3. bitbake "${IMAGE_TARGET}"
EOF
}

main() {
  local effective_manifest_name

  load_shared_config
  parse_args "$@"
  validate_requested_modes
  validate_settings

  effective_manifest_name="$(resolve_manifest_name)"

  require_command git
  require_command grep
  require_command ln
  require_command mkdir
  require_command mktemp
  require_command mv
  require_command readlink
  require_command rm

  check_and_install_dependencies
  prepare_workspace

  if [[ ${LINK_CONF_ONLY} -eq 1 ]]; then
    prepare_build_environment
    refresh_build_configuration
    print_summary "${effective_manifest_name}"
    return
  fi

  if [[ ${SYNC_ONLY} -eq 1 ]]; then
    install_repo_if_missing
    require_command repo
    repo_init_workspace "${effective_manifest_name}"
    repo_sync_workspace
    print_summary "${effective_manifest_name}"
    return
  fi

  if [[ ${BUILD_ONLY} -eq 1 ]]; then
    prepare_build_environment
    refresh_build_configuration
    run_bitbake_build
    print_summary "${effective_manifest_name}"
    return
  fi

  install_repo_if_missing
  require_command repo

  repo_init_workspace "${effective_manifest_name}"
  repo_sync_workspace
  prepare_build_environment
  refresh_build_configuration

  if [[ ${RUN_BUILD} -eq 1 ]]; then
    run_bitbake_build
  fi

  print_summary "${effective_manifest_name}"
}

main "$@"
