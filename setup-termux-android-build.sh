#!/data/data/com.termux/files/usr/bin/bash
#
# setup-termux-android-build.sh
#
# Bootstrap de entorno Android/Gradle para Termux aarch64 (Fuentes Oficiales)
#

set -Eeuo pipefail

# ============================================================
# CONFIGURACIÓN
# ============================================================

SDK_ROOT="${HOME}/Android/sdk"
JAVA_HOME_TERMUX="${PREFIX}/lib/jvm/java-21-openjdk"

BUILD_TOOLS_VERSION="30.0.2"
PLATFORM_TOOLS_VERSION="30.0.3"
NDK_VERSION="29.0.14206865"
TERMUX_NDK_RELEASE="r29"
CMDLINE_TOOLS_VERSION="7583922"

SDK_PLATFORMS=(
    "android-30"
)

BUILD_TOOLS_URL="https://dl.google.com/android/repository/build-tools_r30.0.2-linux.zip"
PLATFORM_TOOLS_URL="https://dl.google.com/android/repository/platform-tools_r30.0.3-linux.zip"
CMDLINE_TOOLS_URL="https://dl.google.com/android/repository/commandlinetools-linux-${CMDLINE_TOOLS_VERSION}_latest.zip"

WORK_DIR="${HOME}/.termux-android-build"

# Paquetes de Termux que aportan binarios nativos aarch64 equivalentes
# a los ejecutables x86_64 que trae el SDK oficial.
TERMUX_NATIVE_PKGS=(aapt aapt2 aidl android-tools sqlite termux-apk-make)

# ============================================================
# COLORES
# ============================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
RESET='\033[0m'

info() { printf "${CYAN}[INFO]${RESET} %s\n" "$*"; }
ok() { printf "${GREEN}[ OK ]${RESET} %s\n" "$*"; }
warn() { printf "${YELLOW}[WARN]${RESET} %s\n" "$*"; }
error() { printf "${RED}[FAIL]${RESET} %s\n" "$*" >&2; }
die() { error "$*"; exit 1; }
step() { printf "\n${BLUE}==> %s${RESET}\n" "$*"; }

trap 'error "Falló en la línea ${LINENO}: ${BASH_COMMAND}"' ERR

# ============================================================
# PARCHEO DEL SDK (reemplazo de binarios x86_64 por nativos)
# ============================================================

# Instala las herramientas de Termux que se usarán como reemplazo.
ensure_termux_tools() {
    local pkg missing=()
    for pkg in "${TERMUX_NATIVE_PKGS[@]}"; do
        dpkg -s "${pkg}" >/dev/null 2>&1 || missing+=("${pkg}")
    done

    if (( ${#missing[@]} == 0 )); then
        ok "Herramientas nativas de Termux ya instaladas"
        return 0
    fi

    info "Instalando herramientas nativas de Termux: ${missing[*]}"
    pkg install -y "${missing[@]}"
    ok "Herramientas nativas de Termux instaladas"
}

# Devuelve la ruta del reemplazo nativo de Termux para un binario del SDK.
termux_replacement_for() {
    case "$1" in
        aapt)     printf '%s\n' "${PREFIX}/bin/aapt" ;;
        aapt2)    printf '%s\n' "${PREFIX}/bin/aapt2" ;;
        aidl)     printf '%s\n' "${PREFIX}/bin/aidl" ;;
        zipalign) printf '%s\n' "${PREFIX}/lib/termux-apk-make/toolz/zipalign" ;;
        adb)      printf '%s\n' "${PREFIX}/bin/adb" ;;
        fastboot) printf '%s\n' "${PREFIX}/bin/fastboot" ;;
        sqlite3)  printf '%s\n' "${PREFIX}/bin/sqlite3" ;;
        *)        return 1 ;;
    esac
}

# Detecta si un archivo es un ELF x86-64 (incompatible con Termux aarch64).
is_x86_64_elf() {
    local file="$1" magic machine
    [[ -f "${file}" && ! -L "${file}" && -r "${file}" ]] || return 1

    magic="$(dd if="${file}" bs=1 count=4 2>/dev/null | od -An -tx1 | tr -d ' \n')"
    [[ "${magic}" == "7f454c46" ]] || return 1

    # e_machine (offset 18, 2 bytes LE): 0x3e = x86-64
    machine="$(dd if="${file}" bs=1 skip=18 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')"
    [[ "${machine}" == "3e00" ]]
}

