# rayndl

> **Projeto criado e desenvolvido com Muse, o agente pessoal da Meta, em
> colaboração com Carlos ([vaguinerg](https://github.com/vaguinerg)).**

**rayndl** = **ray**lib + **n**im + s**dl**. Uma biblioteca enxuta e
simples em [Nim](https://nim-lang.org) com os mesmos nomes de comandos e
a mesma API do [raylib](https://www.raylib.com) (`InitWindow`,
`BeginDrawing`, `DrawText`, `DrawCircle`, `DrawCube`...), mas processando
tudo via [SDL3](https://www.libsdl.org) com o backend **SDL_GPU** — para
se desprender do OpenGL, que no raylib é obrigatório.

```nim
import rayndl

proc run() =
  InitWindow(800, 450, "rayndl")
  SetTargetFPS(60)
  while not WindowShouldClose():
    BeginDrawing()
    ClearBackground(RAYWHITE)
    DrawText("Ola, rayndl!", 190, 200, 20, LIGHTGRAY)
    DrawCircle(400, 300, 50, MAROON)
    EndDrawing()
  CloseWindow()

rayndlMain: run()
```

## Por que SDL_GPU em vez de OpenGL?

- O raylib exige OpenGL em todas as plataformas. No Android moderno e no
  macOS isso significa OpenGL ES antigo ou uma camada de compatibilidade
  depreciada.
- O SDL_GPU fala direto com a API gráfica moderna de cada plataforma:
  **Vulkan** no Linux, Android e Windows; **Metal** no macOS. Se o driver
  forçado falhar, o rayndl tenta o padrão do SDL (que no Windows pode ser
  Direct3D 12) e registra no log qual foi usado.
  `GetGPUDriverName()` (extra fora do raylib) retorna o driver ativo.
- A janela, a entrada (teclado, mouse, toque, gamepad) e os monitores
  também vêm do SDL3, via bindings oficiais
  [nim-lang/sdl3](https://github.com/nim-lang/sdl3).

Detalhes do backend:

- Features opcionais de Vulkan **desligadas** na criação do device
  (`shaderClipDistance`, `depthClamp`, `samplerAnisotropy`,
  `drawIndirectFirstInstance`) — alguns GPUs mobile (ex.: Mali-G68)
  não suportam `shaderClipDistance`, que o SDL exige por padrão.
- Shaders triviais (cor por vértice + textura) com fontes em `shaders/`
  (GLSL, MSL e HLSL) e blobs pré-compilados embutidos no código
  (SPIR-V, DXIL e fonte MSL), sem compilador de shader em runtime.
  `tools/build_shaders.sh` regenera os blobs.
- Batching próprio de vértices, projeção 2D/3D na CPU e **depth buffer
  de verdade** no modo 3D.
- MSAA 4x quando `FLAG_MSAA_4X_HINT` é pedido e o formato suporta;
  present mode MAILBOX quando suportado, senão VSYNC.
- A tela é renderizada para uma textura offscreen e blitada para o
  swapchain (custo de um blit por frame) para `TakeScreenshot` e
  `LoadImageFromScreen` funcionarem de forma confiável em qualquer
  driver.

## Plataformas

| Plataforma | Backend | Estado |
|---|---|---|
| Linux (X11 e Wayland) | Vulkan | verificado localmente (X11 + Vulkan via SwiftShader, testes de pixel); Wayland pelo SDL; CI |
| Windows | Vulkan (fallback D3D12) | CI |
| macOS | Metal | CI |
| Android (arm64) | Vulkan | APK de exemplo gerado; teste em aparelho pendente |

## O que já está implementado (v0.1)

Escopo: os comandos necessários para os exemplos básicos do raylib, mas
cada comando implementado é **completo**, com todas as opções
equivalentes (ex.: `DrawTexturePro` com source/dest/origin/rotation/tint,
`DrawCircleSector` com ângulos e segmentos, `DrawRectanglePro` com
origin/rotation). São **225 comandos** públicos, incluindo:

- **Tipos e enums**: `Color`, `Vector2/3/4`, `Rectangle`, `Camera2D`,
  `Camera3D`, `Texture2D`, `RenderTexture2D`, `Image`, `Font`, `Ray`,
  `BoundingBox`, `KEY_*`, `MOUSE_BUTTON_*`, `FLAG_*`, cores padrão
  (`RAYWHITE`, `MAROON`, ...).
- **Janela/core**: `InitWindow`, `CloseWindow`, `WindowShouldClose`,
  estados da janela, fullscreen/borderless, monitores, clipboard,
  cursor, `SetTargetFPS`, `GetFrameTime`, `GetTime`, `GetFPS`,
  `TakeScreenshot`.
- **Desenho core**: `ClearBackground`, `BeginDrawing`/`EndDrawing`,
  `BeginMode2D`, `BeginMode3D`, `BeginTextureMode`, `BeginScissorMode`,
  `BeginBlendMode`.
- **Entrada**: teclado (pressed/down/released/repeat, `GetKeyPressed`,
  `GetCharPressed`), mouse (botões, posição, delta, roda, cursor),
  toque e gamepad básico.
- **Formas 2D**: pixel, linhas (incl. Bézier), círculo/setor/anel/
  elipse, retângulo (gradientes, arredondado, Pro), triângulo/fan/strip,
  polígono — e as colisões 2D (`CheckCollision*`, `GetCollisionRec`).
- **Texto**: `DrawText`, `DrawTextEx`, `DrawTextPro`, `MeasureText`,
  `MeasureTextEx`, `LoadFont`, `LoadFontEx`, `GetFontDefault`, `DrawFPS`.
  A fonte padrão vem do sistema (busca por plataforma) rasterizada com
  stb_truetype; sem fonte do sistema, usa uma fonte bitmap 3x5 embutida.
- **Texturas/imagens**: `LoadImage` (PNG/JPG/BMP/... via stb_image),
  `GenImageColor`/`GenImageChecked`/`GenImageGradientLinear`,
  `LoadTexture`, `DrawTexture`/`V`/`Ex`/`Rec`/`Pro`,
  `SetTextureFilter`/`Wrap`, `LoadRenderTexture`.
- **3D básico**: `DrawLine3D`, `DrawPoint3D`, `DrawCircle3D`,
  `DrawTriangle3D`, `DrawCube`, `DrawSphere`, `DrawCylinder`,
  `DrawPlane`, `DrawRay`, `DrawGrid` (e variantes Wires/Ex),
  `UpdateCamera`, `UpdateCameraPro`, `GetWorldToScreen`,
  `GetScreenToWorldRay`.

### Ainda não implementado

Shaders customizados (`BeginShaderMode`), modelos 3D
(`LoadModel`/`DrawModel`, meshes, materiais, animações), áudio
(`InitAudioDevice`, sons, música), splines, gestos, `DrawBillboard`,
`DrawTextureNPatch`, manipulação de imagens (`ImageResize`,
`ImageDraw*` etc.), arquivos/texto utilitários e VR. A ideia é crescer
comando a comando, sempre completos.

## Como compilar

Pré-requisitos: **Nim ≥ 2.2**, os bindings
[nim-lang/sdl3](https://github.com/nim-lang/sdl3) e a biblioteca nativa
**SDL3** (≥ 3.2, com SDL_GPU) acessível em runtime — os bindings carregam
`libSDL3.so` / `SDL3.dll` / `libSDL3.dylib` dinamicamente.

```bash
nimble install https://github.com/nim-lang/sdl3   # bindings
nimble install https://github.com/vaguinerg/rayndl
```

Para desenvolver a partir deste repositório, clone os bindings como
irmão do repo (`../nim-sdl3`) — os `config.nims` já apontam para lá — e
compile os exemplos:

```bash
nim c -d:release -o:build/examples/basic_window examples/basic_window.nim
```

### Linux (X11 e Wayland)

Instale o SDL3 da sua distribuição (ex.: `libsdl3-dev` nas distros
recentes) ou compile do fonte:

```bash
git clone --depth 1 https://github.com/libsdl-org/SDL SDL3
cmake -S SDL3 -B SDL3/build -DCMAKE_BUILD_TYPE=Release \
  -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_VULKAN=ON -DSDL_GPU=ON
cmake --build SDL3/build -j4
LD_LIBRARY_PATH=$PWD/SDL3/build ./build/examples/basic_window
```

O SDL escolhe X11 ou Wayland conforme a sessão (`SDL_VIDEODRIVER=x11` ou
`wayland` força um deles). É preciso um driver Vulkan instalado
(Mesa/RADV/ANV, NVIDIA ou Lavapipe para testes sem GPU).

### Windows

Compile o SDL3 com MinGW (ou baixe o pacote de desenvolvimento oficial) e
coloque `SDL3.dll` ao lado do executável:

```bash
cmake -S SDL3 -B SDL3/build -G "MinGW Makefiles" \
  -DCMAKE_BUILD_TYPE=Release -DSDL_SHARED=ON -DSDL_STATIC=OFF \
  -DSDL_VULKAN=ON -DSDL_GPU=ON
cmake --build SDL3/build -j4
nim c -d:release -o:build/examples/basic_window.exe examples/basic_window.nim
cp SDL3/build/SDL3.dll build/examples/
```

### macOS

```bash
brew install nim sdl3
nim c -d:release -o:build/examples/basic_window examples/basic_window.nim
./build/examples/basic_window
```

O backend é Metal; os shaders MSL são compilados pelo SDL em runtime a
partir da fonte embutida.

### Android

APK de exemplo (arm64, sem Gradle) com `android/build.sh`. Requer JDK 17,
Android SDK (platform 34, build-tools 34.0.0), NDK r27c, Nim, os bindings
em `../nim-sdl3` e o fonte do SDL3 em `~/workspace/SDL3` (ou `$SDL3_SRC`):

```bash
android/build.sh            # gera build/android/rayndl-example.apk
```

O exemplo (`android/main.nim`) mostra a cena 3D com câmera orbital
automática; arrastar o dedo orbita manualmente. Erros fatais aparecem em
diálogo na tela e no log (`Android/data/com.carlos.rayndl/files/log.txt`),
nunca fecham em silêncio.

## Exemplos

Em `examples/`, limpos e no estilo dos exemplos C do raylib:
`basic_window`, `input_keys`, `input_mouse`, `basic_shapes`, `basic_3d`
(cubo + grid + câmera orbital) e `textures` (textura gerada girando +
render texture).

## Testes

```bash
nim c -r tests/test_rayndl.nim
```

Asserts matemáticos/de colisão sempre rodam. Se houver GPU
(Vulkan/Metal), o teste também desenha cenas 2D/3D e confere pixels
(centro do círculo vermelho, fundo `RAYWHITE`, scissor, render texture,
depth do cubo 3D) e salva `build/test_screenshot.png`. Sem GPU, ele
imprime `SKIP` na parte visual em vez de fingir que testou.

O CI (`.github/workflows/ci.yml`) compila exemplos e testes em Linux,
Windows, macOS e gera o APK no job Android.

## Limitações conhecidas

- Sem shaders customizados, modelos 3D nem áudio nesta fase (ver acima).
- A projeção é feita na CPU e os vértices vão em clip space; cores/UVs
  são interpolados com correção de perspectiva pela GPU, mas não há
  iluminação — os sólidos 3D usam sombreamento simples por face.
- `ClearBackground` depois de já ter desenhado no mesmo segmento limpa a
  cor com um quad em tela cheia, mas não limpa o depth nesse caso.
- `GetMonitorPhysicalWidth/Height` são estimativas (~96 dpi): o SDL3 não
  expõe o tamanho físico do monitor diretamente.
- Triggers analógicos do gamepad (`GAMEPAD_BUTTON_LEFT_TRIGGER_2` etc.)
  não são botões no SDL; use `GetGamepadAxisMovement` com
  `GAMEPAD_AXIS_LEFT_TRIGGER`/`RIGHT_TRIGGER`.
- A fonte bitmap de fallback (sem fonte do sistema) só tem maiúsculas,
  dígitos e pontuação básica.

## Estrutura

```
src/rayndl.nim          API pública (re-exporta os módulos)
src/rayndl/types.nim    tipos, enums e cores do raylib
src/rayndl/backend.nim  SDL_GPU: device, batching, pipelines, frame
src/rayndl/window.nim   janela, tempo, modos de desenho, screenshot
src/rayndl/input.nim    teclado, mouse, toque, gamepad
src/rayndl/shapes.nim   formas 2D e colisões
src/rayndl/textures.nim imagens e texturas (stb_image)
src/rayndl/text.nim     fontes e texto (stb_truetype)
src/rayndl/camera3d.nim primitivas 3D e câmera
src/rayndl/shaders.nim  blobs de shader embutidos (gerado)
src/rayndl/vendor/      stb_image, stb_image_write, stb_truetype (domínio público)
shaders/                fontes GLSL/MSL/HLSL dos shaders
tools/build_shaders.sh  regenera os blobs (glslc + dxc)
examples/  tests/  android/
```

## Licença

MIT — veja [LICENSE](LICENSE). As bibliotecas stb vendorizadas são de
domínio público (licenças nos próprios arquivos). O raylib é de Ramon
Santamaria e contribuidores (zlib); o rayndl é uma reimplementação
independente da API, sem código do raylib.
