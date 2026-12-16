## test_aseprite — binary parser, compositor, JSON packed
## and deterministic playback. CPU only: sprites load and
## compose without a window; GPU upload is lazy.
## Run: nim c -r tests/test_aseprite.nim

import std/[os, strutils, tables]
import rayndl

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

# ------------------------------------------------ binary builder
type Buf = seq[uint8]
proc u8(b: var Buf, v: int) = b.add uint8(v and 0xFF)
proc u16(b: var Buf, v: int) =
  b.u8(v); b.u8(v shr 8)
proc i16(b: var Buf, v: int) = b.u16(v and 0xFFFF)
proc u32(b: var Buf, v: int) =
  b.u16(v); b.u16(v shr 16)
proc i32(b: var Buf, v: int) = b.u32(v)
proc str(b: var Buf, s: string) =
  b.u16(s.len)
  for c in s: b.add uint8(c)
proc chunk(b: var Buf, kind: int, body: Buf) =
  b.u32(body.len + 6); b.u16(kind); b.add body
proc frame(b: var Buf, duration: int, chunks: seq[Buf]) =
  var body: Buf
  for c in chunks: body.add c
  b.u32(body.len + 16)
  b.u16(0xF1FA); b.u16(chunks.len); b.u16(duration)
  b.u16(0); b.u32(chunks.len)
  b.add body
proc header(w, h, depth, frames: int,
            transparent = 0): Buf =
  result.u32(0)  # patched by caller if wanted
  result.u16(0xA5E0); result.u16(frames)
  result.u16(w); result.u16(h); result.u16(depth)
  result.u32(3)  # layer + group opacity valid
  result.u16(0); result.u32(0); result.u32(0)
  result.u8(transparent); result.u8(0); result.u8(0); result.u8(0)
  result.u16(0); result.u8(1); result.u8(1)
  result.i16(0); result.i16(0); result.u16(0); result.u16(0)
  for _ in 0 ..< 84: result.u8(0)
proc layerChunk(name: string, flags = 3, kind = 0,
                level = 0, blend = 0, opacity = 255,
                tileset = -1): Buf =
  var body: Buf
  body.u16(flags); body.u16(kind); body.u16(level)
  body.u16(0); body.u16(0); body.u16(blend); body.u8(opacity)
  body.u8(0); body.u8(0); body.u8(0)
  body.str(name)
  if tileset >= 0: body.u32(tileset)
  result.chunk(0x2004, body)
proc celChunk(layer, x, y, w, h: int, pixels: Buf,
              opacity = 255, z = 0, compressed = false): Buf =
  var body: Buf
  body.u16(layer); body.i16(x); body.i16(y); body.u8(opacity)
  body.u16(if compressed: 2 else: 0); body.i16(z)
  for _ in 0 ..< 5: body.u8(0)
  body.u16(w); body.u16(h)
  body.add(if compressed: CompressData(pixels) else: pixels)
  result.chunk(0x2005, body)
proc rgba(r, g, b, a: int): Buf =
  @[uint8(r), uint8(g), uint8(b), uint8(a)]
proc solid(w, h, r, g, b, a: int): Buf =
  for _ in 0 ..< w * h: result.add rgba(r, g, b, a)
proc pixelAt(sprite: Aseprite, frame, x, y: int): Color =
  let img = GetAsepriteFrameImage(sprite, frame)
  GetImageColor(img, x, y)

