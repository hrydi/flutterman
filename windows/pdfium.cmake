# The `printing` plugin downloads PDFium with a script that breaks when the
# project path contains a space, and pins a PDFium from 2022. Fetch a current
# release here and hand it over through the plugin's PRINTING_PDFIUM_DIR option.
#
# PDFium parses documents that come from websites, outside any sandbox. Update
# it with every release: take the tag and the SHA-256 digests from
# https://github.com/bblanchon/pdfium-binaries/releases
set(_pdfium_version 8244)
string(REPLACE "windows-" "" _pdfium_arch "${FLUTTER_TARGET_PLATFORM}")
set(_pdfium_hash_x64 10b05c6add7e0cdc5d675321b794215356c3ec48bff410c673d62a83538b798b)
set(_pdfium_hash_arm64 37347f9f655fcf70ffcd2c90c1c09a929d6749c46fb6d371363f1aa82eca0a42)
if(NOT DEFINED _pdfium_hash_${_pdfium_arch})
  message(FATAL_ERROR "No pinned PDFium for '${_pdfium_arch}'")
endif()

set(_pdfium_archive "${CMAKE_BINARY_DIR}/pdfium-${_pdfium_version}-${_pdfium_arch}.tgz")
set(_pdfium_dir "${CMAKE_BINARY_DIR}/pdfium-${_pdfium_version}-${_pdfium_arch}")
if(NOT EXISTS "${_pdfium_dir}/PDFiumConfig.cmake")
  file(DOWNLOAD
    "https://github.com/bblanchon/pdfium-binaries/releases/download/chromium/${_pdfium_version}/pdfium-win-${_pdfium_arch}.tgz"
    "${_pdfium_archive}"
    EXPECTED_HASH "SHA256=${_pdfium_hash_${_pdfium_arch}}"
    TLS_VERIFY ON)
  file(ARCHIVE_EXTRACT INPUT "${_pdfium_archive}" DESTINATION "${_pdfium_dir}")
endif()
set(PRINTING_PDFIUM_DIR "${_pdfium_dir}" CACHE PATH "" FORCE)
