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
            transparent = 0, flags = 3): Buf =
  result.u32(0)  # patched by caller if wanted
  result.u16(0xA5E0); result.u16(frames)
  result.u16(w); result.u16(h); result.u16(depth)
  result.u32(flags)  # layer + group opacity valid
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
  check(GetAsepriteAnimationFrame(anim) == 0,
        "ping-pong repeat 2 ends back at first frame (spec)")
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
  check(sequence("pp") == @[0, 1, 2, 3, 3],
        "ping-pong repeat 1 = one direction (spec)")
  check(sequence("ppr") == @[3, 2, 1, 0, 0],
        "ping-pong reverse repeat 1 = one direction")
  UnloadAseprite(sprite)

echo "== same sprite in binary, JSON hash and JSON array =="
block:
  # 12 frames so hash names cross the 9 -> 10 boundary.
  # Frame i is solid red = i*20, tags A = 0..5, B = 6..11.
  proc frameColor(i: int): Color =
    Color(r: uint8(i * 20), g: 0, b: 0, a: 255)
  # Binary
  var data = header(2, 2, 32, 12)
  var tags: Buf
  tags.u16(2)
  for _ in 0 ..< 8: tags.u8(0)
  for (name, frm, to) in [("A", 0, 5), ("B", 6, 11)]:
    tags.u16(frm); tags.u16(to); tags.u8(0); tags.u16(0)
    for _ in 0 ..< 6: tags.u8(0)
    tags.u8(0); tags.u8(0); tags.u8(0); tags.u8(255)
    tags.str(name)
  var tagChunk: Buf
  tagChunk.chunk(0x2018, tags)
  for i in 0 ..< 12:
    let cel = celChunk(0, 0, 0, 2, 2,
                       solid(2, 2, i * 20, 0, 0, 255),
                       compressed = true)
    if i == 0:
      data.frame(100, @[layerChunk("sheet"), tagChunk, cel])
    else:
      data.frame(100, @[cel])
  var binSprite = LoadAsepriteFromMemory(data)
  # Packed sheet image: 12 frames side by side, 2x2 each
  var sheet = GenImageColor(24, 2, Color(a: 0))
  for i in 0 ..< 12:
    for y in 0 ..< 2:
      for x in 0 ..< 2:
        ImageDrawPixel(sheet, i * 2 + x, y, frameColor(i))
  proc frameJson(i: int): string =
    "{\"frame\":{\"x\":" & $(i * 2) &
    ",\"y\":0,\"w\":2,\"h\":2},\"rotated\":false," &
    "\"trimmed\":false,\"spriteSourceSize\":{\"x\":0,\"y\":0," &
    "\"w\":2,\"h\":2},\"sourceSize\":{\"w\":2,\"h\":2}," &
    "\"duration\":100}"
  let meta = "\"meta\":{\"app\":\"https://www.aseprite.org/\"," &
    "\"image\":\"sheet.png\",\"format\":\"RGBA8888\"," &
    "\"size\":{\"w\":24,\"h\":2},\"scale\":\"1\"," &
    "\"frameTags\":[{\"name\":\"A\",\"from\":0,\"to\":5," &
    "\"direction\":\"forward\"},{\"name\":\"B\",\"from\":6," &
    "\"to\":11,\"direction\":\"forward\"}]}"
  # Hash: keys deliberately shuffled in the text; the number
  # in each name is the only order a hash export carries.
  var hashJson = "{\"frames\":{"
  for n, i in [10, 2, 0, 11, 5, 1, 9, 3, 7, 4, 8, 6]:
    if n > 0: hashJson.add ","
    hashJson.add "\"sheet " & $i & ".png\":" & frameJson(i)
  hashJson.add "}," & meta & "}"
  var hashSprite = LoadAsepriteFromMemory(hashJson, sheet)
  # Array: list order is the order; filenames scrambled on
  # purpose to prove they are ignored.
  var arrayJson = "{\"frames\":["
  for i in 0 ..< 12:
    if i > 0: arrayJson.add ","
    arrayJson.add "{\"filename\":\"sheet " & $((i * 7) mod 12) &
      ".png\"," & frameJson(i)[1 .. ^1]
  arrayJson.add "]," & meta & "}"
  var arraySprite = LoadAsepriteFromMemory(arrayJson, sheet)
  check(IsAsepriteValid(binSprite) and
        IsAsepriteValid(hashSprite) and
        IsAsepriteValid(arraySprite), "all three modes load")
  var identical = true
  for f in 0 ..< 12:
    for sprite in [binSprite, hashSprite, arraySprite]:
      if pixelAt(sprite, f, 0, 0).r != uint8(f * 20) or
         GetAsepriteFrameDuration(sprite, f) != 100:
        identical = false
  check(identical,
        "binary/hash/array frames identical, in order")
  var tagsOk = true
  for sprite in [binSprite, hashSprite, arraySprite]:
    let a = GetAsepriteTag(sprite, "A")
    let b = GetAsepriteTag(sprite, "B")
    if a.fromFrame != 0 or a.toFrame != 5 or
       b.fromFrame != 6 or b.toFrame != 11:
      tagsOk = false
  check(tagsOk, "tags A 0..5 and B 6..11 in all modes")
  UnloadAseprite(binSprite)
  UnloadAseprite(hashSprite)
  UnloadAseprite(arraySprite)
  UnloadImage(sheet)