echo "== binary RGBA, layers, blend, tags =="
block:
  var data = header(4, 4, 32, 2)
  var tags: Buf
  tags.u16(1)
  for _ in 0 ..< 8: tags.u8(0)
  tags.u16(0); tags.u16(1); tags.u8(2)  # ping-pong
  tags.u16(2)                            # repeat twice
  for _ in 0 ..< 6: tags.u8(0)
  tags.u8(255); tags.u8(0); tags.u8(0); tags.u8(0)
  tags.str("bounce")
  var tagChunk: Buf
  tagChunk.chunk(0x2018, tags)
  var ud: Buf
  ud.u32(3); ud.str("hello")
  ud.u8(1); ud.u8(2); ud.u8(3); ud.u8(4)
  var udChunk: Buf
  udChunk.chunk(0x2020, ud)
  data.frame(100, @[
    layerChunk("bg"),
    layerChunk("fg", blend = 1),  # multiply
    celChunk(0, 0, 0, 4, 4, solid(4, 4, 200, 200, 200, 255)),
    celChunk(1, 1, 1, 2, 2, solid(2, 2, 128, 255, 255, 255),
             compressed = true),
    tagChunk, udChunk])
  data.frame(200, @[
    celChunk(0, 0, 0, 4, 4, solid(4, 4, 0, 0, 255, 255))])
  var sprite = LoadAsepriteFromMemory(data)
  check(IsAsepriteValid(sprite), "binary sprite loads")
  check(GetAsepriteWidth(sprite) == 4 and
        GetAsepriteFrameCount(sprite) == 2, "size and frames")
  check(GetAsepriteFrameDuration(sprite, 1) == 200, "duration")
  check(GetAsepriteLayerCount(sprite) == 2, "layers")
  let corner = pixelAt(sprite, 0, 0, 0)
  check(corner.r == 200 and corner.a == 255, "background pixel")
  let center = pixelAt(sprite, 0, 1, 1)
  check(abs(center.r.int - 100) <= 2,
        "multiply blend 200*128/255~100, got " & $center.r)
  let tag = GetAsepriteTag(sprite, "bounce")
  check(tag.direction == adPingPong and tag.repeat == 2,
        "tag direction and repeat parsed")
  check(tag.userData.text == "hello" and
        tag.userData.hasColor, "tag user data")
  var anim = NewAsepriteAnimation(sprite, "bounce")
  check(GetAsepriteAnimationFrame(anim) == 0, "anim starts 0")
  UpdateAsepriteAnimation(anim, 0.15)
  check(GetAsepriteAnimationFrame(anim) == 1, "anim frame 1")
  UpdateAsepriteAnimation(anim, 0.2)
  check(GetAsepriteAnimationFrame(anim) == 0,
        "ping-pong returns, repeat 2 not finished")
  check(not IsAsepriteAnimationFinished(anim), "not finished")
  UpdateAsepriteAnimation(anim, 1.0)
  check(IsAsepriteAnimationFinished(anim),
        "repeat honoured, finished")
  check(GetAsepriteAnimationFrame(anim) == 1,
        "finished stays on last sequence frame")
  UnloadAseprite(sprite)
  UnloadAseprite(sprite)
  check(not IsAsepriteValid(sprite), "unload idempotent")

