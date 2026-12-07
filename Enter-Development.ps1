# Configure development tools on PATH and set ANDROID_HOME to the Android SDK.
# Optionally set KEEP_MINGW_GCC to the MinGW-w64 x64 compiler executable.
if (!(Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw 'Flutter is not on PATH. See docs/development.md.'
}
