cmake_minimum_required(VERSION 3.18.1)

project("AegisLink")

# Find required libraries
find_library(log-lib log)
find_library(android-lib android)

# Enable C++17 for modern features
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Add native library for Noise Protocol implementation
add_library(aegis-crypto SHARED
    noise_protocol.cpp
)

# Link against OpenSSL/BoringSSL (provided by Conscrypt in Android)
# These are available through the system on Android
target_link_libraries(aegis-crypto
    ${log-lib}
    ${android-lib}
    ssl
    crypto
)

# Include directories for OpenSSL headers
target_include_directories(aegis-crypto PRIVATE
    ${CMAKE_SOURCE_DIR}/include
)

# Compiler flags for security hardening
target_compile_options(aegis-crypto PRIVATE
    -Wall
    -Wextra
    -Werror=format-security
    -fstack-protector-strong
    -D_FORTIFY_SOURCE=2
    -O2
)

# Linker flags for security
target_link_options(aegis-crypto PRIVATE
    -Wl,-z,relro
    -Wl,-z,now
)
