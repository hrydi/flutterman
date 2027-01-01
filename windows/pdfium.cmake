# The `printing` plugin downloads PDFium with a script that breaks when the
# project path contains a space. Fetch the same pinned release here and hand it
# over through the plugin's PRINTING_PDFIUM_DIR option.
string(REPLACE "windows-" "" _pdfium_arch "${FLUTTER_TARGET_PLATFORM}")
set(_pdfium_hash_x64 8e900c3e5103ae9a3aa7800653e804575c687d132fcfb4deda7bb2ce04aca8d2)
set(_pdfium_hash_arm64 0fe0eddf65e92cbc72e0d92fdd552f132c430fdb2b4ab97fed18685bc70cadd8)
if(NOT DEFINED _pdfium_hash_${_pdfium_arch})
  message(FATAL_ERROR "No pinned PDFium for '${_pdfium_arch}'")
endif()

set(_pdfium_archive "${CMAKE_BINARY_DIR}/pdfium-${_pdfium_arch}.tgz")
set(_pdfium_dir "${CMAKE_BINARY_DIR}/pdfium-${_pdfium_arch}")
if(NOT EXISTS "${_pdfium_dir}/PDFiumConfig.cmake")
  file(DOWNLOAD
    "https://github.com/bblanchon/pdfium-binaries/releases/download/chromium/5200/pdfium-win-${_pdfium_arch}.tgz"
    "${_pdfium_archive}"
    EXPECTED_HASH "SHA256=${_pdfium_hash_${_pdfium_arch}}"
    TLS_VERIFY ON)
  file(ARCHIVE_EXTRACT INPUT "${_pdfium_archive}" DESTINATION "${_pdfium_dir}")
endif()
set(PRINTING_PDFIUM_DIR "${_pdfium_dir}" CACHE PATH "" FORCE)