echo "== audit regressions: blend pipeline =="
block:
  # Backdrop (100,150,200,128), source (200,80,40,160),
  # cel opacity 160/255... use layer opacity via cel 200:
  # expected values from Aseprite's integer formulas.
  let expected: array[19, tuple[r, g, b: int]] = [
    (165, 104, 95), (125, 93, 92), (173, 138, 150),
    (151, 115, 135), (132, 104, 95), (165, 127, 148),
    (183, 150, 160), (118, 78, 82), (161, 109, 103),
    (143, 120, 138), (132, 101, 135), (146, 123, 141),
    (163, 118, 113), (124, 129, 159), (175, 114, 105),
    (123, 118, 138), (183, 153, 161), (100, 101, 135),
    (141, 162, 166)]
  var allOk = true
  for mode in 0 .. 18:
    var data = header(1, 1, 32, 1)
    data.frame(100, @[
      layerChunk("bg"),
      layerChunk("fg", blend = mode),
      celChunk(0, 0, 0, 1, 1, rgba(100, 150, 200, 128)),
      celChunk(1, 0, 0, 1, 1, rgba(200, 80, 40, 160),
               opacity = 200)])
    var sprite = LoadAsepriteFromMemory(data)
    let px = pixelAt(sprite, 0, 0, 0)
    if (px.r.int, px.g.int, px.b.int) != expected[mode] or
       px.a != 190:
      allOk = false
      echo "    mode ", mode, " got ", px.r, ",", px.g, ",",
           px.b, ",", px.a
    UnloadAseprite(sprite)
  check(allOk, "all 19 blend modes match Aseprite integer math")
  # Over transparency every mode returns the source colour.
  var transparentOk = true
  for mode in 0 .. 18:
    var data = header(1, 1, 32, 1)
    data.frame(100, @[
      layerChunk("fg", blend = mode),
      celChunk(0, 0, 0, 1, 1, rgba(200, 80, 40, 160),
               opacity = 200)])
    var sprite = LoadAsepriteFromMemory(data)
    let px = pixelAt(sprite, 0, 0, 0)
    if (px.r.int, px.g.int, px.b.int, px.a.int) !=
       (200, 80, 40, 125):
      transparentOk = false
    UnloadAseprite(sprite)
  check(transparentOk,
        "blend over transparency = source, all modes")

echo "== audit regressions: spec semantics =="
block:
  # Tag colour from user data wins over deprecated RGB.
  var data = header(1, 1, 32, 1)
  var tags: Buf
  tags.u16(1)
  for _ in 0 ..< 8: tags.u8(0)
  tags.u16(0); tags.u16(0); tags.u8(0); tags.u16(0)
  for _ in 0 ..< 6: tags.u8(0)
  tags.u8(255); tags.u8(0); tags.u8(0); tags.u8(0)
  tags.str("t")
  var tagChunk: Buf; tagChunk.chunk(0x2018, tags)
  var ud: Buf
  ud.u32(2); ud.u8(9); ud.u8(8); ud.u8(7); ud.u8(6)
  var udChunk: Buf; udChunk.chunk(0x2020, ud)
  data.frame(100, @[layerChunk("a", flags = 3 or 4 or 16 or 32),
                    tagChunk, udChunk,
                    celChunk(0, 0, 0, 1, 1, rgba(1, 2, 3, 255))])
  var sprite = LoadAsepriteFromMemory(data)
  let tag = GetAsepriteTag(sprite, "t")
  check(tag.color.r == 9 and tag.color.a == 6,
        "tag colour from user data")
  let layer = GetAsepriteLayer(sprite, 0)
  check(layer.locked and layer.preferLinkedCels and
        layer.collapsed, "layer flags exposed")
  UnloadAseprite(sprite)

