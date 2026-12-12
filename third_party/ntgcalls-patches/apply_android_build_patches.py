"""Build pinned 2.2.5 using the installed Android NDK on macOS/Linux."""
from pathlib import Path
import sys

root = Path(sys.argv[1])
toolchain = root / 'cmake/Toolchain.cmake'
text = toolchain.read_text()
propagate = 'list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES NAVO_ANDROID_NDK)'
if propagate not in text:
    toolchain.write_text(propagate + '\n' + text)
text = toolchain.read_text()
environment = 'set(NAVO_ANDROID_NDK "$ENV{NAVO_ANDROID_NDK}")'
if environment not in text:
    toolchain.write_text('if (NOT NAVO_ANDROID_NDK)\n    ' + environment + '\nendif ()\n' + text)
changes = {
    'cmake/PlatformUtils.cmake': (
        'if(WIN32)', 'if(ANDROID_ABI)\n    set(OS_NAME ANDROID)\nelseif(WIN32)'),
    'cmake/Toolchain.cmake': (
        '    include(${CMAKE_CURRENT_LIST_DIR}/FindClang.cmake)',
        '    if (NOT NAVO_ANDROID_NDK)\n        include(${CMAKE_CURRENT_LIST_DIR}/FindClang.cmake)\n    endif ()'),
    'cmake/FindNDK.cmake': (
        '    set(NDK_SRC ${NDK_DIR}/src)',
        '    set(NDK_SRC ${NDK_DIR}/src)\n    if (NAVO_ANDROID_NDK)\n        set(NDK_SRC ${NAVO_ANDROID_NDK})\n        set(ANDROID_NDK ${NAVO_ANDROID_NDK})\n        set(ANDROID_NATIVE_API_LEVEL 21)\n    endif ()'),
}
for name, (before, after) in changes.items():
    path = root / name
    text = path.read_text()
    if after not in text:
        if before not in text:
            raise SystemExit(f'Unexpected pinned source in {name}')
        path.write_text(text.replace(before, after, 1))

git_utils = root / 'cmake/GitUtils.cmake'
text = git_utils.read_text()
start = text.index('function(GitFile)')
end = text.index('endfunction()', start) + len('endfunction()')
git_file = r'''function(GitFile)
    cmake_parse_arguments(ARG "" "" "URL;DIRECTORY" ${ARGN})
    set(download_url "${ARG_URL}")
    set(cache_file "")
    if(ARG_URL MATCHES "^https://[^/]+\\.googlesource\\.com/.*/[+]/([0-9a-f]+)/")
        string(LENGTH "${CMAKE_MATCH_1}" revision_length)
        if(revision_length EQUAL 40)
            # Only immutable revisions may be shared across ABI builds.
            set(cache_dir "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/../deps/.navo-git-files")
            string(SHA256 cache_key "${ARG_URL}")
            set(cache_file "${cache_dir}/${cache_key}")
            file(MAKE_DIRECTORY "${cache_dir}")
            file(LOCK "${cache_file}.lock" GUARD FUNCTION TIMEOUT 150)
            if(EXISTS "${cache_file}")
                file(SIZE "${cache_file}" cache_size)
                if(cache_size GREATER 0)
                    file(COPY_FILE "${cache_file}" "${ARG_DIRECTORY}" ONLY_IF_DIFFERENT)
                    return()
                endif()
            endif()
        endif()
    endif()
    if(ARG_URL MATCHES "googlesource\\.com")
        set(download_url "${ARG_URL}?format=text")
    endif()
    execute_process(
        COMMAND curl -fsSL --retry 3 --retry-all-errors --connect-timeout 12
                --max-time 40 --retry-max-time 75 "${download_url}"
        RESULT_VARIABLE download_result
        OUTPUT_VARIABLE file_content
        ERROR_VARIABLE download_error
    )
    if(NOT download_result STREQUAL "0")
        message(FATAL_ERROR "Could not download ${ARG_URL} (curl ${download_result}): ${download_error}")
    endif()
    if(ARG_URL MATCHES "googlesource\\.com")
        string(REGEX REPLACE "[ \r\n\t]" "" file_content "${file_content}")
        string(LENGTH "${file_content}" encoded_length)
        math(EXPR remainder "${encoded_length} % 4")
        if(encoded_length EQUAL 0 OR NOT remainder EQUAL 0 OR
           NOT file_content MATCHES "^[A-Za-z0-9+/]+=?=?$")
            message(FATAL_ERROR "Invalid Gitiles response for ${ARG_URL}")
        endif()
        base64_decode("${file_content}" file_content)
    endif()
    if(file_content STREQUAL "")
        message(FATAL_ERROR "Empty response for ${ARG_URL}")
    endif()
    if(cache_file)
        file(WRITE "${cache_file}.tmp" "${file_content}")
        file(RENAME "${cache_file}.tmp" "${cache_file}")
        file(COPY_FILE "${cache_file}" "${ARG_DIRECTORY}" ONLY_IF_DIFFERENT)
    else()
        file(WRITE "${ARG_DIRECTORY}" "${file_content}")
    endif()
endfunction()'''
updated = text[:start] + git_file + text[end:]
if updated != text:
    git_utils.write_text(updated)

toolchain = root / 'cmake/Toolchain.cmake'
text = toolchain.read_text()
override = '''
if (NAVO_ANDROID_NDK AND DEFINED ENV{NAVO_ANDROID_CLANG})
    set(CMAKE_C_COMPILER "$ENV{NAVO_ANDROID_CLANG}/bin/clang")
    set(CMAKE_CXX_COMPILER "$ENV{NAVO_ANDROID_CLANG}/bin/clang++")
    file(GLOB resource "${ANDROID_TOOLCHAIN_ROOT}/lib/clang/*")
    list(GET resource 0 resource)
    set(CMAKE_EXE_LINKER_FLAGS "${CMAKE_EXE_LINKER_FLAGS} -resource-dir=${resource}")
    set(CMAKE_SHARED_LINKER_FLAGS "${CMAKE_SHARED_LINKER_FLAGS} -resource-dir=${resource}")
endif ()
'''
if override not in text:
    toolchain.write_text(text + override)