# Recorre un directorio y sustituye cada ELF x86-64 por su equivalente nativo.
patch_native_binaries() {
    local dir="$1" label="$2" file name target
    [[ -d "${dir}" ]] || return 0

    while IFS= read -r file; do
        [[ -x "${file}" ]] || continue
        is_x86_64_elf "${file}" || continue

        name="$(basename "${file}")"
        if target="$(termux_replacement_for "${name}")" && [[ -x "${target}" ]]; then
            rm -f "${file}"
            ln -s "${target}" "${file}"
            ok "${label}/${name} -> ${target}"
        else
            warn "${label}/${name}: ELF x86-64 sin equivalente en Termux (se deja intacto)"
        fi
    done < <(find "${dir}" \( -path '*/lib' -o -path '*/lib64' \) -prune -o -type f -print)
}

# Corrige los shebangs de los scripts del NDK (#! /usr/bin/env, /bin/sh, etc.)
# para que apunten a los intérpretes reales de Termux.
patch_ndk_shebangs() {
    local ndk="$1" file line interp target fixed=0
    [[ -d "${ndk}" ]] || return 0

    while IFS= read -r -d '' file; do
        [[ "$(head -c 2 "${file}" 2>/dev/null)" == '#!' ]] || continue
        line="$(head -n 1 "${file}" 2>/dev/null)"
        [[ "${line}" == '#!'* ]] || continue

        case "${line}" in
            '#!'*'/env '*)
                interp="${line##* }"
                ;;
            *)
                interp="${line#\#!}"
                interp="${interp%% *}"
                interp="${interp##*/}"
                ;;
        esac

        interp="${interp%$'\r'}"
        [[ -n "${interp}" ]] || continue

        target="${PREFIX}/bin/${interp}"
        [[ -x "${target}" ]] || continue
        [[ "${line}" == "#!${target}"* ]] && continue

        sed -i "1s|^#!.*|#!${target}|" "${file}"
        fixed=$((fixed + 1))
    done < <(find "${ndk}" -type f -perm -u+x -print0)

    ok "Shebangs del NDK corregidos: ${fixed}"
}

# ============================================================
# COMPROBACIONES
# ============================================================

step "Comprobando entorno"

[[ -n "${PREFIX:-}" ]] || die "Este script debe ejecutarse dentro de Termux."
[[ "$(uname -o 2>/dev/null || true)" == "Android" ]] || warn "No se pudo confirmar Android. Continuando..."

ARCH="$(uname -m)"
case "$ARCH" in
    aarch64|arm64) ok "Arquitectura: aarch64" ;;
    *) warn "Arquitectura detectada: ${ARCH}. Diseñado principalmente para aarch64." ;;
esac

ok "Termux PREFIX: ${PREFIX}"
ok "SDK: ${SDK_ROOT}"

# ============================================================
# DIRECTORIOS
# ============================================================

step "Preparando directorios"
mkdir -p "${SDK_ROOT}"
mkdir -p "${WORK_DIR}"

# ============================================================
# JAVA
# ============================================================

step "Configurando OpenJDK 21"
[[ -d "${JAVA_HOME_TERMUX}" ]] || die "No se encontró OpenJDK en ${JAVA_HOME_TERMUX}"

export JAVA_HOME="${JAVA_HOME_TERMUX}"
export PATH="${JAVA_HOME}/bin:${PATH}"
JAVA_VERSION="$(java -version 2>&1 | head -n 1 || true)"

ok "JAVA_HOME=${JAVA_HOME}"
ok "${JAVA_VERSION}"

# ============================================================
# HERRAMIENTAS NATIVAS DE TERMUX
# ============================================================

step "Instalando herramientas nativas de Termux"
ensure_termux_tools

# ============================================================
# SHELL CONFIG
# ============================================================

step "Configurando variables de entorno"
# SHELL_RC="${HOME}/.zshrc"
# touch "${SHELL_RC}"
#
# add_line() {
#     local line="$1"
#     grep -Fqx "$line" "${SHELL_RC}" 2>/dev/null || printf '%s\n' "$line" >> "${SHELL_RC}"
# }
#

# ok "Variables configuradas en ${SHELL_RC}"

# ============================================================
# CMDLINE TOOLS
# ============================================================

step "Instalando Android command-line tools"
CMDLINE_DIR="${SDK_ROOT}/cmdline-tools/latest"

