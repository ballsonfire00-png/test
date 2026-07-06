cmake_minimum_required(VERSION 3.18.1)

project("AegisLink")

# Find libsodium or use built-in crypto
find_library(log-lib log)

# Add native library for Noise Protocol implementation
add_library(aegis-crypto SHARED
    noise_protocol.cpp
)

# Link libraries
target_link_libraries(aegis-crypto
    ${log-lib}
    android
)

# Compiler flags for security
target_compile_options(aegis-crypto PRIVATE
    -Wall
    -Wextra
    -fstack-protector-strong
)
