# setup-ndk-termux

Script para preparar en Termux (aarch64) un entorno de compilación Android/Gradle usando componentes oficiales del Android SDK y parches necesarios para ejecutar binarios nativos en Termux.

El objetivo es instalar y dejar listo un SDK funcional en `$HOME/Android/sdk`, reemplazando ejecutables `x86_64` incompatibles por equivalentes nativos de Termux cuando existen.

## Script incluido

- `setup-termux-android-build.sh`: bootstrap del entorno Android/Gradle para Termux.

## Qué hace

El script realiza estas acciones:

1. **Comprueba el entorno**
   - Verifica que se ejecute dentro de Termux (`$PREFIX` definido).
   - Detecta la arquitectura (`uname -m`) y avisa si no es `aarch64`.
   - Comprueba que exista OpenJDK 21 en `${PREFIX}/lib/jvm/java-21-openjdk`.

2. **Prepara directorios de trabajo**
   - Crea el SDK en `${HOME}/Android/sdk`.
   - Crea el directorio temporal de descargas en `${HOME}/.termux-android-build`.

3. **Configura Java**
   - Exporta `JAVA_HOME` y antepone `JAVA_HOME/bin` al `PATH` para la ejecución actual.

4. **Instala herramientas nativas de Termux**
   - Instala (si faltan) paquetes usados como reemplazo nativo:
     - `aapt`
     - `aapt2`
     - `aidl`
     - `android-tools`
     - `sqlite`
     - `termux-apk-make`

5. **Instala Android command-line tools**
   - Descarga e instala `commandlinetools-linux` (versión configurada en el script) en:
     - `${SDK_ROOT}/cmdline-tools/latest`

6. **Acepta licencias e instala plataformas del SDK**
   - Ejecuta `sdkmanager --licenses`.
   - Instala las plataformas listadas en `SDK_PLATFORMS` (por defecto: `android-30`).

7. **Instala y parchea Build Tools**
   - Descarga Build Tools oficiales (`30.0.2` por defecto).
   - Recorre los binarios ELF `x86-64` del directorio y los sustituye por equivalentes nativos de Termux cuando hay reemplazo disponible.

8. **Instala y parchea Platform Tools**
   - Descarga Platform Tools oficiales (`30.0.3` por defecto).
   - Parchea binarios `x86-64` (por ejemplo `adb`/`fastboot`) usando alternativas nativas de Termux.

9. **Instala y adapta Android NDK para Termux**
   - Descarga `termux-ndk` (release `r29`, `aarch64`) desde:
     - `https://github.com/lzhiyong/termux-ndk/releases`
   - Lo instala en `${SDK_ROOT}/ndk/${NDK_VERSION}`.
   - Corrige *shebangs* de scripts ejecutables del NDK para usar intérpretes de `${PREFIX}/bin`.

10. **Configura Gradle**
    - Crea/actualiza `${HOME}/.gradle/gradle.properties`.
    - Define:
      - `org.gradle.java.home=<JAVA_HOME de Termux>`
      - `android.aapt2FromMavenOverride=${PREFIX}/bin/aapt2` (evita que AGP descargue un `aapt2` `x86_64` desde Maven).

## Requisitos

- Termux en Android (entorno pensado para `aarch64`).
- Conexión a Internet para descargar SDK/NDK.
- Paquetes base disponibles en Termux (`bash`, `curl`, `unzip`, `tar`, `find`, `sed`, etc.).
- OpenJDK 21 instalado en Termux:
  ```bash
  pkg install openjdk-21
  ```
- Espacio de almacenamiento suficiente para SDK/NDK.

> Nota: el script instala por sí mismo los paquetes nativos listados en `TERMUX_NATIVE_PKGS` si no están presentes.

## Uso

Desde el directorio del proyecto:

```bash
bash setup-termux-android-build.sh
```

También puedes darle permiso de ejecución:

```bash
chmod +x setup-termux-android-build.sh
./setup-termux-android-build.sh
```

## Configuración

Las variables principales están al inicio de `setup-termux-android-build.sh`:

- `SDK_ROOT`: ruta de instalación del SDK (por defecto `${HOME}/Android/sdk`).
- `JAVA_HOME_TERMUX`: ruta de OpenJDK de Termux.
- `BUILD_TOOLS_VERSION`: versión de Build Tools a instalar.
- `PLATFORM_TOOLS_VERSION`: versión de Platform Tools a instalar.
- `NDK_VERSION`: versión/ruta lógica del NDK dentro del SDK.
- `TERMUX_NDK_RELEASE`: release de `termux-ndk` a descargar.
- `CMDLINE_TOOLS_VERSION`: versión de command-line tools.
- `SDK_PLATFORMS`: plataformas Android a instalar.

## Rutas y archivos relevantes

- SDK: `${HOME}/Android/sdk`
- Command-line tools: `${HOME}/Android/sdk/cmdline-tools/latest`
- Build Tools: `${HOME}/Android/sdk/build-tools/30.0.2`
- Platform Tools: `${HOME}/Android/sdk/platform-tools`
- NDK: `${HOME}/Android/sdk/ndk/29.0.14206865`
- Configuración Gradle: `${HOME}/.gradle/gradle.properties`
- Descargas temporales: `${HOME}/.termux-android-build`

## Notas y limitaciones

- Diseñado principalmente para **Termux aarch64**; en otras arquitecturas puede no funcionar completamente.
- El script reemplaza binarios ELF `x86-64` detectados en Build/Platform Tools por enlaces a binarios nativos de Termux; si no existe equivalente, deja el archivo intacto y muestra una advertencia.
- No configura automáticamente variables en `.bashrc`/`.zshrc` (el bloque de configuración de shell está comentado en el script).
- El NDK usado es el port `termux-ndk` para aarch64, no el NDK oficial x86_64 de Google.
- La instalación depende de servicios externos (Google Maven/SDK repos y GitHub). Si una descarga falla, revisa la conexión y vuelve a ejecutar el script.

## Comprobaciones rápidas

Después de ejecutar el script:

```bash
java -version
echo "$JAVA_HOME"
ls "$HOME/Android/sdk/build-tools/30.0.2"
ls "$HOME/Android/sdk/ndk/29.0.14206865"
grep aapt2FromMavenOverride "$HOME/.gradle/gradle.properties"
```

## Licencia

No se incluye un archivo de licencia en este repositorio. Añade una licencia si planeas distribuir o reutilizar el proyecto públicamente.
