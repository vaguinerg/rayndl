## test_coreutils — coreutils checks (no window/GPU needed).
## Run: nim c -r tests/test_coreutils.nim
## Imports rayndl/coreutils directly until rayndl.nim re-exports it.

import std/[os, sets, strutils]
import rayndl/coreutils

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc toBytes(s: string): seq[uint8] =
  result = newSeq[uint8](s.len)
  if s.len > 0:
    copyMem(addr result[0], unsafeAddr s[0], s.len)

proc fromHex(s: string): seq[uint8] =
  result = @[]
  var i = 0
  while i + 1 < s.len:
    result.add parseHexInt(s[i .. i + 1]).uint8
    i += 2

proc md5Hex(data: string): string =
  for word in ComputeMD5(data):
    for shift in [0, 8, 16, 24]:
      result.add toHex(((word shr shift) and 0xFF).int, 2).toLowerAscii()

proc wordsHex[N: static int](words: array[N, uint32]): string =
  for word in words:
    result.add toHex(word.int64, 8).toLowerAscii()

SetTraceLogLevel(LOG_WARNING) # keep test output readable

# ------------------------------------------------------------ path utils
echo "== path utils =="
check(GetFileName("/a/b/c.txt") == "c.txt", "GetFileName")
check(GetFileName("c.txt") == "c.txt", "GetFileName bare")
check(GetFileName("a\\b\\c.txt") == "c.txt", "GetFileName backslash")
check(GetFileExtension("a/b.PNG") == ".PNG", "GetFileExtension")
check(GetFileExtension("archive.tar.gz") == ".gz",
      "GetFileExtension double")
check(GetFileExtension("noext") == "", "GetFileExtension none")
check(GetFileExtension(".hidden") == "", "GetFileExtension dotfile")
check(GetFileExtension("dir.with.dot/file") == "",
      "GetFileExtension dot in directory")
check(GetFileNameWithoutExt("/a/b/c.txt") == "c",
      "GetFileNameWithoutExt")
check(GetFileNameWithoutExt("archive.tar.gz") == "archive.tar",
      "GetFileNameWithoutExt double")
check(GetFileNameWithoutExt(".hidden") == ".hidden",
      "GetFileNameWithoutExt dotfile")
check(IsFileExtension("x.PNG", ".png"), "IsFileExtension case")
check(IsFileExtension("x.jpg", ".png;.jpg"), "IsFileExtension list")
check(not IsFileExtension("x.gif", ".png;.jpg"),
      "IsFileExtension negative")
check(GetDirectoryPath("/a/b/c.txt") == "/a/b", "GetDirectoryPath abs")
check(GetDirectoryPath("/c.txt") == "/", "GetDirectoryPath root")
check(GetDirectoryPath("a/b/c.txt") == "./a/b",
      "GetDirectoryPath relative")
check(GetDirectoryPath("c.txt") == "./", "GetDirectoryPath bare")
check(GetPrevDirectoryPath("/a/b") == "/a", "GetPrevDirectoryPath")
check(GetPrevDirectoryPath("/abc") == "/", "GetPrevDirectoryPath root")
check(GetPrevDirectoryPath("ab/cd") == "ab",
      "GetPrevDirectoryPath relative")
check(IsFileNameValid("file-name_1.txt"), "IsFileNameValid ok")
check(not IsFileNameValid("a/b.txt"), "IsFileNameValid slash")
check(not IsFileNameValid("..."), "IsFileNameValid all periods")
check(not IsFileNameValid("a<b"), "IsFileNameValid angle")
check(GetWorkingDirectory().len > 0, "GetWorkingDirectory")
check(GetApplicationDirectory().endsWith("/"),
      "GetApplicationDirectory trailing slash")

# ------------------------------------------------------------- file I/O
echo "== file roundtrip =="
let base = getTempDir() / ("rayndl_coreutils_test_" &
                           $getCurrentProcessId())
removeDir(base)
check(MakeDirectory(base / "sub" / "deep") == 0, "MakeDirectory nested")
check(DirectoryExists(base / "sub"), "DirectoryExists")
check(not DirectoryExists(base / "nope"), "DirectoryExists negative")

var allBytes = newSeq[uint8](256)
for i in 0 .. 255: allBytes[i] = i.uint8
check(SaveFileData(base / "data.bin", allBytes), "SaveFileData")
var dataSize = 0
var loaded = LoadFileData(base / "data.bin", dataSize)
check(loaded == allBytes and dataSize == 256, "LoadFileData roundtrip")
UnloadFileData(loaded)
check(loaded.len == 0, "UnloadFileData")
check(FileExists(base / "data.bin"), "FileExists")
check(IsPathFile(base / "data.bin"), "IsPathFile file")
check(not IsPathFile(base / "sub"), "IsPathFile directory")
check(GetFileLength(base / "data.bin") == 256, "GetFileLength")
check(GetFileModTime(base / "data.bin") > 0, "GetFileModTime")
check(LoadFileData(base / "missing.bin").len == 0,
      "LoadFileData missing")
