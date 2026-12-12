switch("path", thisDir() & "/../src")
switch("path", thisDir() & "/../../nim-sdl3/src")

const AndroidApiVersion {.intdefine.} = 24
const AndroidNdk {.strdefine.} = "/opt/android-ndk"

when defined(android):
  const AndroidToolchain = AndroidNdk & "/toolchains/llvm/prebuilt/linux-x86_64"
  const AndroidSysroot = AndroidToolchain & "/sysroot"
  const AndroidTriple = "aarch64-linux-android"
  const AndroidTarget = AndroidTriple & $AndroidApiVersion
  --os:android
  --cpu:arm64
  --cc:clang
  switch("clang.path", AndroidToolchain & "/bin")
  switch("clang.cpp.path", AndroidToolchain & "/bin")
  switch("clang.options.always", "--target=" & AndroidTarget &
         " --sysroot=" & AndroidSysroot &
         " -I" & AndroidSysroot & "/usr/include" &
         " -I" & AndroidSysroot & "/usr/include/" & AndroidTriple &
         " -fPIC -march=armv8-a -D__ANDROID__ -D__ANDROID_API__=" & $AndroidApiVersion)
  switch("clang.options.linker", "--target=" & AndroidTarget &
         " -shared -march=armv8-a")
  --define:androidNDK
  --panics:on
  --define:noSignalHandler
