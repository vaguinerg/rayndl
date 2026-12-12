# Package
version       = "0.1.0"
author        = "Carlos (vaguinerg) e Muse (Meta)"
description   = "Biblioteca enxuta em Nim com a API do raylib sobre SDL_GPU (Vulkan/Metal, sem OpenGL obrigatorio)"
license       = "MIT"
srcDir        = "src"

# Dependencies
requires "nim >= 2.2.0"
requires "sdl3 >= 1.1"
# sdl3 = bindings oficiais nim-lang/sdl3 (https://github.com/nim-lang/sdl3).
# A libSDL3 nativa precisa estar disponivel em runtime (ver README).

task examples, "Compila todos os exemplos em build/examples":
  exec "mkdir -p build/examples"
  for e in ["basic_window", "input_keys", "input_mouse", "basic_shapes",
            "basic_3d", "textures"]:
    exec "nim c -d:release --hints:off -o:build/examples/" & e &
         " examples/" & e & ".nim"

task test, "Roda os testes (matematica + pixels se houver GPU)":
  exec "mkdir -p build"
  exec "nim c -r --hints:off -o:build/test_rayndl tests/test_rayndl.nim"