check(not FileExists(base / "missing.bin"), "FileExists missing")

check(SaveFileText(base / "a.txt", "hello\nworld\n"), "SaveFileText")
var text = LoadFileText(base / "a.txt")
check(text == "hello\nworld\n", "LoadFileText roundtrip")
UnloadFileText(text)
check(text == "", "UnloadFileText")
check(SaveFileText(base / "b.png", "not really a png"), "SaveFileText b")
check(SaveFileText(base / "sub" / "c.png", "x"), "SaveFileText c")
check(SaveFileText(base / "sub" / "d.txt", "y"), "SaveFileText d")

check(ExportDataAsCode(toBytes("\x01\x02\xff"),
                       base / "my-data.h"), "ExportDataAsCode")
let code = LoadFileText(base / "my-data.h")
check("MY_DATA_DATA_SIZE     3" in code and "0x01" in code and
      "0xff" in code, "ExportDataAsCode content")

var dirFiles = LoadDirectoryFiles(base)
check(dirFiles.count == dirFiles.paths.len and
      dirFiles.count == 5, "LoadDirectoryFiles count") # data.bin a.txt
      # b.png my-data.h sub
UnloadDirectoryFiles(dirFiles)
check(dirFiles.count == 0, "UnloadDirectoryFiles")

let pngs = LoadDirectoryFilesEx(base, ".png", true)
check(pngs.count == 2, "LoadDirectoryFilesEx .png recursive")
let pngsFlat = LoadDirectoryFilesEx(base, ".png", false)
check(pngsFlat.count == 1, "LoadDirectoryFilesEx .png flat")
let dirsOnly = LoadDirectoryFilesEx(base, "DIR", true)
check(dirsOnly.count == 2, "LoadDirectoryFilesEx DIR recursive")
let everything = LoadDirectoryFilesEx(base, "", true)
check(everything.count == 8, "LoadDirectoryFilesEx empty filter")

let cwdBefore = GetWorkingDirectory()
check(ChangeDirectory(base), "ChangeDirectory")
check(GetWorkingDirectory() == base, "GetWorkingDirectory after change")
check(ChangeDirectory(cwdBefore), "ChangeDirectory back")
check(not ChangeDirectory(base / "nope"), "ChangeDirectory invalid")

# --------------------------------------------------------- dropped files
echo "== dropped files =="
check(not IsFileDropped(), "IsFileDropped initially false")
registerDroppedFile("/tmp/one.txt")
registerDroppedFile("/tmp/two.png")
check(IsFileDropped(), "IsFileDropped after register")
var dropped = LoadDroppedFiles()
check(dropped.count == 2 and dropped.paths[1] == "/tmp/two.png",
      "LoadDroppedFiles")
UnloadDroppedFiles(dropped)
check(dropped.count == 0 and not IsFileDropped(),
      "UnloadDroppedFiles clears internal list")

# ------------------------------------------------------------ compression
echo "== compression =="
let emptyComp = CompressData(newSeq[uint8]())
check(emptyComp.len > 0 and DecompressData(emptyComp).len == 0,
      "compress/decompress empty")
let abc = toBytes("abc")
let abcComp = CompressData(abc)
check(abcComp.len >= 2 and abcComp[0] == 0x78,
      "CompressData zlib header")
check(DecompressData(abcComp) == abc, "compress/decompress abc")
var repetitive = newSeq[uint8](100_000)
for i in 0 ..< repetitive.len:
  repetitive[i] = uint8((i div 100) mod 7)
let repComp = CompressData(repetitive)
check(repComp.len < repetitive.len div 10,
      "CompressData actually compresses")
check(DecompressData(repComp) == repetitive,
      "compress/decompress 100k repetitive")
var noisy = newSeq[uint8](10_000)
var lcg = 12345'u32
for i in 0 ..< noisy.len:
  lcg = lcg * 1664525'u32 + 1013904223'u32
  noisy[i] = uint8(lcg shr 24)
check(DecompressData(CompressData(noisy)) == noisy,
      "compress/decompress 10k noisy")
# Known zlib stream (python zlib.compress) and raw DEFLATE stream
# (same payload without zlib header/adler, as raylib 5.5 emits).
let hello = toBytes("hello hello hello hello world")
check(DecompressData(fromHex(
  "789ccb48cdc9c957c8c020cbf38b725200a38a0af9")) == hello,
  "DecompressData known zlib vector")
