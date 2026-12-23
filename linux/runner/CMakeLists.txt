cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "activity_channel.cc"
  "activity_recorder.cc"
  "main.cc"
  "font_guard.cc"
  "my_application.cc"
  "running_copy.cc"
  "secret_service.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")
# The ID before the rename, whose data directory my_application.cc moves over.
add_definitions(-DLEGACY_APPLICATION_ID="${KEYRING_APPLICATION_ID}")
# The namespace flutter_secure_storage_linux keys its keyring item by, which
# secret_service.cc reads and writes when the Secret portal fails. Never
# changes (docs/flatpak.md § The keyring namespace did not move).
add_definitions(-DKEYRING_APPLICATION_ID="${KEYRING_APPLICATION_ID}")

# libgcc_s first among the executable's DT_NEEDED entries, ahead of every plugin
# and of libflutter_linux_gtk.so (docs/upstream-workarounds.md entry 23,
# invoiceninja/app#194). Flutter 3.50's engine library exports LLVM libunwind's
# `_Unwind_*` functions, and the dynamic linker binds a symbol to the first
# library in load order that defines it. Without this line that is the engine,
# so a `throw` in a plugin built against libstdc++ is unwound by a second
# unwinder that libstdc++'s personality routine cannot read: the `catch` is
# never found and the process aborts ("terminate called after throwing an
# instance of 'LibsecretError'"). flutter_secure_storage_linux reports every
# keyring failure that way, so a locked or unreachable keyring closed the app
# before its first frame instead of showing the keyring screen.
#
# A link option, not a link library: options are placed before the objects and
# libraries on the link line, and the order there is the order of DT_NEEDED.
# --no-as-needed because the runner itself calls nothing in libgcc_s.
target_link_options(${BINARY_NAME} PRIVATE
  "LINKER:--push-state,--no-as-needed,-lgcc_s,--pop-state")

# The system FreeType among the executable's own DT_NEEDED entries
# (docs/upstream-workarounds.md entry 26, invoiceninja/app#194). printing's
# prebuilt libpdfium.so (bblanchon/pdfium-binaries, every release up to
# chromium/8165) exports its bundled FreeType's ~154 `FT_*` functions. It is
# loaded through libprinting_plugin.so, ahead of the system libfreetype.so.6
# that fontconfig, cairo, HarfBuzz and Pango pull in, so without this line every
# one of them binds to PDFium's copy. That copy cannot read WOFF / WOFF2: when
# the app rebuilds the fontconfig cache itself, those folders are recorded as
# empty. A direct dependency of the executable is searched before any plugin's,
# so with this line both they and PDFium (whose calls into FreeType are
# interposable) use the system library, as a distro build of PDFium does.
pkg_check_modules(FREETYPE REQUIRED freetype2)
target_link_options(${BINARY_NAME} PRIVATE
  "LINKER:--push-state,--no-as-needed,-lfreetype,--pop-state")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)

# activity_recorder.cc: the window in front and idle, from the X server, and
# the installed programs (docs/automatic-timesheets.md § The Linux recorder).
# GTK's own dependencies, all three; C++17 for native/activity_core.h.
pkg_check_modules(ACTIVITY REQUIRED IMPORTED_TARGET x11 xext gio-unix-2.0)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::ACTIVITY)
target_compile_features(${BINARY_NAME} PRIVATE cxx_std_17)

# secret_service.cc: the host keyring by libsecret's SecretService API. The
# same libsecret flutter_secure_storage_linux already requires.
pkg_check_modules(RUNNER_LIBSECRET REQUIRED IMPORTED_TARGET libsecret-1>=0.18.4)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::RUNNER_LIBSECRET)

# font_guard.cc lists the installed fonts with fontconfig itself. GTK's
# development packages bring fontconfig's with them everywhere this is built;
# where they somehow don't, the guard compiles to nothing rather than break
# the build.
pkg_check_modules(FONTCONFIG IMPORTED_TARGET fontconfig)
if(FONTCONFIG_FOUND)
  target_compile_definitions(${BINARY_NAME} PRIVATE NINJA_HAVE_FONTCONFIG)
  target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::FONTCONFIG)
endif()

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