if [[ ! -x "${CMDLINE_DIR}/bin/sdkmanager" ]]; then
    TMP="${WORK_DIR}/cmdline-tools.zip"
    info "Descargando command-line tools..."
    curl -L --fail --retry 3 "${CMDLINE_TOOLS_URL}" -o "${TMP}"
    
    rm -rf "${WORK_DIR}/cmdline-tools"
    mkdir -p "${WORK_DIR}/cmdline-tools"
    unzip -q "${TMP}" -d "${WORK_DIR}/cmdline-tools"
    
    rm -rf "${SDK_ROOT}/cmdline-tools/latest"
    mkdir -p "${SDK_ROOT}/cmdline-tools"
    mv "${WORK_DIR}/cmdline-tools/cmdline-tools" "${SDK_ROOT}/cmdline-tools/latest"
    ok "cmdline-tools instalado"
else
    ok "cmdline-tools ya instalado"
fi

SDKMANAGER="${CMDLINE_DIR}/bin/sdkmanager"
[[ -x "${SDKMANAGER}" ]] || die "sdkmanager no encontrado"

# ============================================================
# LICENCIAS Y PLATAFORMAS
# ============================================================

step "Aceptando licencias Android"
yes | "${SDKMANAGER}" --licenses >/dev/null 2>&1 || true
ok "Licencias procesadas"

step "Instalando Android SDK Platforms"
for platform in "${SDK_PLATFORMS[@]}"; do
    if [[ -d "${SDK_ROOT}/platforms/${platform}" ]]; then
        ok "Platform ${platform} ya existe"
        continue
    fi
    info "Instalando platforms;${platform}"
    yes | "${SDKMANAGER}" --include_obsolete "platforms;${platform}" || warn "No se pudo instalar automáticamente ${platform}"
done

# ============================================================
# BUILD TOOLS OFICIALES
# ============================================================

step "Preparando Build Tools ${BUILD_TOOLS_VERSION}"
BUILD_DIR="${SDK_ROOT}/build-tools/${BUILD_TOOLS_VERSION}"

if [[ ! -d "${BUILD_DIR}" ]]; then
    BUILD_ZIP="${WORK_DIR}/build-tools-${BUILD_TOOLS_VERSION}.zip"
    info "Descargando Build Tools oficiales"
    curl -L --fail --retry 3 "${BUILD_TOOLS_URL}" -o "${BUILD_ZIP}"
    
    TMP_BUILD="${WORK_DIR}/build-tools-extract"
    rm -rf "${TMP_BUILD}"
    mkdir -p "${TMP_BUILD}"
    unzip -q "${BUILD_ZIP}" -d "${TMP_BUILD}"
    
    mkdir -p "${SDK_ROOT}/build-tools"
    mv "${TMP_BUILD}/android-11" "${BUILD_DIR}"
else
    ok "Build Tools ${BUILD_TOOLS_VERSION} ya existe"
fi

step "Parcheando Build Tools para Termux aarch64"
patch_native_binaries "${BUILD_DIR}" "build-tools/${BUILD_TOOLS_VERSION}"

# ============================================================
# PLATFORM TOOLS OFICIALES
# ============================================================

step "Preparando Platform Tools ${PLATFORM_TOOLS_VERSION}"
PLATFORM_DIR="${SDK_ROOT}/platform-tools"

if [[ ! -d "${PLATFORM_DIR}" ]]; then
    PLATFORM_ZIP="${WORK_DIR}/platform-tools-${PLATFORM_TOOLS_VERSION}.zip"
    info "Descargando Platform Tools oficiales"
    curl -L --fail --retry 3 "${PLATFORM_TOOLS_URL}" -o "${PLATFORM_ZIP}"
    unzip -q "${PLATFORM_ZIP}" -d "${SDK_ROOT}"
else
    ok "Platform Tools ya existe"
fi

step "Parcheando Platform Tools para Termux aarch64"
patch_native_binaries "${PLATFORM_DIR}" "platform-tools"

# ============================================================
# NDK OFICIAL PARA TERMUX (aarch64) - Usando termux-ndk
# ============================================================

step "Instalando Android NDK ${NDK_VERSION} (termux-ndk port)"

NDK_DIR="${SDK_ROOT}/ndk/${NDK_VERSION}"