check(DecompressData(fromHex(
  "cb48cdc9c957c8c020cbf38b725200")) == hello,
  "DecompressData raw deflate vector")
check(DecompressData(toBytes("not compressed at all!!")).len == 0,
      "DecompressData corrupt input")
var compSize = 0
discard CompressData(abc, compSize)
check(compSize == abcComp.len, "CompressData size out-param")

# ---------------------------------------------------------------- base64
echo "== base64 =="
check(EncodeDataBase64(toBytes("")) == "", "base64 empty")
check(EncodeDataBase64(toBytes("f")) == "Zg==", "base64 f")
check(EncodeDataBase64(toBytes("fo")) == "Zm8=", "base64 fo")
check(EncodeDataBase64(toBytes("foo")) == "Zm9v", "base64 foo")
check(EncodeDataBase64(toBytes("foobar")) == "Zm9vYmFy",
      "base64 foobar")
check(DecodeDataBase64("Zm9vYmFy") == toBytes("foobar"),
      "base64 decode")
check(DecodeDataBase64("Zg==") == toBytes("f"), "base64 decode pad2")
check(DecodeDataBase64("Zm8") == toBytes("fo"),
      "base64 decode no padding")
check(DecodeDataBase64("Zm9v\n YmFy") == toBytes("foobar"),
      "base64 decode whitespace")
check(DecodeDataBase64("Zm9v!") .len == 0, "base64 decode invalid")
check(DecodeDataBase64(EncodeDataBase64(allBytes)) == allBytes,
      "base64 roundtrip all bytes")

