cmake_minimum_required(VERSION 3.13)
project(px4_hitl_gz_fake_autopilot LANGUAGES CXX)

# The HIL test double of test/px4_hitl_gz/. This is its own small CMake project,
# configured out of tree against a px4_hitl_gz install prefix (one that still
# carries headers and lib/cmake, not <prefix>/package/px4_hitl_gz). It is
# deliberately not part of the bundle build, so -DBUNDLE=px4_hitl_gz never
# builds it.

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# The binary must not carry the build machine's prefix as a RUNPATH: the harness
# copies only the binary elsewhere and points LD_LIBRARY_PATH at the bundle's
# runtime libraries there.
set(CMAKE_SKIP_BUILD_RPATH TRUE)

find_package(PendarlabMavlinkEndpoint REQUIRED)
find_package(PendarlabUdpByteTransport REQUIRED)

add_executable(fake-autopilot src/main.cpp)

target_link_libraries(fake-autopilot
  PRIVATE pendarlab::MavlinkEndpoint
  PRIVATE pendarlab::UdpByteTransport
)