if [[ ! -d "${NDK_DIR}" ]]; then
    info "Descargando termux-ndk ${TERMUX_NDK_RELEASE} para aarch64"
    # Release oficial vigente de termux-ndk (tag android-ndk)
    TERMUX_NDK_URL="https://github.com/lzhiyong/termux-ndk/releases/download/android-ndk/android-ndk-${TERMUX_NDK_RELEASE}-aarch64.tar.xz"
    NDK_ARCHIVE="${WORK_DIR}/android-ndk-${TERMUX_NDK_RELEASE}-aarch64.tar.xz"

    curl -L --fail --retry 3 "${TERMUX_NDK_URL}" -o "${NDK_ARCHIVE}"

    # Extraer (es .tar.xz, no .zip)
    rm -rf "${WORK_DIR}/android-ndk-${TERMUX_NDK_RELEASE}"
    tar -xJf "${NDK_ARCHIVE}" -C "${WORK_DIR}"

    NDK_EXTRACTED="${WORK_DIR}/android-ndk-${TERMUX_NDK_RELEASE}"
    if [[ ! -d "${NDK_EXTRACTED}" ]]; then
        NDK_EXTRACTED="$(find "${WORK_DIR}" -maxdepth 1 -type d -name 'android-ndk-*' | head -n 1)"
    fi
    [[ -n "${NDK_EXTRACTED}" && -d "${NDK_EXTRACTED}" ]] || die "No se pudo extraer el NDK"

    mkdir -p "${SDK_ROOT}/ndk"
    mv "${NDK_EXTRACTED}" "${NDK_DIR}"
    ok "termux-ndk instalado en ${NDK_DIR}"
else
    ok "NDK ${NDK_VERSION} ya existe (termux-ndk)"
fi

step "Parcheando shebangs del NDK para Termux"
patch_ndk_shebangs "${NDK_DIR}"

NDK_BIN="${NDK_DIR}/toolchains/llvm/prebuilt/linux-aarch64/bin"
# step "Instalando Android NDK ${NDK_VERSION}"
# NDK_DIR="${SDK_ROOT}/ndk/${NDK_VERSION}"
#
# if [[ ! -d "${NDK_DIR}" ]]; then
#     NDK_ARCHIVE="${WORK_DIR}/android-ndk-r22b.zip"
#     info "Descargando NDK r22b oficial"
#     curl -L --fail --retry 3 "${NDK_URL}" -o "${NDK_ARCHIVE}"
#
#     rm -rf "${WORK_DIR}/android-ndk-r22b"
#     unzip -q "${NDK_ARCHIVE}" -d "${WORK_DIR}"
#
#     mkdir -p "${SDK_ROOT}/ndk"
#     mv "${WORK_DIR}/android-ndk-r22b" "${NDK_DIR}"
# else
#     ok "NDK ${NDK_VERSION} ya existe"
# fi
#
# NDK_BIN="${NDK_DIR}/toolchains/llvm/prebuilt/linux-aarch64/bin"
#
# termux-ndk r29 está compilado estáticamente con musl, por lo que no
# necesita el antiguo parche de libandroid-spawn.

# ============================================================
# GRADLE PROPERTIES
# ============================================================

step "Preparando configuración Gradle"
GRADLE_PROPERTIES="${HOME}/.gradle/gradle.properties"
mkdir -p "${HOME}/.gradle"
touch "${GRADLE_PROPERTIES}"

set_gradle_property() {
    local key="$1" value="$2"
    if grep -qE "^${key}=" "${GRADLE_PROPERTIES}" 2>/dev/null; then
        sed -i "s|^${key}=.*|${key}=${value}|" "${GRADLE_PROPERTIES}"
    else
        printf '%s=%s\n' "${key}" "${value}" >> "${GRADLE_PROPERTIES}"
    fi
}

set_gradle_property "org.gradle.java.home" "${JAVA_HOME}"
# Evita que AGP descargue su aapt2 x86_64 desde Maven.
set_gradle_property "android.aapt2FromMavenOverride" "${PREFIX}/bin/aapt2"
ok "Gradle configurado (aapt2 nativo de Termux forzado)"

# ============================================================
# RESUMEN
# ============================================================

step "Instalación terminada con éxito"
printf "\n"
printf "${GREEN}============================================================${RESET}\n"
printf "${GREEN}   ENTORNO ANDROID LISTO (SDK PARCHEADO PARA TERMUX)        ${RESET}\n"
printf "${GREEN}============================================================${RESET}\n"
printf "\nArquitectura: %s\n" "${ARCH}"
printf "SDK:          %s\n" "${SDK_ROOT}"
printf "aapt2:        %s\n" "${PREFIX}/bin/aapt2"
printf "\n"