block:
  # Old palette after new palette is ignored; old alone works.
  proc paletteSprite(oldFirst: bool): Aseprite =
    var data = header(1, 1, 8, 1, transparent = 0)
    var newPal: Buf
    newPal.u32(2); newPal.u32(0); newPal.u32(1)
    for _ in 0 ..< 8: newPal.u8(0)
    newPal.u16(0); newPal.add rgba(0, 0, 0, 0)
    newPal.u16(0); newPal.add rgba(255, 0, 0, 255)
    var newChunk: Buf; newChunk.chunk(0x2019, newPal)
    var oldPal: Buf
    oldPal.u16(1); oldPal.u8(0); oldPal.u8(2)
    oldPal.add @[0'u8, 0, 0, 0, 255, 0]
    var oldChunk: Buf; oldChunk.chunk(0x0004, oldPal)
    let chunks = if oldFirst: @[layerChunk("a"), oldChunk,
                                 newChunk]
                 else: @[layerChunk("a"), newChunk, oldChunk]
    data.frame(100, chunks &
      @[celChunk(0, 0, 0, 1, 1, @[1'u8])])
    LoadAsepriteFromMemory(data)
  var s1 = paletteSprite(false)
  check(pixelAt(s1, 0, 0, 0).r == 255,
        "old palette after new ignored")
  UnloadAseprite(s1)
  var data = header(1, 1, 8, 1, transparent = 0)
  var oldPal: Buf
  oldPal.u16(1); oldPal.u8(0); oldPal.u8(2)
  oldPal.add @[0'u8, 0, 0, 10, 20, 30]
  var oldChunk: Buf; oldChunk.chunk(0x0004, oldPal)
  data.frame(100, @[layerChunk("a"), oldChunk,
                    celChunk(0, 0, 0, 1, 1, @[1'u8])])
  var s2 = LoadAsepriteFromMemory(data)
  check(pixelAt(s2, 0, 0, 0).b == 30, "old palette alone works")
  UnloadAseprite(s2)

block:
  # Pass-through group: child multiply blends against the
  # backdrop below the group. Isolated group (opacity<1):
  # child blends against transparency first.
  proc groupSprite(groupOpacity: int,
                   headerFlags = 3): Aseprite =
    var data = header(1, 1, 32, 1, flags = headerFlags)
    data.frame(100, @[
      layerChunk("bg"),
      layerChunk("grp", kind = 1, opacity = groupOpacity),
      layerChunk("fg", level = 1, blend = 1),
      celChunk(0, 0, 0, 1, 1, rgba(200, 200, 200, 255)),
      celChunk(2, 0, 0, 1, 1, rgba(128, 255, 255, 255))])
    LoadAsepriteFromMemory(data)
  var pass = groupSprite(255, headerFlags = 1)
  check(abs(pixelAt(pass, 0, 0, 0).r.int - 100) <= 1,
        "old file (no group flag): flattened, multiply " &
        "hits backdrop")
  UnloadAseprite(pass)
  var isoNormal = groupSprite(255)
  check(pixelAt(isoNormal, 0, 0, 0).r == 128,
        "group flag set: group composed separately first")
  UnloadAseprite(isoNormal)
  var iso = groupSprite(128)
  check(pixelAt(iso, 0, 0, 0).r > 140,
        "isolated group blends against transparency first")
  UnloadAseprite(iso)

block:
  # Z-index global order with NOTE.5 tie-break.
  var data = header(1, 1, 32, 1)
  data.frame(100, @[
    layerChunk("a"), layerChunk("b"), layerChunk("c"),
    celChunk(0, 0, 0, 1, 1, rgba(255, 0, 0, 255), z = 2),
    celChunk(1, 0, 0, 1, 1, rgba(0, 255, 0, 255)),
    celChunk(2, 0, 0, 1, 1, rgba(0, 0, 255, 255))])
  var sprite = LoadAsepriteFromMemory(data)
  check(pixelAt(sprite, 0, 0, 0).r == 255,
        "z-index +2 lifts bottom cel to top")
  UnloadAseprite(sprite)

block:
  # Property maps: deep nesting, extension maps, uint64,
  # unknown future type drops only the user data.
  var data = header(1, 1, 32, 1)
  var props: Buf
  props.u32(2)             # two maps
  props.u32(0)             # user properties
  props.u32(2)
  props.str("big"); props.u16(0x0009)
  props.u32(0xFFFFFFFF.int); props.u32(0xFFFFFFFF.int)
  props.str("deep")
  var deep: Buf
  deep.u16(0x0012); deep.u32(1); deep.str("x")
  for _ in 0 ..< 60:
    var wrap: Buf
    wrap.u16(0x0012); wrap.u32(1); wrap.str("x"); wrap.add deep
    deep = wrap
  deep.add @[0x06'u8, 0, 42, 0, 0, 0]  # int32 42 innermost
  props.add deep
  props.u32(77)            # extension map
  props.u32(1)
  props.str("ext"); props.u16(0x0006); props.i32(7)
  var ud: Buf
  ud.u32(4); ud.u32(props.len + 4); ud.add props
  var udChunk: Buf; udChunk.chunk(0x2020, ud)
  data.frame(100, @[layerChunk("a"), udChunk,
                    celChunk(0, 0, 0, 1, 1, rgba(1, 1, 1, 255))])
  var sprite = LoadAsepriteFromMemory(data)
  check(IsAsepriteValid(sprite), "deep property maps load")
  let layerUd = GetAsepriteLayer(sprite, 0).userData
  check(layerUd.properties["big"].uintValue ==
        0xFFFFFFFFFFFFFFFF'u64, "uint64 property no overflow")
  check(layerUd.extensionProperties[77]["ext"].intValue == 7,
        "extension property map preserved")
  UnloadAseprite(sprite)
  var data2 = header(1, 1, 32, 1)
  var props2: Buf
  props2.u32(1); props2.u32(0); props2.u32(1)
  props2.str("future"); props2.u16(0x7FFF); props2.u32(123)
  var ud2: Buf
  ud2.u32(4); ud2.u32(props2.len + 4); ud2.add props2
  var ud2Chunk: Buf; ud2Chunk.chunk(0x2020, ud2)
  data2.frame(100, @[layerChunk("a"), ud2Chunk,
                     celChunk(0, 0, 0, 1, 1, rgba(1, 1, 1, 255))])
  var sprite2 = LoadAsepriteFromMemory(data2)
  check(IsAsepriteValid(sprite2),
        "unknown property type does not kill sprite")
  UnloadAseprite(sprite2)

block:
  # Tileset by non-sequential ID, tile user data, empty flag.
  var data = header(4, 4, 32, 1)
  var tsBody: Buf
  tsBody.u32(42); tsBody.u32(2); tsBody.u32(2)
  tsBody.u16(4); tsBody.u16(4); tsBody.i16(1)
  for _ in 0 ..< 14: tsBody.u8(0)
  tsBody.str("tiles")
  let tilePixels = solid(4, 4, 0, 0, 0, 0) &
                   solid(4, 4, 10, 200, 30, 255)
  let comp = CompressData(tilePixels)
  tsBody.u32(comp.len); tsBody.add comp
  var tsChunk: Buf; tsChunk.chunk(0x2023, tsBody)
  proc udText(text: string): Buf =
    var body: Buf
    body.u32(1); body.str(text)
    result.chunk(0x2020, body)
  var tileCel: Buf
  tileCel.u16(0); tileCel.i16(0); tileCel.i16(0); tileCel.u8(255)
  tileCel.u16(3); tileCel.i16(0)
  for _ in 0 ..< 5: tileCel.u8(0)
  tileCel.u16(1); tileCel.u16(1); tileCel.u16(32)
  tileCel.u32(0x1FFFFFFF); tileCel.u32(0x80000000'u32.int)
  tileCel.u32(0x40000000); tileCel.u32(0x20000000)
  for _ in 0 ..< 10: tileCel.u8(0)
  var tileData: Buf; tileData.u32(1)
  tileCel.add CompressData(tileData)
  var tileCelChunk: Buf; tileCelChunk.chunk(0x2005, tileCel)
  data.frame(100, @[layerChunk("map", kind = 2, tileset = 42),
                    tsChunk, udText("tileset ud"),
                    udText("tile0"), udText("tile1"),
                    tileCelChunk])
  var sprite = LoadAsepriteFromMemory(data)
  check(IsAsepriteValid(sprite) and
        pixelAt(sprite, 0, 0, 0).g == 200,
        "tileset resolved by ID 42")
  let ts = GetAsepriteTileset(sprite, 0)
  check(ts.userData.text == "tileset ud" and
        ts.tileUserData.len == 2 and
        ts.tileUserData[1].text == "tile1",
        "tileset and per-tile user data")
  UnloadAseprite(sprite)

echo "== audit regressions: JSON =="
block:
  var sheet = GenImageColor(4, 2, Color(a: 0))
  ImageDrawPixel(sheet, 0, 0, Color(r: 255, a: 255))
  ImageDrawPixel(sheet, 0, 1, Color(g: 255, a: 255))
  # Rotated frame: stored 1 wide x 2 tall in the sheet,
  # logical 2x1. Plus layer group and slice color/data.
  let json = """{"frames":[{"filename":"f 0.png",
    "frame":{"x":0,"y":0,"w":2,"h":1},"rotated":true,
    "trimmed":false,"spriteSourceSize":{"x":0,"y":0,"w":2,"h":1},
    "sourceSize":{"w":2,"h":1},"duration":100}],
    "meta":{"image":"s.png","format":"RGBA8888",
    "size":{"w":4,"h":2},"scale":"1",
    "frameTags":[{"name":"A","from":0,"to":0,
    "direction":"forward"}],
    "layers":[{"name":"inner","opacity":255,
    "blendMode":"normal","group":"grp"}],
    "slices":[{"name":"s","color":"#11223344","data":"note",
    "keys":[{"frame":0,"bounds":{"x":0,"y":0,"w":2,"h":1}}]}]}}"""
  var sprite = LoadAsepriteFromMemory(json, sheet)
  check(IsAsepriteValid(sprite), "rotated JSON loads")
  check(pixelAt(sprite, 0, 0, 0).r == 255 or
        pixelAt(sprite, 0, 1, 0).r == 255,
        "rotated frame un-rotated")
  check(GetAsepriteLayerCount(sprite) == 2 and
        GetAsepriteLayer(sprite, 1).parent == 0,
        "JSON layer group parent")
  let slice = GetAsepriteSlice(sprite, "s")
  check(slice.userData.text == "note" and
        slice.userData.hasColor and
        slice.userData.color.r == 0x11,
        "JSON slice color and data")
  UnloadAseprite(sprite)
  for bad in ["", "{}", "[]", "{\"frames\":{}}",
              "{\"frames\":[{\"frame\":{\"x\":99,\"y\":0," &
              "\"w\":2,\"h\":2},\"sourceSize\":{\"w\":2," &
              "\"h\":2}}]}",
              "{\"frames\":[{\"frame\":{\"x\":0,\"y\":0," &
              "\"w\":-1,\"h\":2}}]}",
              "not json at all"]:
    check(not IsAsepriteValid(
      LoadAsepriteFromMemory(bad, sheet)),
      "malformed JSON invalid, no crash")
  UnloadImage(sheet)

echo "== fuzz: truncations and mutations never crash =="
block:
  var data = header(4, 4, 32, 2)
  data.frame(100, @[layerChunk("bg"),
    layerChunk("fg", blend = 3),
    celChunk(0, 0, 0, 4, 4, solid(4, 4, 200, 100, 50, 255)),
    celChunk(1, 1, 1, 2, 2, solid(2, 2, 10, 20, 30, 128),
             compressed = true)])
  data.frame(100, @[celChunk(0, 0, 0, 4, 4,
                             solid(4, 4, 1, 2, 3, 255))])
  var survived = 0
  for cut in 0 ..< data.len:
    var sprite = LoadAsepriteFromMemory(data[0 ..< cut])
    if IsAsepriteValid(sprite): UnloadAseprite(sprite)
    inc survived
  check(survived == data.len,
        "every truncation survived (" & $data.len & ")")
  var seed = 123456789'u32
  proc rnd(): uint32 =
    seed = seed * 1664525 + 1013904223
    seed shr 16
  var mutations = 0
  for _ in 0 ..< 3000:
    var mutated = data
    for _ in 0 ..< 1 + int(rnd() mod 8):
      mutated[int(rnd() mod mutated.len.uint32)] =
        uint8(rnd() mod 256)
    var sprite = LoadAsepriteFromMemory(mutated)
    if IsAsepriteValid(sprite):
      # Exercise getters on whatever survived.
      discard GetAsepriteFrameCount(sprite)
      discard GetAsepriteTagCount(sprite)
      UnloadAseprite(sprite)
    inc mutations
  check(mutations == 3000, "3000 seeded mutations survived")
  for _ in 0 ..< 500:
    var garbage = newSeq[uint8](int(rnd() mod 512))
    for i in 0 ..< garbage.len:
      garbage[i] = uint8(rnd() mod 256)
    var sprite = LoadAsepriteFromMemory(garbage)
    if IsAsepriteValid(sprite): UnloadAseprite(sprite)
  check(true, "500 random garbage inputs survived")


echo "== audit regressions: JSON export shape =="
block:
  var sheet = GenImageColor(4, 1, Color(a: 0))
  for i in 0 ..< 4:
    ImageDrawPixel(sheet, i, 0, Color(r: uint8(i * 60), a: 255))
  proc fj(i: int): string =
    "{\"frame\":{\"x\":" & $i &
    ",\"y\":0,\"w\":1,\"h\":1},\"spriteSourceSize\":{\"x\":0," &
    "\"y\":0,\"w\":1,\"h\":1},\"sourceSize\":{\"w\":1,\"h\":1}," &
    "\"duration\":100}"
  # repeat as string (real Aseprite export), tag data/color
  let json = "{\"frames\":[" & fj(0) & "," & fj(1) & "]," &
    "\"meta\":{\"size\":{\"w\":4,\"h\":1},\"frameTags\":[{" &
    "\"name\":\"A\",\"from\":0,\"to\":1,\"direction\":" &
    "\"pingpong\",\"repeat\":\"2\",\"color\":\"#01020304\"," &
    "\"data\":\"note\"}]}}"
  var sprite = LoadAsepriteFromMemory(json, sheet)
  check(IsAsepriteValid(sprite), "repeat-string JSON loads")
  let tag = GetAsepriteTag(sprite, "A")
  check(tag.repeat == 2, "JSON repeat string parsed")
  check(tag.userData.text == "note" and tag.color.r == 1,
        "JSON tag data and color")
  UnloadAseprite(sprite)
  # null meta sections must not crash
  for bad in ["{\"frames\":[" & fj(0) &
              "],\"meta\":{\"frameTags\":null}}",
              "{\"frames\":[" & fj(0) &
              "],\"meta\":{\"layers\":\"x\"}}",
              "{\"frames\":[42]}"]:
    check(not IsAsepriteValid(
      LoadAsepriteFromMemory(bad, sheet)),
      "malformed meta section invalid, no crash")
  # hash insertion order preserved for {tag}_{tagframe} names
  let hash = "{\"frames\":{\"run_1.png\":" & fj(1) &
    ",\"idle_0.png\":" & fj(0) & ",\"run_0.png\":" & fj(2) &
    ",\"idle_1.png\":" & fj(3) & "},\"meta\":{}}"
  var hs = LoadAsepriteFromMemory(hash, sheet)
  check(IsAsepriteValid(hs) and
        pixelAt(hs, 0, 0, 0).r == 60 and
        pixelAt(hs, 1, 0, 0).r == 0,
        "hash insertion order preserved")
  UnloadAseprite(hs)
  # BOM tolerated
  var bs = LoadAsepriteFromMemory(
    "\xEF\xBB\xBF{\"frames\":[" & fj(0) & "]}", sheet)
  check(IsAsepriteValid(bs), "BOM JSON loads")
  UnloadAseprite(bs)
  UnloadImage(sheet)

echo ""
if failures > 0:
  echo "FAILED: ", failures, " of ", checks, " checks"
  quit(1)
echo "All ", checks, " aseprite checks passed"
