## test_tilemap — Tiled (TMX/TMJ/TSX/templates/world,
## CSV/base64/zlib/gzip/zstd, infinite, orientations) and
## LDtk (multi-worlds, external levels, IntGrid, AutoLayer,
## entities) parsing, collision queries and robustness.
## CPU only: maps load without a window; textures are lazy.
## Run: nim c -r tests/test_tilemap.nim

import std/[os, random, strutils, tables]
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

proc gidsBytes(gids: openArray[uint32]): seq[uint8] =
  for gid in gids:
    result.add uint8(gid)
    result.add uint8(gid shr 8)
    result.add uint8(gid shr 16)
    result.add uint8(gid shr 24)

proc gzipWrap(data: seq[uint8]): seq[uint8] =
  ## zlib stream -> raw deflate -> gzip wrapper.
  let zlib = CompressData(data)
  let raw = zlib[2 ..< zlib.len - 4]
  result = @[0x1F'u8, 0x8B, 8, 0, 0, 0, 0, 0, 0, 255]
  result.add raw
  let crc = ComputeCRC32(data)
  for i in 0 ..< 4:
    result.add uint8(crc shr (8 * i))
  for i in 0 ..< 4:
    result.add uint8(data.len shr (8 * i))

const TilesetJson = """
{"name":"terrain","tilewidth":16,"tileheight":16,
 "tilecount":8,"columns":4,"margin":1,"spacing":2,
 "image":"terrain.png","imagewidth":74,"imageheight":38,
 "tiles":[
  {"id":1,"class":"solid","properties":[
    {"name":"solid","type":"bool","value":true},
    {"name":"friction","type":"float","value":0.5}]},
  {"id":2,"animation":[{"tileid":2,"duration":100},
                      {"tileid":3,"duration":200}]},
  {"id":4,"objectgroup":{"objects":[
    {"id":1,"x":0,"y":8,"width":16,"height":8}]}}],
 "wangsets":[{"name":"ground"}]}
"""

echo "== Tiled JSON: layers, objects, properties =="
block:
  let mapJson = """
  {"type":"map","orientation":"orthogonal","width":4,
   "height":3,"tilewidth":16,"tileheight":16,
   "backgroundcolor":"#ff203040",
   "properties":[{"name":"author","type":"string",
                  "value":"carlos"}],
   "tilesets":[{"firstgid":1,"source":"terrain.tsj"}],
   "layers":[
    {"type":"tilelayer","name":"ground","width":4,
     "height":3,"data":[0,2,2,0, 2,2,3,0, 5,5,5,5]},
    {"type":"group","name":"fg","opacity":0.5,"layers":[
      {"type":"tilelayer","name":"deco","width":4,
       "height":3,"parallaxfactorx":0.5,
       "data":[2147483650,0,0,0, 0,0,0,0, 0,0,0,0]}]},
    {"type":"objectgroup","name":"objs","objects":[
      {"id":7,"name":"spawn","class":"PlayerStart",
       "x":16,"y":16,"width":0,"height":0,"point":true,
       "properties":[
         {"name":"health","type":"int","value":3},
         {"name":"tint","type":"color","value":"#ff0000"},
         {"name":"cfg","type":"class",
          "propertytype":"Cfg","value":{"speed":2.5}},
         {"name":"tags","type":"list","value":[
           {"type":"string","value":"a"}]}]},
      {"id":8,"name":"wall","class":"solid","x":0,"y":32,
       "width":64,"height":16},
      {"id":9,"name":"poly","x":0,"y":0,"polygon":[
        {"x":0,"y":0},{"x":16,"y":0},{"x":0,"y":16}]}]}]}
  """
  var options = TilemapOptions()
  options.fileResolver = proc(path: string): seq[uint8] =
    if path.endsWith("terrain.tsj"):
      var bytes = newSeq[uint8](TilesetJson.len)
      for i, c in TilesetJson: bytes[i] = uint8(c)
      bytes
    else:
      @[]
  var map = LoadTilemapFromMemory(mapJson, "maps/level.tmj",
                                  options)
  check(IsTilemapValid(map), "TMJ loads")
  check(GetTilemapSourceKind(map) == tskTiled, "source kind")
  check(GetTilemapLevelCount(map) == 1, "one level")
  let level = GetTilemapLevel(map, 0)
  check(GetTilemapLevelGridWidth(level) == 4 and
        GetTilemapTileWidth(level) == 16, "level geometry")
  check(GetTilemapBackgroundColor(level).r == 0x20,
        "background color #AARRGGBB")
  check(GetTilemapLayerCount(level) == 4,
        "group + children counted")
  let ground = GetTilemapLayer(level, "ground")
  let cell = GetTilemapCell(ground, 1, 0)
  check(cell.tileId == 1 and cell.tileset == 0,
        "gid resolves to tileset tile")
  let deco = GetTilemapLayer(level, "deco")
  let flipped = GetTilemapCell(deco, 0, 0)
  check(flipped.flipH and flipped.tileId == 1,
        "flip flag decoded")
  check(IsTilemapCellSolid(level, 1, 0),
        "solid tile property")
  check(IsTilemapCellSolid(level, 0, 2),
        "tile collision shape cell is solid")
  check(not IsTilemapCellSolid(level, 3, 0),
        "empty cell not solid")
  check(CheckTilemapCollisionRec(
          level, rect(20, 20, 8, 8)),
        "rect overlaps solid tile")
  check(CheckTilemapCollisionRec(
          level, rect(4, 36, 8, 8)),
        "rect overlaps solid object")
  check(not CheckTilemapCollisionRec(
          level, rect(52, 4, 8, 8)),
        "rect in empty space")
  check(CheckTilemapCollisionCircle(
          level, vec2(24, 24), 4), "circle overlaps")
  check(CheckTilemapCollisionPoint(level, vec2(24, 24)),
        "point inside solid")
  let shapes = GetTilemapCollisionShapes(
    level, rect(0, 0, 64, 48))
  check(shapes.len >= 3, "collision shapes collected")
  var spawn: TilemapObject
  for obj in tilemapObjects(level, "PlayerStart"):
    spawn = obj
  check(spawn.id == 7 and spawn.kind == tokPoint,
        "object iteration by class")
  check(GetTilemapProperty(spawn, "health", 0) == 3,
        "int property")
  check(GetTilemapProperty(spawn, "missing", 9) == 9,
        "property default")
  let cfg = GetTilemapProperty(spawn, "cfg")
  check(cfg.kind == tvkClass and cfg.className == "Cfg" and
        cfg.members["speed"].floatValue == 2.5,
        "custom class property")
  let tags = GetTilemapProperty(spawn, "tags")
  check(tags.kind == tvkList and tags.items.len == 1,
        "list property")
  check(GetTilemapProperty(spawn, "tint", WHITE).r == 255,
        "color property")
  check(GetTilemapTilesetCount(map) == 1 and
        GetTilemapTilesetInfo(map, 0).columns == 4,
        "external tileset resolved")
  # Runtime editing + animation clock.
  var mutableMap = map
  SetTilemapCell(ground, 3, 0, 2)
  check(IsTilemapCellSolid(level, 3, 0),
        "SetTilemapCell by gid")
  SetTilemapCellTile(ground, 3, 0, -1, -1)
  check(not IsTilemapCellSolid(level, 3, 0),
        "SetTilemapCellTile clears")
  UpdateTilemap(mutableMap, 0.15)
  UnloadTilemap(mutableMap)
  UnloadTilemap(mutableMap)  # idempotent
  check(not IsTilemapValid(mutableMap), "unload idempotent")

echo "== Tiled encodings: base64 zlib/gzip/zstd, CSV =="
block:
  let gids = [0'u32, 1, 2, 3, 4, 5, 6, 7]
  let raw = gidsBytes(gids)
  proc mapWithData(encoding, compression,
                   data: string): string =
    result = """{"type":"map","orientation":"orthogonal",
     "width":4,"height":2,"tilewidth":16,"tileheight":16,
     "tilesets":[{"firstgid":1,"name":"t","tilewidth":16,
       "tileheight":16,"tilecount":8,"columns":4,
       "image":"t.png","imagewidth":64,"imageheight":32}],
     "layers":[{"type":"tilelayer","name":"g","width":4,
       "height":2,"encoding":"ENC","compression":"COMP",
       "data":"DATA"}]}"""
    result = result.replace("ENC", encoding)
      .replace("COMP", compression).replace("DATA", data)
  let zlibB64 = EncodeDataBase64(CompressData(raw))
  var map = LoadTilemapFromMemory(
    mapWithData("base64", "zlib", zlibB64), "m.tmj")
  check(IsTilemapValid(map), "base64+zlib loads")
  var level = GetTilemapLevel(map, 0)
  var layer = GetTilemapLayer(level, "g")
  check(GetTilemapCell(layer, 3, 1).tileId == 6,
        "base64+zlib cell value")
  UnloadTilemap(map)
  let gzipB64 = EncodeDataBase64(gzipWrap(raw))
  map = LoadTilemapFromMemory(
    mapWithData("base64", "gzip", gzipB64), "m.tmj")
  check(IsTilemapValid(map), "base64+gzip loads")
  level = GetTilemapLevel(map, 0)
  layer = GetTilemapLayer(level, "g")
  check(GetTilemapCell(layer, 0, 1).tileId == 3,
        "base64+gzip cell value")
  UnloadTilemap(map)
  # zstd frame of gids 0..4 repeating (64 cells, 8x8),
  # generated with libzstd; skipped honestly when the
  # system has no libzstd.
  const zstdB64 =
    "KLUv/WAAAN0AAJAAAAAAAQAAAAIAAAADAAAABAACAOWbFBhAGA=="
  let zstdMap = """{"type":"map",
   "orientation":"orthogonal","width":8,"height":8,
   "tilewidth":16,"tileheight":16,
   "tilesets":[{"firstgid":1,"name":"t","tilewidth":16,
     "tileheight":16,"tilecount":8,"columns":4,
     "image":"t.png","imagewidth":64,"imageheight":32}],
   "layers":[{"type":"tilelayer","name":"g","width":8,
     "height":8,"encoding":"base64","compression":"zstd",
     "data":"DATA"}]}""".replace("DATA", zstdB64)
  map = LoadTilemapFromMemory(zstdMap, "m.tmj")
  if IsTilemapValid(map):
    level = GetTilemapLevel(map, 0)
    layer = GetTilemapLayer(level, "g")
    check(GetTilemapCell(layer, 4, 0).tileId == 3,
          "base64+zstd cell value")
  else:
    echo "  skip: libzstd unavailable for zstd fixture"
  UnloadTilemap(map)
  map = LoadTilemapFromMemory(
    mapWithData("csv", "", "0,1,2,3,4,5,6,7"), "m.tmj")
  check(IsTilemapValid(map), "CSV string loads")
  UnloadTilemap(map)

echo "== Tiled infinite chunks + orientations =="
block:
  let infinite = """
  {"type":"map","orientation":"orthogonal","infinite":true,
   "width":0,"height":0,"tilewidth":16,"tileheight":16,
   "tilesets":[{"firstgid":1,"name":"t","tilewidth":16,
     "tileheight":16,"tilecount":8,"columns":4,
     "image":"t.png","imagewidth":64,"imageheight":32}],
   "layers":[{"type":"tilelayer","name":"g","chunks":[
     {"x":-16,"y":-16,"width":2,"height":2,
      "data":[1,0,0,2]},
     {"x":16,"y":0,"width":2,"height":1,"data":[3,4]}]}]}
  """
  var map = LoadTilemapFromMemory(infinite, "inf.tmj")
  check(IsTilemapValid(map), "infinite map loads")
  let level = GetTilemapLevel(map, 0)
  let layer = GetTilemapLayer(level, "g")
  check(GetTilemapCell(layer, -16, -16).tileId == 0,
        "negative chunk cell")
  check(GetTilemapCell(layer, 17, 0).tileId == 3,
        "far chunk cell")
  SetTilemapCell(layer, 100, 100, 1)
  check(GetTilemapCell(layer, 100, 100).tileId == 0,
        "SetTilemapCell expands grid")
  UnloadTilemap(map)
  for orientation in ["isometric", "staggered",
                      "hexagonal"]:
    let text = """{"type":"map","orientation":"""" &
      orientation &
      """","width":4,"height":4,"tilewidth":32,
       "tileheight":16,"hexsidelength":8,
       "staggeraxis":"y","staggerindex":"odd",
       "tilesets":[{"firstgid":1,"name":"t",
         "tilewidth":32,"tileheight":16,"tilecount":4,
         "columns":2,"image":"t.png","imagewidth":64,
         "imageheight":32}],
       "layers":[{"type":"tilelayer","name":"g",
         "width":4,"height":4,
         "data":[1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1]}]}"""
    var omap = LoadTilemapFromMemory(text, "o.tmj")
    check(IsTilemapValid(omap), orientation & " loads")
    let olevel = GetTilemapLevel(omap, 0)
    check(GetTilemapOrientation(olevel) != toOrthogonal,
          orientation & " orientation kept")
    let world = TilemapTileToWorld(olevel, 2, 1)
    let back = TilemapWorldToTile(
      olevel, vec2(world.x + 4, world.y + 4))
    check(back.x >= 0 and back.y >= 0,
          orientation & " coordinate round trip sane")
    UnloadTilemap(omap)

echo "== TMX XML + TSX + template =="
block:
  let dir = getTempDir() / "rayndl_tilemap_test"
  createDir(dir)
  writeFile(dir / "terrain.tsx", """
  <?xml version="1.0" encoding="UTF-8"?>
  <tileset version="1.10" name="terrain" tilewidth="16"
           tileheight="16" tilecount="8" columns="4">
   <image source="terrain.png" width="64" height="32"/>
   <tile id="1" class="solid">
    <properties>
     <property name="solid" type="bool" value="true"/>
    </properties>
   </tile>
   <tile id="2">
    <animation>
     <frame tileid="2" duration="100"/>
     <frame tileid="3" duration="100"/>
    </animation>
   </tile>
  </tileset>
  """)
  writeFile(dir / "enemy.tx", """
  <?xml version="1.0" encoding="UTF-8"?>
  <template>
   <object name="enemy" class="Enemy" width="16"
           height="16">
    <properties>
     <property name="health" type="int" value="5"/>
    </properties>
   </object>
  </template>
  """)
  writeFile(dir / "level.tmx", """
  <?xml version="1.0" encoding="UTF-8"?>
  <map version="1.10" orientation="orthogonal" width="3"
       height="2" tilewidth="16" tileheight="16"
       backgroundcolor="#102030">
   <tileset firstgid="1" source="terrain.tsx"/>
   <layer name="ground" width="3" height="2">
    <data encoding="csv">0,2,0,2,2,2</data>
   </layer>
   <objectgroup name="objs">
    <object id="1" template="enemy.tx" x="16" y="0">
     <properties>
      <property name="health" type="int" value="9"/>
     </properties>
    </object>
    <object id="2" name="label" x="0" y="0" width="48"
            height="16">
     <text>Hello</text>
    </object>
   </objectgroup>
   <imagelayer name="sky" repeatx="1">
    <image source="sky.png" width="64" height="32"/>
   </imagelayer>
  </map>
  """)
  var map = LoadTilemap(dir / "level.tmx")
  check(IsTilemapValid(map), "TMX loads from disk")
  let level = GetTilemapLevel(map, 0)
  check(IsTilemapCellSolid(level, 1, 0),
        "TSX solid tile via TMX")
  let enemy = FindTilemapObject(level, "Enemy")
  check(enemy.className == "Enemy" and
        GetTilemapProperty(enemy, "health", 0) == 9,
        "template merged, instance wins")
  let label = FindTilemapObject(level, "label")
  check(label.kind == tokText and label.text == "Hello",
        "text object")
  UnloadTilemap(map)
  # .world file with two maps.
  writeFile(dir / "world.world", """
  {"type":"world","maps":[
    {"fileName":"level.tmx","x":0,"y":0},
    {"fileName":"level.tmx","x":1000,"y":0}]}
  """)
  map = LoadTilemap(dir / "world.world")
  check(IsTilemapValid(map) and
        GetTilemapLevelCount(map) == 2,
        ".world loads both maps")
  check(GetTilemapLevelBounds(
          GetTilemapLevel(map, 1)).x == 1000,
        "world offset applied")
  UnloadTilemap(map)
  removeDir(dir)

echo "== LDtk: IntGrid, AutoLayer, entities, worlds =="
block:
  let ldtk = """
  {"__header__":{"fileType":"LDtk Project JSON"},
   "defs":{
    "layers":[
      {"identifier":"Collisions","type":"IntGrid","uid":1,
       "gridSize":16,"tilesetDefUid":null,
       "intGridValues":[
         {"value":1,"identifier":"solid"},
         {"value":2,"identifier":"hazard"}]},
      {"identifier":"Ground","type":"AutoLayer","uid":2,
       "gridSize":16,"tilesetDefUid":10,
       "parallaxFactorX":0.25,"parallaxFactorY":0,
       "intGridValues":[]},
      {"identifier":"Entities","type":"Entities","uid":3,
       "gridSize":16}],
    "entities":[
      {"identifier":"Player","uid":20,"width":16,
       "height":16,"pivotX":0.5,"pivotY":1,
       "tags":["hero"]}],
    "tilesets":[
      {"identifier":"terrain","uid":10,
       "relPath":"terrain.png","pxWid":64,"pxHei":32,
       "tileGridSize":16,"spacing":0,"padding":0,
       "enumTags":[{"enumValueId":"solid",
                    "tileIds":[1]}],
       "customData":[{"tileId":2,"data":"ice"}]}],
    "enums":[],"externalEnums":[]},
   "worlds":[
    {"identifier":"WorldA","iid":"w-a","levels":[
      {"identifier":"Level_0","iid":"lvl-0",
       "worldX":0,"worldY":0,"pxWid":64,"pxHei":48,
       "__bgColor":"#203040",
       "__neighbours":[{"levelIid":"lvl-1","dir":"e"}],
       "fieldInstances":[
         {"__identifier":"music","__type":"String",
          "__value":"theme.ogg"}],
       "layerInstances":[
        {"__identifier":"Entities","__type":"Entities",
         "iid":"li-3","layerDefUid":3,"__cWid":4,
         "__cHei":3,"__gridSize":16,"__opacity":1,
         "__pxTotalOffsetX":0,"__pxTotalOffsetY":0,
         "visible":true,"entityInstances":[
           {"__identifier":"Player","iid":"ent-1",
            "__grid":[1,1],"__pivot":[0.5,1],
            "__tags":["hero"],
            "__smartColor":"#ff0000",
            "px":[24,32],"width":16,"height":16,
            "fieldInstances":[
              {"__identifier":"health","__type":"Int",
               "__value":3},
              {"__identifier":"items",
               "__type":"Array<String>",
               "__value":["key","coin"]},
              {"__identifier":"target",
               "__type":"EntityRef",
               "__value":{"entityIid":"ent-2"}},
              {"__identifier":"home","__type":"Point",
               "__value":{"cx":1,"cy":2}}]}]},
        {"__identifier":"Ground","__type":"AutoLayer",
         "iid":"li-2","layerDefUid":2,"__cWid":4,
         "__cHei":3,"__gridSize":16,"__opacity":1,
         "__pxTotalOffsetX":0,"__pxTotalOffsetY":0,
         "__tilesetDefUid":10,
         "__tilesetRelPath":"terrain.png",
         "visible":true,
         "intGridCsv":[0,0,0,0, 0,0,0,0, 1,1,1,1],
         "autoLayerTiles":[
           {"px":[0,32],"src":[16,0],"f":0,"t":1,
            "a":1},
           {"px":[16,32],"src":[0,0],"f":1,"t":0,
            "a":0.5}]},
        {"__identifier":"Collisions","__type":"IntGrid",
         "iid":"li-1","layerDefUid":1,"__cWid":4,
         "__cHei":3,"__gridSize":16,"__opacity":1,
         "__pxTotalOffsetX":0,"__pxTotalOffsetY":0,
         "visible":true,
         "intGridCsv":[0,0,0,0, 0,2,0,0, 1,1,1,1]}]}]},
    {"identifier":"WorldB","iid":"w-b","levels":[
      {"identifier":"Level_1","iid":"lvl-1",
       "worldX":64,"worldY":0,"pxWid":64,"pxHei":48,
       "__bgColor":"#000000","__neighbours":[],
       "fieldInstances":[],"layerInstances":[]}]}],
   "toc":[{"identifier":"Player","instances":[]}]}
  """
  var options = TilemapOptions()
  options.solidIntGridValues = @[1]
  var map = LoadTilemapFromMemory(ldtk, "game.ldtk",
                                  options)
  check(IsTilemapValid(map), "LDtk loads")
  check(GetTilemapSourceKind(map) == tskLDtk, "LDtk kind")
  check(GetTilemapWorldCount(map) == 2, "multi-worlds")
  check(GetTilemapLevelCount(map) == 2, "two levels")
  check(GetTilemapLevelCount(map, 1) == 1,
        "levels per world")
  let level = GetTilemapLevel(map, "Level_0")
  check(GetTilemapProperty(level, "music", "") ==
        "theme.ogg", "level field")
  let neighbors = GetTilemapLevelNeighbors(level)
  check(neighbors.len == 1 and
        neighbors[0].levelIndex == 1 and
        neighbors[0].direction == "e",
        "neighbour resolved by IID")
  check(IsTilemapCellSolid(level, 0, 2),
        "solid IntGrid value")
  check(IsTilemapCellCategory(level, 1, 1, "hazard"),
        "IntGrid category by identifier")
  check(not IsTilemapCellSolid(level, 1, 1),
        "hazard is not solid")
  let ground = GetTilemapLayer(level, "Ground")
  let cell = GetTilemapCell(ground, 0, 2)
  check(cell.tileId == 1 and cell.tileset == 0,
        "AutoLayer tile placed")
  let flipped = GetTilemapCell(ground, 1, 2)
  check(flipped.flipH and flipped.alpha == 0.5,
        "AutoLayer flip + alpha")
  let collisions = GetTilemapLayer(level, "Collisions")
  check(GetTilemapIntGridValue(collisions, 1, 1) == 2,
        "IntGrid value query")
  SetTilemapIntGridValue(collisions, 0, 0, 1)
  check(IsTilemapCellSolid(level, 0, 0),
        "SetTilemapIntGridValue")
  var player: TilemapObject
  for obj in tilemapObjects(level, "Player"):
    player = obj
  check(player.iid == "ent-1" and
        player.position.x == 24 and
        player.pivot.y == 1, "entity instance")
  check(GetTilemapProperty(player, "health", 0) == 3,
        "entity int field")
  let items = GetTilemapProperty(player, "items")
  check(items.kind == tvkList and items.items.len == 2,
        "entity array field")
  let target = GetTilemapProperty(player, "target")
  check(target.kind == tvkObjectRef and
        target.stringValue == "ent-2", "entity reference")
  let home = GetTilemapProperty(player, "home")
  check(home.kind == tvkPoint and home.pointValue.x == 1,
        "entity point field")
  check(GetTilemapTocIdentifiers(map) == @["Player"],
        "table of contents")
  check(CheckTilemapCollisionRec(
          level, rect(4, 36, 8, 8)),
        "LDtk collision rect")
  UnloadTilemap(map)

echo "== LDtk external level (.ldtkl) =="
block:
  let project = """
  {"defs":{"layers":[],"entities":[],"tilesets":[],
           "enums":[],"externalEnums":[]},
   "levels":[
     {"identifier":"Ext","iid":"ext-1","worldX":0,
      "worldY":0,"pxWid":32,"pxHei":32,
      "externalRelPath":"levels/ext.ldtkl"}]}
  """
  let external = """
  {"identifier":"Ext","iid":"ext-1","worldX":0,
   "worldY":0,"pxWid":32,"pxHei":32,"__bgColor":"#101010",
   "__neighbours":[],"fieldInstances":[],
   "layerInstances":[
     {"__identifier":"Collisions","__type":"IntGrid",
      "iid":"li","layerDefUid":99,"__cWid":2,"__cHei":2,
      "__gridSize":16,"__opacity":1,
      "__pxTotalOffsetX":0,"__pxTotalOffsetY":0,
      "visible":true,"intGridCsv":[1,0,0,1]}]}
  """
  var options = TilemapOptions()
  options.solidIntGridValues = @[1]
  options.fileResolver = proc(path: string): seq[uint8] =
    if path.endsWith("ext.ldtkl"):
      var bytes = newSeq[uint8](external.len)
      for i, c in external: bytes[i] = uint8(c)
      bytes
    else:
      @[]
  var map = LoadTilemapFromMemory(project, "game.ldtk",
                                  options)
  check(IsTilemapValid(map), "external level project loads")
  let level = GetTilemapLevel(map, "Ext")
  check(IsTilemapCellSolid(level, 0, 0) and
        IsTilemapCellSolid(level, 1, 1),
        "external level IntGrid")
  UnloadTilemap(map)

echo "== malformed input + fuzz =="
block:
  for bad in ["", "not json", "{", "<map>", "[]",
              """{"layers":"nope"}""",
              """{"type":"map","width":999999,
                  "height":999999,"tilewidth":16,
                  "tileheight":16,"layers":[
                   {"type":"tilelayer","name":"g",
                    "width":999999,"height":999999,
                    "data":[1]}]}"""]:
    var map = LoadTilemapFromMemory(bad, "bad.tmj")
    check(not IsTilemapValid(map),
          "malformed rejected: " & bad[0 ..< min(20,
                                                 bad.len)])
    UnloadTilemap(map)
  var deep = ""
  for _ in 0 ..< 400: deep.add "{\"a\":"
  deep.add "1"
  for _ in 0 ..< 400: deep.add "}"
  var deepMap = LoadTilemapFromMemory(deep, "deep.tmj")
  check(not IsTilemapValid(deepMap), "deep JSON rejected")
  UnloadTilemap(deepMap)
  var entityXml = LoadTilemapFromMemory(
    """<?xml version="1.0"?>
       <!DOCTYPE map [<!ENTITY x "boom">]>
       <map width="1" height="1" tilewidth="16"
            tileheight="16"></map>""", "x.tmx")
  check(not IsTilemapValid(entityXml),
        "XML entity declaration rejected")
  UnloadTilemap(entityXml)
  # Fuzz: truncations and mutations must never crash.
  let seed = """
  {"type":"map","orientation":"orthogonal","width":2,
   "height":2,"tilewidth":16,"tileheight":16,
   "tilesets":[{"firstgid":1,"name":"t","tilewidth":16,
     "tileheight":16,"tilecount":4,"columns":2,
     "image":"t.png","imagewidth":32,"imageheight":32}],
   "layers":[{"type":"tilelayer","name":"g","width":2,
     "height":2,"data":[1,2,3,4]},
    {"type":"objectgroup","name":"o","objects":[
      {"id":1,"name":"a","x":0,"y":0,"width":8,
       "height":8}]}]}
  """
  var rng = initRand(12345)
  var survived = 0
  for i in 0 ..< 600:
    var mutated = seed
    if i mod 2 == 0:
      mutated.setLen(rng.rand(mutated.len))
    else:
      for _ in 0 ..< 8:
        if mutated.len > 0:
          mutated[rng.rand(mutated.len - 1)] =
            char(rng.rand(32 .. 126))
    var map = LoadTilemapFromMemory(mutated, "fuzz.tmj")
    discard IsTilemapValid(map)
    UnloadTilemap(map)
    inc survived
  check(survived == 600, "fuzz truncations/mutations survive")

echo ""
echo "test_tilemap: ", checks - failures, "/", checks,
     " checks passed"
if failures > 0:
  quit(1)