# ---------------------------------------------------------------- hashes
echo "== hashes =="
check(ComputeCRC32("123456789") == 0xCBF43926'u32, "CRC32 check value")
check(ComputeCRC32("") == 0, "CRC32 empty")
check(md5Hex("") == "d41d8cd98f00b204e9800998ecf8427e", "MD5 empty")
check(md5Hex("abc") == "900150983cd24fb0d6963f7d28e17f72", "MD5 abc")
check(md5Hex("The quick brown fox jumps over the lazy dog") ==
      "9e107d9d372bb6826bd81d3542a419d6", "MD5 fox")
check(wordsHex(ComputeSHA1("")) ==
      "da39a3ee5e6b4b0d3255bfef95601890afd80709", "SHA1 empty")
check(wordsHex(ComputeSHA1("abc")) ==
      "a9993e364706816aba3e25717850c26c9cd0d89d", "SHA1 abc")
check(wordsHex(ComputeSHA1(
        "The quick brown fox jumps over the lazy dog")) ==
      "2fd4e1c67a2d28fced849ee1bb76e7391b93eb12", "SHA1 fox")
check(wordsHex(ComputeSHA256("")) ==
      "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
      "SHA256 empty")
check(wordsHex(ComputeSHA256("abc")) ==
      "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
      "SHA256 abc")
check(wordsHex(ComputeSHA256(
        "The quick brown fox jumps over the lazy dog")) ==
      "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592",
      "SHA256 fox")
let millionA = repeat('a', 1_000_000)
check(md5Hex(millionA) == "7707d6ae4e027c70eea2a935c2296f21",
      "MD5 million a")
check(wordsHex(ComputeSHA1(millionA)) ==
      "34aa973cd4c4daa4f61eeb2bdbad27316534016f", "SHA1 million a")
check(wordsHex(ComputeSHA256(millionA)) ==
      "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0",
      "SHA256 million a")

# ------------------------------------------------------- random / memory
echo "== random / memory =="
SetRandomSeed(42)
let firstRun = [GetRandomValue(1, 100), GetRandomValue(1, 100),
                GetRandomValue(-50, 50)]
SetRandomSeed(42)
check([GetRandomValue(1, 100), GetRandomValue(1, 100),
       GetRandomValue(-50, 50)] == firstRun,
      "SetRandomSeed reproducible")
var inRange = true
for _ in 0 ..< 10_000:
  let v = GetRandomValue(5, 7)
  if v < 5 or v > 7: inRange = false
check(inRange, "GetRandomValue range")
check(GetRandomValue(9, 9) == 9, "GetRandomValue single value")
check(GetRandomValue(10, 1) >= 1 and GetRandomValue(10, 1) <= 10,
      "GetRandomValue swapped bounds")
var sequence = LoadRandomSequence(10, 1, 10)
check(sequence.len == 10 and sequence.toHashSet().len == 10,
      "LoadRandomSequence unique full range")
UnloadRandomSequence(sequence)
check(sequence.len == 0, "UnloadRandomSequence")
check(LoadRandomSequence(11, 1, 10).len == 0,
      "LoadRandomSequence count exceeds range")
let bigSeq = LoadRandomSequence(100, 0, 1_000_000_000)
check(bigSeq.len == 100 and bigSeq.toHashSet().len == 100,
      "LoadRandomSequence sparse range")

let mem = MemAlloc(16)
check(mem != nil, "MemAlloc")
var memBytes = cast[ptr UncheckedArray[uint8]](mem)
var zeroed = true
for i in 0 ..< 16:
  if memBytes[i] != 0: zeroed = false
check(zeroed, "MemAlloc zero-initialized")
memBytes[0] = 0xAB
let mem2 = MemRealloc(mem, 64)
check(mem2 != nil and
      cast[ptr UncheckedArray[uint8]](mem2)[0] == 0xAB,
      "MemRealloc preserves data")
MemFree(mem2)
MemFree(nil)
check(true, "MemFree nil")

# --------------------------------------------------------------- TraceLog
echo "== TraceLog =="
var captured: seq[tuple[level: int, text: string]] = @[]
SetTraceLogCallback(proc (level: int, text: string) =
  captured.add (level, text))
SetTraceLogLevel(LOG_INFO)
TraceLog(LOG_DEBUG, "filtered out")
TraceLog(LOG_INFO, "value %i and %s", 42, "text")
TraceLog(LOG_WARNING, "100%% sure")
check(captured.len == 2, "TraceLog level filtering")
check(captured[0].level == LOG_INFO.ord and
      captured[0].text == "value 42 and text", "TraceLog formatting")
check(captured[1].text == "100% sure", "TraceLog %% escape")
SetTraceLogCallback(nil)
# Backend log.txt hook: TraceLog also reaches the file writer.
var fileLines: seq[string] = @[]
traceLogFileHook = proc(msg: string) = fileLines.add msg
TraceLog(LOG_WARNING, "to file %i", 7)
check(fileLines.len == 1 and fileLines[0] == "WARNING: to file 7",
      "TraceLog reaches log file hook")
traceLogFileHook = nil
SetTraceLogLevel(LOG_WARNING)

# ------------------------------------------------------------- automation
echo "== automation =="
var events = LoadAutomationEventList("")
check(events.capacity == MAX_AUTOMATION_EVENTS and events.count == 0,
      "LoadAutomationEventList empty")
SetAutomationEventList(events)
SetAutomationEventBaseFrame(0)
recordAutomationEvent(INPUT_KEY_DOWN, 65) # not recording yet: dropped
check(events.count == 0, "recordAutomationEvent before start")
StartAutomationEventRecording()
check(IsAutomationEventRecording(), "StartAutomationEventRecording")
automationFrameTick() # frame 1
recordAutomationEvent(INPUT_KEY_DOWN, 65)
automationFrameTick() # frame 2
recordAutomationEvent(INPUT_MOUSE_POSITION, 100, 200)
recordAutomationEvent(ACTION_SETTARGETFPS, 60)
StopAutomationEventRecording()
check(not IsAutomationEventRecording(), "StopAutomationEventRecording")
check(events.count == 3 and events.events[0].frame == 1 and
      events.events[0].`type` == INPUT_KEY_DOWN.ord and
      events.events[1].params == [100, 200, 0, 0],
      "automation recording")

let raePath = base / "events.rae"
check(ExportAutomationEventList(events, raePath),
      "ExportAutomationEventList")
let raeText = LoadFileText(raePath)
check("c 3" in raeText and
      "e 1 2 65 0 0 0 // Event: INPUT_KEY_DOWN" in raeText,
      "ExportAutomationEventList format")
var loadedEvents = LoadAutomationEventList(raePath)
check(loadedEvents.count == 3 and
      loadedEvents.events == events.events,
      "automation export/load roundtrip")
check(LoadAutomationEventList(base / "missing.rae").count == 0,
      "LoadAutomationEventList missing file")

var played: seq[AutomationEvent] = @[]
registerAutomationEventHandler(proc (event: AutomationEvent) =
  played.add event)
PlayAutomationEvent(loadedEvents.events[0])
check(played.len == 1 and played[0].params[0] == 65,
      "PlayAutomationEvent dispatch")
playAutomationEventsForFrame(loadedEvents, 2)
check(played.len == 3, "playAutomationEventsForFrame")
StartAutomationEventRecording()
PlayAutomationEvent(loadedEvents.events[0])
check(played.len == 3, "PlayAutomationEvent no-op while recording")
StopAutomationEventRecording()
clearAutomationEventHandlers()
UnloadAutomationEventList(loadedEvents)
check(loadedEvents.count == 0, "UnloadAutomationEventList")
UnloadAutomationEventList(events)

removeDir(base)
echo ""
echo $checks & " checks, " & $failures & " failures"
if failures > 0:
  quit(QuitFailure)
echo "ALL OK"