echo "== indexed, palette per frame, transparent index =="
block:
  var data = header(2, 1, 8, 2, transparent = 0)
  var pal: Buf
  pal.u32(2); pal.u32(0); pal.u32(1)
  for _ in 0 ..< 8: pal.u8(0)
  pal.u16(0); pal.add rgba(0, 0, 0, 0)
  pal.u16(1); pal.add rgba(255, 0, 0, 255); pal.str("red")
  var palChunk: Buf
  palChunk.chunk(0x2019, pal)
  data.frame(100, @[layerChunk("bg", flags = 11), palChunk,
                     celChunk(0, 0, 0, 2, 1, @[0'u8, 1])])
  var pal2: Buf
  pal2.u32(2); pal2.u32(1); pal2.u32(1)
  for _ in 0 ..< 8: pal2.u8(0)
  pal2.u16(0); pal2.add rgba(0, 255, 0, 255)
  var pal2Chunk: Buf
  pal2Chunk.chunk(0x2019, pal2)
  data.frame(100, @[pal2Chunk,
                     celChunk(0, 0, 0, 2, 1, @[0'u8, 1])])
  var sprite = LoadAsepriteFromMemory(data)
  check(IsAsepriteValid(sprite), "indexed loads")
  check(pixelAt(sprite, 0, 1, 0).r == 255, "palette red")
  check(pixelAt(sprite, 1, 1, 0).g == 255,
        "palette changes per frame")
  check(GetAsepritePalette(sprite).len == 2, "palette exposed")
  UnloadAseprite(sprite)

echo "== grayscale, linked cel, group, reference, z-index =="
block:
  var data = header(2, 2, 16, 2)
  data.frame(50, @[
    layerChunk("group", kind = 1),
    layerChunk("inner", level = 1),
    layerChunk("ref", flags = 3 or 64),
    celChunk(1, 0, 0, 2, 2,
             @[200'u8, 255, 200, 255, 200, 255, 200, 255]),
    celChunk(2, 0, 0, 2, 2,
             @[0'u8, 255, 0, 255, 0, 255, 0, 255])])
  var link: Buf
  link.u16(1); link.i16(0); link.i16(0); link.u8(255)
  link.u16(1); link.i16(0)
  for _ in 0 ..< 5: link.u8(0)
  link.u16(0)
  var linkChunk: Buf
  linkChunk.chunk(0x2005, link)
  data.frame(50, @[linkChunk])
  var sprite = LoadAsepriteFromMemory(data)
  check(IsAsepriteValid(sprite), "grayscale loads")
  check(pixelAt(sprite, 0, 0, 0).r == 200,
        "reference layer excluded, group composed")
  check(pixelAt(sprite, 1, 0, 0).r == 200, "linked cel resolves")
  UnloadAseprite(sprite)

echo "== slice, property maps, tileset/tilemap =="
block:
  var data = header(8, 8, 32, 1)
  var sliceBody: Buf
  sliceBody.u32(1); sliceBody.u32(3); sliceBody.u32(0)
  sliceBody.str("button")
  sliceBody.u32(0); sliceBody.i32(1); sliceBody.i32(1)
  sliceBody.u32(6); sliceBody.u32(6)
  sliceBody.i32(2); sliceBody.i32(2)
  sliceBody.u32(2); sliceBody.u32(2)
  sliceBody.i32(3); sliceBody.i32(3)
  var sliceChunk: Buf
  sliceChunk.chunk(0x2022, sliceBody)
  var tilesetBody: Buf
  tilesetBody.u32(0); tilesetBody.u32(2); tilesetBody.u32(2)
  tilesetBody.u16(4); tilesetBody.u16(4); tilesetBody.i16(1)
  for _ in 0 ..< 14: tilesetBody.u8(0)
  tilesetBody.str("tiles")
  let tilePixels = solid(4, 4, 0, 0, 0, 0) &
                   solid(4, 4, 255, 128, 0, 255)
  let compTiles = CompressData(tilePixels)
  tilesetBody.u32(compTiles.len); tilesetBody.add compTiles
  var tilesetChunk: Buf
  tilesetChunk.chunk(0x2023, tilesetBody)
  var tileCel: Buf
  tileCel.u16(0); tileCel.i16(0); tileCel.i16(0); tileCel.u8(255)
  tileCel.u16(3); tileCel.i16(0)
  for _ in 0 ..< 5: tileCel.u8(0)
  tileCel.u16(2); tileCel.u16(2); tileCel.u16(32)
  tileCel.u32(0x1FFFFFFF)
  tileCel.u32(0x80000000'u32.int)
  tileCel.u32(0x40000000); tileCel.u32(0x20000000)
  for _ in 0 ..< 10: tileCel.u8(0)
  var tileData: Buf
  for tile in [1, 0, 0, 1]: tileData.u32(tile)
  tileCel.add CompressData(tileData)
  var tileCelChunk: Buf
  tileCelChunk.chunk(0x2005, tileCel)
  var ud: Buf
  ud.u32(4)
  var props: Buf
  props.u32(1)  # one map
  props.u32(0)  # extension id
  props.u32(2)  # two properties
  props.str("hp"); props.u16(0x0006); props.i32(42)
  props.str("name"); props.u16(0x000D); props.str("hero")
  ud.u32(props.len + 4); ud.add props
  var udChunk: Buf
  udChunk.chunk(0x2020, ud)
  data.frame(100, @[
    layerChunk("map", kind = 2, tileset = 0),
    tilesetChunk, tileCelChunk, sliceChunk, udChunk])
  var sprite = LoadAsepriteFromMemory(data)
  check(IsAsepriteValid(sprite), "tilemap sprite loads")
  check(pixelAt(sprite, 0, 0, 0).r == 255 and
        pixelAt(sprite, 0, 4, 4).g == 128,
        "tiles rendered")
  check(pixelAt(sprite, 0, 4, 0).a == 0, "empty tile transparent")
  let slice = GetAsepriteSlice(sprite, "button")
  check(slice.bounds.width == 6 and slice.center.width == 2 and
        slice.hasPivot, "slice 9-patch and pivot")
  let sliceUd = slice.userData
  check(sliceUd.properties.getOrDefault("hp").intValue == 42,
        "property map int")
  check(sliceUd.properties.getOrDefault("name").stringValue ==
        "hero", "property map string")
  UnloadAseprite(sprite)

echo "== malformed input never crashes =="
block:
  check(not IsAsepriteValid(LoadAsepriteFromMemory(@[])),
        "empty invalid")
  check(not IsAsepriteValid(
    LoadAsepriteFromMemory(@[1'u8, 2, 3])), "tiny invalid")
  var data = header(4, 4, 32, 1)
  data.frame(100, @[layerChunk("x"),
    celChunk(0, 0, 0, 4, 4, solid(4, 4, 1, 2, 3, 255))])
  for cut in [10, 100, 128, 140, data.len - 1]:
    check(not IsAsepriteValid(
      LoadAsepriteFromMemory(data[0 ..< cut])),
      "truncated at " & $cut & " invalid")
  var corrupted = data
  corrupted[4] = 0xFF; corrupted[5] = 0xFF
  check(not IsAsepriteValid(LoadAsepriteFromMemory(corrupted)),
        "bad magic invalid")

echo "== JSON packed (nayanim medieval) =="
block:
  let path = "examples/aseprite/resources/medieval.json"
  if fileExists(path):
    var sprite = LoadAseprite(path)
    check(IsAsepriteValid(sprite), "medieval loads")
    check(GetAsepriteFrameCount(sprite) == 16, "16 frames")
    check(GetAsepriteWidth(sprite) == 128, "128 source")
    check(HasAsepriteTag(sprite, "IDLE") and
          HasAsepriteTag(sprite, "RUN"), "tags IDLE/RUN")
    var anim = NewAsepriteAnimation(sprite, "RUN")
    check(GetAsepriteAnimationFrame(anim) == 8, "RUN starts 8")
    UpdateAsepriteAnimation(anim, 0.35)
    check(GetAsepriteAnimationFrame(anim) == 11,
          "RUN catch-up to 11")
    UpdateAsepriteAnimation(anim, 10.0)
    check(not IsAsepriteAnimationFinished(anim),
          "infinite repeat never finishes")
    let info = GetAsepriteFrameInfo(sprite, 0)
    check(info.rect.width == 25 and info.offset.x == 50,
          "trim rect and offset")
    # Regression: hash frame names must order naturally
    # (0,1,2,...,15), not lexicographically (0,1,10,11,...),
    # or IDLE 0..7 shows RUN frames from frame 2 on. IDLE
    # trims are 25-27 wide, RUN trims 33-43 wide.
    var widths: seq[int]
    for f in 0 ..< 16:
      widths.add GetAsepriteFrameInfo(sprite, f).rect.width.int
    check(widths == @[25, 25, 27, 26, 25, 25, 25, 25,
                      42, 42, 43, 42, 40, 38, 33, 37],
          "frames in numeric order, IDLE then RUN")
    UnloadAseprite(sprite)
  else:
    echo "  skip: medieval assets not present"

echo "== playback directions =="
block:
  var data = header(1, 1, 32, 4)
  var tags: Buf
  tags.u16(3)
  for _ in 0 ..< 8: tags.u8(0)
  for (name, dir) in [("rev", 1), ("pp", 2), ("ppr", 3)]:
    tags.u16(0); tags.u16(3); tags.u8(dir); tags.u16(1)
    for _ in 0 ..< 6: tags.u8(0)
    tags.u8(0); tags.u8(0); tags.u8(0); tags.u8(0)
    tags.str(name)
  var tagChunk: Buf
  tagChunk.chunk(0x2018, tags)
  data.frame(100, @[layerChunk("a"), tagChunk,
    celChunk(0, 0, 0, 1, 1, rgba(255, 0, 0, 255))])
  for _ in 0 ..< 3:
    data.frame(100, @[celChunk(0, 0, 0, 1, 1,
                               rgba(0, 255, 0, 255))])
  var sprite = LoadAsepriteFromMemory(data)
  proc sequence(name: string): seq[int] =
    var anim = NewAsepriteAnimation(sprite, name)
    result.add GetAsepriteAnimationFrame(anim)
    for _ in 0 ..< 12:
      UpdateAsepriteAnimation(anim, 0.1)
      result.add GetAsepriteAnimationFrame(anim)
      if IsAsepriteAnimationFinished(anim): break
  check(sequence("rev") == @[3, 2, 1, 0, 0], "reverse once")
  check(sequence("pp") == @[0, 1, 2, 3, 2, 1, 1],
        "ping-pong once, last frame shown")
  check(sequence("ppr") == @[3, 2, 1, 0, 1, 2, 2],
        "ping-pong reverse once")
  UnloadAseprite(sprite)

echo ""
if failures > 0:
  echo "FAILED: ", failures, " of ", checks, " checks"
  quit(1)
echo "All ", checks, " aseprite checks passed"
