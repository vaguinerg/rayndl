# Package
version       = "0.1.0"
author        = "Carlos (vaguinerg) and Muse (Meta)"
description   = "Lean Nim library with the raylib API on top of SDL_GPU (Vulkan/Metal, no mandatory OpenGL)"
license       = "MIT"
srcDir        = "src"

# Dependencies
requires "nim >= 2.2.0"
requires "sdl3 >= 1.1"
# sdl3 = official nim-lang/sdl3 bindings (https://github.com/nim-lang/sdl3).
# The native libSDL3 must be available at runtime (see README).

task examples, "Build all examples into build/examples":
  exec "mkdir -p build/examples"
  for e in ["basic_window", "input_keys", "input_mouse", "basic_shapes",
            "basic_3d", "textures", "audio_sound",
            "models_basic", "shaders_basic"]:
    exec "nim c -d:release --hints:off -o:build/examples/" & e &
         " examples/" & e & ".nim"

task test, "Run the tests (math + pixels if a GPU is available)":
  exec "mkdir -p build"
  exec "nim c -r --hints:off -o:build/test_rayndl tests/test_rayndl.nim"
