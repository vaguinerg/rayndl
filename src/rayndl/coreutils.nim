## coreutils.nim — raylib "core" utilities: file system / paths,
## compression & encoding, hashes, automation events and misc
## (TraceLog, MemAlloc, random, OpenURL). Same command names and
## semantics as raylib 5.5, with C buffers adapted to Nim idioms:
## `seq[uint8]` / `string` / `seq[string]` instead of malloc'd
## pointers, so the Unload* commands simply clear the value.
##
## Integration with the main loop (input.nim / window.nim), wired:
##
## * Dropped files: pollEvents calls `clearDroppedFiles()` on
##   EVENT_DROP_BEGIN and `registerDroppedFile()` on each
##   EVENT_DROP_FILE, so IsFileDropped() / LoadDroppedFiles() work
##   as in raylib; UnloadDroppedFiles() clears the internal list.
## * Automation recording: pollEvents calls `automationFrameTick()`
##   once per poll and `recordAutomationEvent()` for every
##   translated input/window event (keys, mouse, touch, gamepad,
##   gestures, close/resize/maximize/minimize; SetTargetFPS and
##   TakeScreenshot record their ACTION_* events from window.nim).
##   Recording only appends while StartAutomationEventRecording()
##   is active and a list is set with SetAutomationEventList().
## * Automation playback: input.nim and window.nim register
##   handlers with `registerAutomationEventHandler()` that apply
##   events to the real input/window state (keys, mouse, touch,
##   virtual gamepad, gesture, close/maximize/minimize/resize,
##   screenshot, SetTargetFPS). PlayAutomationEvent() dispatches to
##   every registered handler (and is a no-op while recording, as
##   in raylib). Play events from the update part of the frame
##   (after EndDrawing's poll, before the next one), as raylib's
##   automation example does, so pressed/released state is visible
##   that frame.
## * Random: InitWindow seeds with the current time, as raylib
##   does; call SetRandomSeed() after InitWindow for deterministic
##   sequences. Before InitWindow the generator uses a fixed seed.
## * File callbacks: SetLoadFileDataCallback() and friends (below)
##   replace the file IO behind LoadFileData/SaveFileData/
##   LoadFileText/SaveFileText, and therefore also behind callers
##   built on them (ExportAutomationEventList, ExportFontAsCode).
##   Loaders that read files directly (LoadImage, LoadFontEx, ...)
##   do not consult the callbacks.
##
## Compression format: CompressData produces a zlib stream
## (miniz tdefl, vendored in vendor/, MIT — see
## vendor/miniz_LICENSE.txt), matching raylib's documented DEFLATE
## behaviour and older miniz-based raylib versions. Note raylib
## 5.5 itself emits *raw* DEFLATE (sdefl/sinfl); DecompressData
## therefore auto-detects and accepts both zlib and raw DEFLATE
## streams, so data compressed by either implementation loads.

import std/[algorithm, bitops, os, sets, strutils, times]
import sdl3

{.compile: "vendor/miniz_impl.c".}

# ------------------------------------------------------------ miniz FFI
proc mzCompressBound(sourceLen: culong): culong
  {.importc: "mz_compressBound", cdecl.}
proc mzCompress(dest: ptr uint8, destLen: ptr culong,
                source: ptr uint8, sourceLen: culong): cint
  {.importc: "mz_compress", cdecl.}
proc tinflDecompressMemToHeap(source: pointer, sourceLen: csize_t,
                              outLen: ptr csize_t, flags: cint): pointer
  {.importc: "tinfl_decompress_mem_to_heap", cdecl.}
proc mzFree(p: pointer) {.importc: "mz_free", cdecl.}

# ------------------------------------------------------------- TraceLog
type
  TraceLogLevel* = enum
    LOG_ALL = 0
    LOG_TRACE
    LOG_DEBUG
    LOG_INFO
    LOG_WARNING
    LOG_ERROR
    LOG_FATAL
    LOG_NONE

  TraceLogCallback* = proc (logLevel: int, text: string) {.closure.}
    ## Custom trace log sink; receives the fully formatted message
    ## (without the "INFO: " style prefix). Set with
    ## SetTraceLogCallback(); pass nil to restore stdout logging.

var
  traceLogLevel = LOG_INFO.ord
  traceLogCallback: TraceLogCallback
  traceLogFileHook*: proc(msg: string) {.closure.}
    ## Internal: backend registers its log.txt writer here so
    ## TraceLog messages also land in the app log file (on
    ## Android: Android/data/<package>/files/log.txt), not only
    ## on stdout/logcat. Set by InitWindow; nil before that.

proc SetTraceLogLevel*(logLevel: int) =
  ## Set the current threshold (minimum) log level.
  traceLogLevel = logLevel
proc SetTraceLogLevel*(logLevel: TraceLogLevel) =
  SetTraceLogLevel(logLevel.ord)

proc SetTraceLogCallback*(callback: TraceLogCallback) =
  ## Set custom trace log callback (nil restores the default).
  traceLogCallback = callback

proc formatLogText(text: string, args: openArray[string]): string =
  ## Minimal printf-style substitution: %d %i %u %f %s %c %x %% and
  ## width/precision forms like %02.03f (the value is substituted
  ## as-is; no padding is applied).
  result = newStringOfCap(text.len + 32)
  var i = 0
  var argIdx = 0
  while i < text.len:
    if text[i] != '%' or i + 1 >= text.len:
      result.add text[i]
      inc i
      continue
    if text[i + 1] == '%':
      result.add '%'
      i += 2
      continue
    var j = i + 1
    while j < text.len and text[j] in {'0'..'9', '.', '-', '+',
                                       '#', 'l', 'h'}:
      inc j
    if j < text.len and text[j] in {'d', 'i', 'u', 'f', 's', 'c',
                                    'x', 'X', 'e', 'g', 'p'}:
      if argIdx < args.len:
        result.add args[argIdx]
        inc argIdx
      i = j + 1
    else:
      result.add text[i]
      inc i

proc TraceLog*(logLevel: int, text: string,
               args: varargs[string, `$`]) =
  ## Show trace log messages (LOG_DEBUG, LOG_INFO, LOG_WARNING,
  ## LOG_ERROR...). Extra arguments fill printf-style % placeholders.
  ## Messages below the SetTraceLogLevel() threshold are dropped.
  ## After InitWindow, messages are also appended to rayndl's
  ## log.txt (see traceLogFileHook), so they survive a crash on
  ## Android where stdout is not visible to the user.
  ## LOG_FATAL prints and exits with failure, as in raylib (unless a
  ## custom callback is set, mirroring raylib's early return).
  if logLevel < traceLogLevel: return
  let msg = formatLogText(text, args)
  if traceLogCallback != nil:
    traceLogCallback(logLevel, msg)
    return
  let prefix = case logLevel
    of LOG_TRACE.ord: "TRACE: "
    of LOG_DEBUG.ord: "DEBUG: "
    of LOG_INFO.ord: "INFO: "
    of LOG_WARNING.ord: "WARNING: "
    of LOG_ERROR.ord: "ERROR: "
    of LOG_FATAL.ord: "FATAL: "
    else: ""
  echo prefix & msg
  if traceLogFileHook != nil:
    traceLogFileHook(prefix & msg)
  if logLevel == LOG_FATAL.ord:
    quit(QuitFailure)

proc TraceLog*(logLevel: TraceLogLevel, text: string,
               args: varargs[string, `$`]) =
  TraceLog(logLevel.ord, text, args)

# ------------------------------------------------------------ MemAlloc
proc cCalloc(nmemb, size: csize_t): pointer
  {.importc: "calloc", header: "<stdlib.h>".}
proc cRealloc(p: pointer, size: csize_t): pointer
  {.importc: "realloc", header: "<stdlib.h>".}
proc cFree(p: pointer) {.importc: "free", header: "<stdlib.h>".}

proc MemAlloc*(size: int): pointer =
  ## Internal memory allocator (zero-initialized, like raylib).
  ## Free with MemFree(). Interoperable with C malloc/free.
  if size <= 0: return cCalloc(1, 1)
  cCalloc(1, size.csize_t)

proc MemRealloc*(p: pointer, size: int): pointer =
  ## Internal memory reallocator.
  if size <= 0:
    cFree(p)
    return nil
  cRealloc(p, size.csize_t)

proc MemFree*(p: pointer) =
  ## Internal memory free (nil is a no-op).
  if p != nil: cFree(p)

# ---------------------------------------------------------------- misc
proc OpenURL*(url: string) =
  ## Open URL with default system browser (if available), via
  ## SDL_OpenURL.
  discard sdl3.openURL(url.cstring)

# --------------------------------------------------------------- random
# xoshiro256** seeded through splitmix64: fast, good quality, and
# GetRandomValue() is unbiased over the whole inclusive range
# (unlike raylib's rand() % range).
var rngState: array[4, uint64]

proc splitmix64(state: var uint64): uint64 =
  state += 0x9E3779B97F4A7C15'u64
  result = state
  result = (result xor (result shr 30)) * 0xBF58476D1CE4E5B9'u64
  result = (result xor (result shr 27)) * 0x94D049BB133111EB'u64
  result = result xor (result shr 31)

proc SetRandomSeed*(seed: int) =
  ## Set the seed for the random number generator.
  var s = seed.uint64 + 0x2545F4914F6CDD1D'u64
  for i in 0 .. 3:
    rngState[i] = splitmix64(s)
  if rngState == [0'u64, 0, 0, 0]: rngState[0] = 1

SetRandomSeed(1) # deterministic until the app seeds (see header)

proc nextRandom64(): uint64 =
  result = rotateLeftBits(rngState[1] * 5, 7) * 9
  let t = rngState[1] shl 17
  rngState[2] = rngState[2] xor rngState[0]
  rngState[3] = rngState[3] xor rngState[1]
  rngState[1] = rngState[1] xor rngState[2]
  rngState[0] = rngState[0] xor rngState[3]
  rngState[2] = rngState[2] xor t
  rngState[3] = rotateLeftBits(rngState[3], 45)

proc nextBelow(n: uint64): uint64 =
  ## Uniform value in [0, n); n must be > 0.
  let threshold = (0'u64 - n) mod n
  while true:
    let x = nextRandom64()
    if x >= threshold:
      return x mod n

proc GetRandomValue*(min, max: int): int =
  ## Get a random value between min and max (both included).
  var lo = min
  var hi = max
  if lo > hi: swap(lo, hi)
  let span = hi.uint64 - lo.uint64 + 1 # wraps to 0 only for full range
  if span == 0:
    return cast[int](nextRandom64())
  lo + nextBelow(span).int

proc LoadRandomSequence*(count, min, max: int): seq[int] =
  ## Load random values sequence, no values repeated, min and max
  ## included. Returns an empty sequence if count exceeds the range
  ## size (raylib returns NULL there).
  result = @[]
  if count <= 0: return
  var lo = min
  var hi = max
  if lo > hi: swap(lo, hi)
  let span = hi.uint64 - lo.uint64 + 1
  if span != 0 and count.uint64 > span: return
  if span != 0 and span <= 10_000_000'u64:
    # Partial Fisher-Yates over the materialized range.
    var pool = newSeq[int](span.int)
    for i in 0 ..< span.int: pool[i] = lo + i
    for i in 0 ..< count:
      let j = i + nextBelow((span.int - i).uint64).int
      swap(pool[i], pool[j])
      result.add pool[i]
  else:
    var seen = initHashSet[int]()
    while result.len < count:
      let v = GetRandomValue(lo, hi)
      if v notin seen:
        seen.incl v
        result.add v

proc UnloadRandomSequence*(sequence: var seq[int]) =
  ## Unload random values sequence.
  sequence = @[]

# --------------------------------------------------------- file loading
type
  LoadFileDataCallback* = proc (fileName: string): seq[uint8] {.closure.}
    ## Custom file binary data loader (raylib LoadFileDataCallback,
    ## with Nim types). Return an empty sequence on failure.
  SaveFileDataCallback* = proc (fileName: string,
                                data: openArray[uint8]): bool {.closure.}
    ## Custom file binary data saver. Return true on success.
  LoadFileTextCallback* = proc (fileName: string): string {.closure.}
    ## Custom file text data loader. Return "" on failure.
  SaveFileTextCallback* = proc (fileName, text: string): bool {.closure.}
    ## Custom file text data saver. Return true on success.

var
  loadFileDataCallback: LoadFileDataCallback
  saveFileDataCallback: SaveFileDataCallback
  loadFileTextCallback: LoadFileTextCallback
  saveFileTextCallback: SaveFileTextCallback

proc SetLoadFileDataCallback*(callback: LoadFileDataCallback) =
  ## Set custom file binary data loader, used by LoadFileData()
  ## instead of reading the file system. Pass nil to restore the
  ## default loader. The callback must not call LoadFileData()
  ## itself (that would recurse, as in raylib).
  loadFileDataCallback = callback

proc SetSaveFileDataCallback*(callback: SaveFileDataCallback) =
  ## Set custom file binary data saver, used by SaveFileData()
  ## instead of writing to the file system. Pass nil to restore
  ## the default saver.
  saveFileDataCallback = callback

proc SetLoadFileTextCallback*(callback: LoadFileTextCallback) =
  ## Set custom file text data loader, used by LoadFileText()
  ## instead of reading the file system. Pass nil to restore the
  ## default loader.
  loadFileTextCallback = callback

proc SetSaveFileTextCallback*(callback: SaveFileTextCallback) =
  ## Set custom file text data saver, used by SaveFileText()
  ## instead of writing to the file system. Pass nil to restore
  ## the default saver.
  saveFileTextCallback = callback

proc LoadFileData*(fileName: string): seq[uint8] =
  ## Load file data as byte array (read). Empty sequence on failure
  ## (or for an empty file; check FileExists() to tell them apart).
  ## Uses the SetLoadFileDataCallback() loader when one is set.
  if loadFileDataCallback != nil:
    return loadFileDataCallback(fileName)
  result = @[]
  try:
    let text = readFile(fileName)
    result = newSeq[uint8](text.len)
    if text.len > 0:
      copyMem(addr result[0], unsafeAddr text[0], text.len)
  except IOError, OSError:
    TraceLog(LOG_WARNING, "FILEIO: [%s] Failed to open file", fileName)

proc LoadFileData*(fileName: string, dataSize: var int): seq[uint8] =
  result = LoadFileData(fileName)
  dataSize = result.len

proc UnloadFileData*(data: var seq[uint8]) =
  ## Unload file data allocated by LoadFileData().
  data = @[]

proc SaveFileData*(fileName: string, data: openArray[uint8]): bool =
  ## Save data to file from byte array (write), returns true on
  ## success. Uses the SetSaveFileDataCallback() saver when set.
  if saveFileDataCallback != nil:
    return saveFileDataCallback(fileName, data)
  try:
    var f = open(fileName, fmWrite)
    defer: f.close()
    if data.len > 0:
      if f.writeBuffer(unsafeAddr data[0], data.len) != data.len:
        TraceLog(LOG_WARNING, "FILEIO: [%s] File partially written",
                 fileName)
        return false
    true
  except IOError, OSError:
    TraceLog(LOG_WARNING, "FILEIO: [%s] Failed to open file", fileName)
    false

proc LoadFileText*(fileName: string): string =
  ## Load text data from file (read). Empty string on failure (or
  ## for an empty file). Uses the SetLoadFileTextCallback() loader
  ## when one is set.
  if loadFileTextCallback != nil:
    return loadFileTextCallback(fileName)
  try:
    readFile(fileName)
  except IOError, OSError:
    TraceLog(LOG_WARNING, "FILEIO: [%s] Failed to open text file",
             fileName)
    ""

proc UnloadFileText*(text: var string) =
  ## Unload file text data allocated by LoadFileText().
  text = ""

proc SaveFileText*(fileName, text: string): bool =
  ## Save text data to file (write), returns true on success.
  ## Uses the SetSaveFileTextCallback() saver when one is set.
  if saveFileTextCallback != nil:
    return saveFileTextCallback(fileName, text)
  try:
    writeFile(fileName, text)
    true
  except IOError, OSError:
    TraceLog(LOG_WARNING, "FILEIO: [%s] Failed to open text file",
             fileName)
    false

# ------------------------------------------------------------ path utils
proc lastSepIndex(path: string): int =
  result = -1
  for i, c in path:
    if c == '/' or c == '\\': result = i

proc GetFileName*(filePath: string): string =
  ## Get filename for a path string.
  let i = lastSepIndex(filePath)
  if i < 0: filePath else: filePath[i + 1 .. ^1]

proc GetFileExtension*(fileName: string): string =
  ## Get extension for a filename string (includes dot: '.png').
  ## Empty string when there is none. Unlike raylib (which searches
  ## the whole path), a dot in a directory component does not count.
  let name = GetFileName(fileName)
  let dot = name.rfind('.')
  if dot <= 0: "" else: name[dot .. ^1]

proc GetFileNameWithoutExt*(filePath: string): string =
  ## Get filename string without extension.
  let name = GetFileName(filePath)
  let dot = name.rfind('.')
  if dot <= 0: name else: name[0 ..< dot]

proc IsFileExtension*(fileName, ext: string): bool =
  ## Check file extension (including point: .png, .wav). Not
  ## case-sensitive; `ext` may list several extensions separated by
  ## ';' (".png;.jpg"), and the leading dot is optional.
  let fileExt = GetFileExtension(fileName).toLowerAscii()
  if fileExt.len == 0 or ext.len == 0: return false
  for part in ext.split(';'):
    var e = part.strip().toLowerAscii()
    if e.len == 0: continue
    if e[0] != '.': e = "." & e
    if fileExt == e: return true
  false

proc GetDirectoryPath*(filePath: string): string =
  ## Get full path for a given fileName with path. Mirrors raylib:
  ## relative paths are prefixed with "./" ("dir/file.txt" ->
  ## "./dir", "file.txt" -> "./"), "/file.txt" -> "/".
  if filePath.len == 0: return "./"
  let isAbsolute = filePath[0] == '/' or filePath[0] == '\\' or
    (filePath.len > 1 and filePath[1] == ':')
  let slash = lastSepIndex(filePath)
  if slash < 0:
    return if isAbsolute: filePath else: "./"
  if slash == 0:
    return filePath[0 .. 0]
  result = filePath[0 ..< slash]
  if not isAbsolute:
    result = "./" & result

proc GetPrevDirectoryPath*(dirPath: string): string =
  ## Get previous directory path for a given path.
  ## "/a/b" -> "/a", "/abc" -> "/", "ab/cd" -> "ab"; paths of
  ## length <= 3 are returned unchanged (raylib behaviour).
  if dirPath.len <= 3: return dirPath
  for i in countdown(dirPath.len - 1, 0):
    if dirPath[i] == '/' or dirPath[i] == '\\':
      var cut = i
      if (i == 2 and dirPath[1] == ':') or i == 0: inc cut
      return dirPath[0 ..< cut]
  dirPath

proc GetWorkingDirectory*(): string =
  ## Get current working directory.
  try: getCurrentDir()
  except OSError: ""

proc GetApplicationDirectory*(): string =
  ## Get the directory of the running application (with trailing
  ## separator, as in raylib).
  let dir = getAppDir()
  if dir.len == 0: "./"
  elif dir[^1] == '/' or dir[^1] == '\\': dir
  else: dir & "/"

proc FileExists*(fileName: string): bool =
  ## Check if file exists (raylib uses access(F_OK), so directories
  ## also return true; use IsPathFile() to require a regular file).
  fileName.len > 0 and (fileExists(fileName) or dirExists(fileName))

proc DirectoryExists*(dirPath: string): bool =
  ## Check if a directory path exists.
  dirPath.len > 0 and dirExists(dirPath)

proc IsPathFile*(path: string): bool =
  ## Check if a given path is a file or a directory.
  try:
    getFileInfo(path).kind in {pcFile, pcLinkToFile}
  except OSError:
    false

proc GetFileLength*(fileName: string): int =
  ## Get file length in bytes (0 on failure).
  try: getFileSize(fileName).int
  except OSError: 0

proc GetFileModTime*(fileName: string): int64 =
  ## Get file modification time (last write time, Unix seconds;
  ## 0 on failure).
  try: getLastModificationTime(fileName).toUnix()
  except OSError: 0

proc MakeDirectory*(dirPath: string): int =
  ## Create directories (including full path requested), returns 0
  ## on success.
  if dirPath.len == 0: return 1
  if dirExists(dirPath): return 0
  try:
    createDir(dirPath)
    if dirExists(dirPath): 0 else: 1
  except OSError:
    1

proc ChangeDirectory*(dir: string): bool =
  ## Change working directory, return true on success.
  try:
    setCurrentDir(dir)
    true
  except OSError:
    TraceLog(LOG_WARNING, "SYSTEM: Failed to change to directory: %s",
             dir)
    false

proc IsFileNameValid*(fileName: string): bool =
  ## Check if fileName is valid for the platform/OS (raylib rules:
  ## no <>:"/\|?*, no control characters, not all periods).
  if fileName.len == 0: return true # raylib: NULL/empty is "valid"
  var allPeriods = true
  for c in fileName:
    if c in {'<', '>', ':', '"', '/', '\\', '|', '?', '*'}:
      return false
    if c.uint8 < 32: return false
    if c != '.': allPeriods = false
  not allPeriods

proc ExportDataAsCode*(data: openArray[uint8],
                       fileName: string): bool =
  ## Export data to code (.h), returns true on success. Same format
  ## as raylib's exporter: <NAME>_DATA_SIZE define plus a static
  ## unsigned char array, 20 bytes per line.
  var varName = GetFileNameWithoutExt(fileName).toUpperAscii()
  for i in 0 ..< varName.len:
    if varName[i] notin {'A'..'Z', '0'..'9', '_'}:
      varName[i] = '_'
  if varName.len == 0: varName = "DATA"
  if varName[0] in {'0'..'9'}: varName = "_" & varName
  var txt = newStringOfCap(data.len * 6 + 1024)
  txt.add "////////////////////////////////////////////////////////////////////////////////////////\n"
  txt.add "//                                                                                    //\n"
  txt.add "// DataAsCode exporter v1.0 - Raw data exported as an array of bytes                  //\n"
  txt.add "//                                                                                    //\n"
  txt.add "// more info and bugs-report:  github.com/raysan5/raylib                              //\n"
  txt.add "// feedback and support:       ray[at]raylib.com                                      //\n"
  txt.add "//                                                                                    //\n"
  txt.add "// Copyright (c) 2022-2024 Ramon Santamaria (@raysan5)                                //\n"
  txt.add "//                                                                                    //\n"
  txt.add "////////////////////////////////////////////////////////////////////////////////////////\n\n"
  txt.add "#define " & varName & "_DATA_SIZE     " & $data.len & "\n\n"
  txt.add "static unsigned char " & varName & "_DATA[" & varName &
          "_DATA_SIZE] = { "
  if data.len == 0:
    txt.add "0 };\n"
  else:
    for i in 0 ..< data.len - 1:
      txt.add "0x" & data[i].int.toHex(2).toLowerAscii()
      txt.add(if i mod 20 == 0 and i > 0: ",\n" else: ", ")
    txt.add "0x" & data[^1].int.toHex(2).toLowerAscii() & " };\n"
  result = SaveFileText(fileName, txt)
  if result:
    TraceLog(LOG_INFO, "FILEIO: [%s] Data as code exported successfully",
             fileName)
  else:
    TraceLog(LOG_WARNING, "FILEIO: [%s] Failed to export data as code",
             fileName)

# ------------------------------------------------------- directory files
type
  FilePathList* = object
    ## raylib FilePathList, with seq[string] instead of char**.
    ## `count` always equals paths.len; `capacity` is kept for API
    ## compatibility and also equals paths.len after a load.
    capacity*: int
    count*: int
    paths*: seq[string]

proc makeFilePathList(paths: seq[string]): FilePathList =
  FilePathList(capacity: paths.len, count: paths.len, paths: paths)

proc scanDirectory(basePath: string, exts: seq[string],
                   includeDirs, filterActive, scanSubdirs: bool,
                   acc: var seq[string]) =
  try:
    for kind, path in walkDir(basePath):
      let isDir = kind == pcDir
      let isFile = kind in {pcFile, pcLinkToFile}
      if isFile:
        if not filterActive or
            (exts.len > 0 and IsFileExtension(path, exts.join(";"))):
          acc.add path
      elif isDir or kind == pcLinkToDir:
        if includeDirs or not filterActive:
          acc.add path
        if scanSubdirs and isDir: # do not follow symlinked dirs
          scanDirectory(path, exts, includeDirs, filterActive, true,
                        acc)
  except OSError:
    TraceLog(LOG_WARNING, "FILEIO: Directory cannot be opened (%s)",
             basePath)

proc LoadDirectoryFiles*(dirPath: string): FilePathList =
  ## Load directory filepaths (files and directories, no recursion,
  ## base path prepended, sorted for determinism — raylib returns
  ## readdir order).
  var paths: seq[string] = @[]
  if dirExists(dirPath):
    scanDirectory(dirPath, @[], false, false, false, paths)
    paths.sort()
  else:
    TraceLog(LOG_WARNING, "FILEIO: Failed to open requested directory")
  makeFilePathList(paths)

proc LoadDirectoryFilesEx*(basePath, filter: string,
                           scanSubdirs: bool): FilePathList =
  ## Load directory filepaths with extension filtering and recursive
  ## directory scan. `filter` lists extensions separated by ';'
  ## (".png;.jpg"); include 'DIR' in the filter to also list
  ## directories. An empty filter lists everything (files, plus
  ## directories). Results are sorted.
  var paths: seq[string] = @[]
  if dirExists(basePath):
    var exts: seq[string] = @[]
    var includeDirs = false
    for part in filter.split(';'):
      let token = part.strip()
      if token.len == 0: continue
      if token.toUpperAscii() == "DIR":
        includeDirs = true
      else:
        var e = token
        if e.startsWith("*."): e = e[1 .. ^1]
        elif e[0] != '.': e = "." & e
        exts.add e
    let filterActive = filter.strip().len > 0
    scanDirectory(basePath, exts, includeDirs, filterActive,
                  scanSubdirs, paths)
    paths.sort()
  else:
    TraceLog(LOG_WARNING, "FILEIO: Directory cannot be opened (%s)",
             basePath)
  makeFilePathList(paths)

proc UnloadDirectoryFiles*(files: var FilePathList) =
  ## Unload filepaths.
  files = FilePathList()

# --------------------------------------------------------- dropped files
var droppedFilePaths: seq[string]

proc registerDroppedFile*(path: string) =
  ## Internal: the event loop calls this for every SDL
  ## EVENT_DROP_FILE (after clearDroppedFiles() on
  ## EVENT_DROP_BEGIN). See the module header.
  if path.len > 0:
    droppedFilePaths.add path

proc clearDroppedFiles*() =
  ## Internal: reset the dropped-files list (EVENT_DROP_BEGIN).
  droppedFilePaths = @[]

proc IsFileDropped*(): bool =
  ## Check if a file has been dropped into window.
  droppedFilePaths.len > 0

proc LoadDroppedFiles*(): FilePathList =
  ## Load dropped filepaths.
  makeFilePathList(droppedFilePaths)

proc UnloadDroppedFiles*(files: var FilePathList) =
  ## Unload dropped filepaths (also clears the internal list, as in
  ## raylib).
  files = FilePathList()
  droppedFilePaths = @[]

# ------------------------------------------------- compression / encoding
proc CompressData*(data: openArray[uint8]): seq[uint8] =
  ## Compress data (DEFLATE algorithm, zlib stream via miniz).
  ## Empty sequence on failure.
  let bound = mzCompressBound(data.len.culong).int
  result = newSeq[uint8](bound)
  var destLen = bound.culong
  let src = if data.len > 0: unsafeAddr data[0] else: nil
  let status = mzCompress(addr result[0], addr destLen, src,
                          data.len.culong)
  if status != 0:
    TraceLog(LOG_WARNING, "SYSTEM: Compress data failed (%i)",
             status.int)
    return @[]
  result.setLen(destLen.int)
  TraceLog(LOG_INFO, "SYSTEM: Compress data: Original size: %i -> Comp. size: %i",
           data.len, result.len)

proc CompressData*(data: openArray[uint8],
                   compDataSize: var int): seq[uint8] =
  result = CompressData(data)
  compDataSize = result.len

proc DecompressData*(compData: openArray[uint8]): seq[uint8] =
  ## Decompress data (DEFLATE algorithm). Accepts both zlib streams
  ## (what CompressData produces) and raw DEFLATE streams (what
  ## raylib 5.5's CompressData produces). Empty sequence on failure.
  result = @[]
  if compData.len == 0: return
  if compData.len >= 2 and compData[0] == 0x1F and
      compData[1] == 0x8B:
    TraceLog(LOG_WARNING,
             "SYSTEM: Decompress data: gzip streams are not supported")
    return
  let isZlib = compData.len >= 2 and (compData[0] and 0x0F) == 8 and
    (((compData[0].int shl 8) or compData[1].int) mod 31) == 0
  var outLen: csize_t
  let flags: cint = if isZlib: 1 else: 0 # TINFL_FLAG_PARSE_ZLIB_HEADER
  let p = tinflDecompressMemToHeap(unsafeAddr compData[0],
                                   compData.len.csize_t,
                                   addr outLen, flags)
  if p == nil:
    TraceLog(LOG_WARNING, "SYSTEM: Decompress data failed")
    return
  result = newSeq[uint8](outLen.int)
  if outLen > 0:
    copyMem(addr result[0], p, outLen.int)
  mzFree(p)
  TraceLog(LOG_INFO, "SYSTEM: Decompress data: Comp. size: %i -> Original size: %i",
           compData.len, result.len)

proc DecompressData*(compData: openArray[uint8],
                     dataSize: var int): seq[uint8] =
  result = DecompressData(compData)
  dataSize = result.len

const base64Alphabet =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

proc EncodeDataBase64*(data: openArray[uint8]): string =
  ## Encode data to Base64 string (standard alphabet, '=' padding).
  result = newStringOfCap(4 * ((data.len + 2) div 3))
  var i = 0
  while i < data.len:
    let a = data[i].int
    let b = if i + 1 < data.len: data[i + 1].int else: 0
    let c = if i + 2 < data.len: data[i + 2].int else: 0
    let triple = (a shl 16) or (b shl 8) or c
    result.add base64Alphabet[(triple shr 18) and 0x3F]
    result.add base64Alphabet[(triple shr 12) and 0x3F]
    result.add(if i + 1 < data.len:
                 base64Alphabet[(triple shr 6) and 0x3F] else: '=')
    result.add(if i + 2 < data.len:
                 base64Alphabet[triple and 0x3F] else: '=')
    i += 3

proc EncodeDataBase64*(data: openArray[uint8],
                       outputSize: var int): string =
  result = EncodeDataBase64(data)
  outputSize = result.len

proc DecodeDataBase64*(data: string): seq[uint8] =
  ## Decode Base64 string data. Whitespace is ignored and padding
  ## may be omitted; an invalid character yields an empty sequence.
  var vals: seq[int] = @[]
  for ch in data:
    if ch in {' ', '\t', '\r', '\n'}: continue
    if ch == '=': break
    let v = base64Alphabet.find(ch)
    if v < 0:
      TraceLog(LOG_WARNING, "SYSTEM: Decode Base64: invalid character")
      return @[]
    vals.add v
  if vals.len mod 4 == 1:
    TraceLog(LOG_WARNING, "SYSTEM: Decode Base64: invalid length")
    return @[]
  result = newSeqOfCap[uint8](vals.len * 3 div 4)
  var i = 0
  while i + 4 <= vals.len:
    let triple = (vals[i] shl 18) or (vals[i + 1] shl 12) or
                 (vals[i + 2] shl 6) or vals[i + 3]
    result.add uint8(triple shr 16)
    result.add uint8(triple shr 8)
    result.add uint8(triple)
    i += 4
  let rem = vals.len - i
  if rem == 2:
    result.add uint8((vals[i] shl 2) or (vals[i + 1] shr 4))
  elif rem == 3:
    let triple = (vals[i] shl 18) or (vals[i + 1] shl 12) or
                 (vals[i + 2] shl 6)
    result.add uint8(triple shr 16)
    result.add uint8(triple shr 8)

proc DecodeDataBase64*(data: string, outputSize: var int): seq[uint8] =
  result = DecodeDataBase64(data)
  outputSize = result.len

# ---------------------------------------------------------------- hashes
# Own implementations (no external crypto dependency), verified
# against the standard test vectors in tests/test_coreutils.nim.

proc ComputeCRC32*(data: openArray[uint8]): uint32 =
  ## Compute CRC32 hash code (IEEE 802.3, as in raylib/zlib).
  var table {.global.}: array[256, uint32]
  var tableReady {.global.}: bool
  if not tableReady:
    for n in 0 .. 255:
      var c = n.uint32
      for _ in 0 .. 7:
        c = if (c and 1) != 0: 0xEDB88320'u32 xor (c shr 1)
            else: c shr 1
      table[n] = c
    tableReady = true
  result = 0xFFFFFFFF'u32
  for b in data:
    result = table[(result xor b.uint32) and 0xFF] xor (result shr 8)
  result = result xor 0xFFFFFFFF'u32

proc bytesOf(s: string): seq[uint8] =
  result = newSeq[uint8](s.len)
  if s.len > 0:
    copyMem(addr result[0], unsafeAddr s[0], s.len)

proc ComputeCRC32*(data: string): uint32 = ComputeCRC32(bytesOf(data))

proc padMessage(data: openArray[uint8], littleEndianLen: bool):
    seq[uint8] =
  ## MD5/SHA padding: 0x80, zeros to 56 mod 64, 64-bit bit length.
  let bitLen = data.len.uint64 * 8
  result = @data
  result.add 0x80'u8
  while result.len mod 64 != 56:
    result.add 0'u8
  for i in 0 .. 7:
    let shift = if littleEndianLen: i * 8 else: (7 - i) * 8
    result.add uint8(bitLen shr shift)

proc ComputeMD5*(data: openArray[uint8]): array[4, uint32] =
  ## Compute MD5 hash code. Returns the four state words exactly as
  ## raylib's static int[4]: the hex digest is each word written
  ## little-endian (e.g. MD5("abc") starts 0x98500190 -> "90015098").
  const shifts: array[64, int] = [
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21]
  const k: array[64, uint32] = [
    0xd76aa478'u32, 0xe8c7b756'u32, 0x242070db'u32, 0xc1bdceee'u32,
    0xf57c0faf'u32, 0x4787c62a'u32, 0xa8304613'u32, 0xfd469501'u32,
    0x698098d8'u32, 0x8b44f7af'u32, 0xffff5bb1'u32, 0x895cd7be'u32,
    0x6b901122'u32, 0xfd987193'u32, 0xa679438e'u32, 0x49b40821'u32,
    0xf61e2562'u32, 0xc040b340'u32, 0x265e5a51'u32, 0xe9b6c7aa'u32,
    0xd62f105d'u32, 0x02441453'u32, 0xd8a1e681'u32, 0xe7d3fbc8'u32,
    0x21e1cde6'u32, 0xc33707d6'u32, 0xf4d50d87'u32, 0x455a14ed'u32,
    0xa9e3e905'u32, 0xfcefa3f8'u32, 0x676f02d9'u32, 0x8d2a4c8a'u32,
    0xfffa3942'u32, 0x8771f681'u32, 0x6d9d6122'u32, 0xfde5380c'u32,
    0xa4beea44'u32, 0x4bdecfa9'u32, 0xf6bb4b60'u32, 0xbebfbc70'u32,
    0x289b7ec6'u32, 0xeaa127fa'u32, 0xd4ef3085'u32, 0x04881d05'u32,
    0xd9d4d039'u32, 0xe6db99e5'u32, 0x1fa27cf8'u32, 0xc4ac5665'u32,
    0xf4292244'u32, 0x432aff97'u32, 0xab9423a7'u32, 0xfc93a039'u32,
    0x655b59c3'u32, 0x8f0ccc92'u32, 0xffeff47d'u32, 0x85845dd1'u32,
    0x6fa87e4f'u32, 0xfe2ce6e0'u32, 0xa3014314'u32, 0x4e0811a1'u32,
    0xf7537e82'u32, 0xbd3af235'u32, 0x2ad7d2bb'u32, 0xeb86d391'u32]
  result = [0x67452301'u32, 0xefcdab89'u32, 0x98badcfe'u32,
            0x10325476'u32]
  let msg = padMessage(data, littleEndianLen = true)
  var offset = 0
  while offset < msg.len:
    var w: array[16, uint32]
    for i in 0 .. 15:
      let j = offset + i * 4
      w[i] = msg[j].uint32 or (msg[j + 1].uint32 shl 8) or
             (msg[j + 2].uint32 shl 16) or (msg[j + 3].uint32 shl 24)
    var (a, b, c, d) = (result[0], result[1], result[2], result[3])
    for i in 0 .. 63:
      var f: uint32
      var g: int
      if i < 16:
        f = (b and c) or ((not b) and d); g = i
      elif i < 32:
        f = (d and b) or ((not d) and c); g = (5 * i + 1) mod 16
      elif i < 48:
        f = b xor c xor d; g = (3 * i + 5) mod 16
      else:
        f = c xor (b or (not d)); g = (7 * i) mod 16
      let tmp = d
      d = c
      c = b
      b = b + rotateLeftBits(a + f + k[i] + w[g], shifts[i])
      a = tmp
    result[0] += a; result[1] += b; result[2] += c; result[3] += d
    offset += 64

proc ComputeMD5*(data: string): array[4, uint32] =
  ComputeMD5(bytesOf(data))

proc ComputeSHA1*(data: openArray[uint8]): array[5, uint32] =
  ## Compute SHA1 hash code (five big-endian state words, as in
  ## raylib's static int[5]; hex digest is the words in order).
  result = [0x67452301'u32, 0xEFCDAB89'u32, 0x98BADCFE'u32,
            0x10325476'u32, 0xC3D2E1F0'u32]
  let msg = padMessage(data, littleEndianLen = false)
  var offset = 0
  while offset < msg.len:
    var w: array[80, uint32]
    for i in 0 .. 15:
      let j = offset + i * 4
      w[i] = (msg[j].uint32 shl 24) or (msg[j + 1].uint32 shl 16) or
             (msg[j + 2].uint32 shl 8) or msg[j + 3].uint32
    for i in 16 .. 79:
      w[i] = rotateLeftBits(
        w[i - 3] xor w[i - 8] xor w[i - 14] xor w[i - 16], 1)
    var (a, b, c, d, e) =
      (result[0], result[1], result[2], result[3], result[4])
    for i in 0 .. 79:
      var f, k: uint32
      if i < 20:
        f = (b and c) or ((not b) and d); k = 0x5A827999'u32
      elif i < 40:
        f = b xor c xor d; k = 0x6ED9EBA1'u32
      elif i < 60:
        f = (b and c) or (b and d) or (c and d); k = 0x8F1BBCDC'u32
      else:
        f = b xor c xor d; k = 0xCA62C1D6'u32
      let tmp = rotateLeftBits(a, 5) + f + e + k + w[i]
      e = d; d = c; c = rotateLeftBits(b, 30); b = a; a = tmp
    result[0] += a; result[1] += b; result[2] += c
    result[3] += d; result[4] += e
    offset += 64

proc ComputeSHA1*(data: string): array[5, uint32] =
  ComputeSHA1(bytesOf(data))

proc ComputeSHA256*(data: openArray[uint8]): array[8, uint32] =
  ## Compute SHA256 hash code (eight big-endian state words; hex
  ## digest is the words in order). Not in raylib 5.5, provided in
  ## the same style as ComputeMD5/ComputeSHA1.
  const k: array[64, uint32] = [
    0x428a2f98'u32, 0x71374491'u32, 0xb5c0fbcf'u32, 0xe9b5dba5'u32,
    0x3956c25b'u32, 0x59f111f1'u32, 0x923f82a4'u32, 0xab1c5ed5'u32,
    0xd807aa98'u32, 0x12835b01'u32, 0x243185be'u32, 0x550c7dc3'u32,
    0x72be5d74'u32, 0x80deb1fe'u32, 0x9bdc06a7'u32, 0xc19bf174'u32,
    0xe49b69c1'u32, 0xefbe4786'u32, 0x0fc19dc6'u32, 0x240ca1cc'u32,
    0x2de92c6f'u32, 0x4a7484aa'u32, 0x5cb0a9dc'u32, 0x76f988da'u32,
    0x983e5152'u32, 0xa831c66d'u32, 0xb00327c8'u32, 0xbf597fc7'u32,
    0xc6e00bf3'u32, 0xd5a79147'u32, 0x06ca6351'u32, 0x14292967'u32,
    0x27b70a85'u32, 0x2e1b2138'u32, 0x4d2c6dfc'u32, 0x53380d13'u32,
    0x650a7354'u32, 0x766a0abb'u32, 0x81c2c92e'u32, 0x92722c85'u32,
    0xa2bfe8a1'u32, 0xa81a664b'u32, 0xc24b8b70'u32, 0xc76c51a3'u32,
    0xd192e819'u32, 0xd6990624'u32, 0xf40e3585'u32, 0x106aa070'u32,
    0x19a4c116'u32, 0x1e376c08'u32, 0x2748774c'u32, 0x34b0bcb5'u32,
    0x391c0cb3'u32, 0x4ed8aa4a'u32, 0x5b9cca4f'u32, 0x682e6ff3'u32,
    0x748f82ee'u32, 0x78a5636f'u32, 0x84c87814'u32, 0x8cc70208'u32,
    0x90befffa'u32, 0xa4506ceb'u32, 0xbef9a3f7'u32, 0xc67178f2'u32]
  result = [0x6a09e667'u32, 0xbb67ae85'u32, 0x3c6ef372'u32,
            0xa54ff53a'u32, 0x510e527f'u32, 0x9b05688c'u32,
            0x1f83d9ab'u32, 0x5be0cd19'u32]
  let msg = padMessage(data, littleEndianLen = false)
  var offset = 0
  while offset < msg.len:
    var w: array[64, uint32]
    for i in 0 .. 15:
      let j = offset + i * 4
      w[i] = (msg[j].uint32 shl 24) or (msg[j + 1].uint32 shl 16) or
             (msg[j + 2].uint32 shl 8) or msg[j + 3].uint32
    for i in 16 .. 63:
      let s0 = rotateRightBits(w[i - 15], 7) xor
               rotateRightBits(w[i - 15], 18) xor (w[i - 15] shr 3)
      let s1 = rotateRightBits(w[i - 2], 17) xor
               rotateRightBits(w[i - 2], 19) xor (w[i - 2] shr 10)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1
    var (a, b, c, d, e, f, g, h) = (result[0], result[1], result[2],
      result[3], result[4], result[5], result[6], result[7])
    for i in 0 .. 63:
      let s1 = rotateRightBits(e, 6) xor rotateRightBits(e, 11) xor
               rotateRightBits(e, 25)
      let ch = (e and f) xor ((not e) and g)
      let temp1 = h + s1 + ch + k[i] + w[i]
      let s0 = rotateRightBits(a, 2) xor rotateRightBits(a, 13) xor
               rotateRightBits(a, 22)
      let maj = (a and b) xor (a and c) xor (b and c)
      let temp2 = s0 + maj
      h = g; g = f; f = e; e = d + temp1
      d = c; c = b; b = a; a = temp1 + temp2
    result[0] += a; result[1] += b; result[2] += c; result[3] += d
    result[4] += e; result[5] += f; result[6] += g; result[7] += h
    offset += 64

proc ComputeSHA256*(data: string): array[8, uint32] =
  ComputeSHA256(bytesOf(data))

# ------------------------------------------------------ automation events
const MAX_AUTOMATION_EVENTS* = 16384
  ## Maximum number of automation events to record (raylib config.h).

type
  AutomationEventType* = enum
    ## Event types recorded/played by the automation system. Values
    ## and parameter meanings match raylib's internal enum (rcore.c).
    EVENT_NONE = 0
    INPUT_KEY_UP             ## params[0]: key
    INPUT_KEY_DOWN           ## params[0]: key
    INPUT_KEY_PRESSED        ## params[0]: key
    INPUT_KEY_RELEASED       ## params[0]: key
    INPUT_MOUSE_BUTTON_UP    ## params[0]: button
    INPUT_MOUSE_BUTTON_DOWN  ## params[0]: button
    INPUT_MOUSE_POSITION     ## params[0]: x, params[1]: y
    INPUT_MOUSE_WHEEL_MOTION ## params[0]: x delta, params[1]: y delta
    INPUT_GAMEPAD_CONNECT    ## params[0]: gamepad
    INPUT_GAMEPAD_DISCONNECT ## params[0]: gamepad
    INPUT_GAMEPAD_BUTTON_UP    ## params[0]: gamepad, params[1]: button
    INPUT_GAMEPAD_BUTTON_DOWN  ## params[0]: gamepad, params[1]: button
    INPUT_GAMEPAD_AXIS_MOTION  ## params[0]: gamepad, params[1]: axis,
                               ## params[2]: delta * 32768
    INPUT_TOUCH_UP           ## params[0]: id
    INPUT_TOUCH_DOWN         ## params[0]: id
    INPUT_TOUCH_POSITION     ## params[0]: id, params[1]: x, params[2]: y
    INPUT_GESTURE            ## params[0]: gesture
    WINDOW_CLOSE
    WINDOW_MAXIMIZE
    WINDOW_MINIMIZE
    WINDOW_RESIZE            ## params[0]: width, params[1]: height
    ACTION_TAKE_SCREENSHOT
    ACTION_SETTARGETFPS      ## params[0]: fps

  AutomationEvent* = object
    frame*: int                ## Event frame
    `type`*: int               ## Event type (AutomationEventType)
    params*: array[4, int]     ## Event parameters (if required)

  AutomationEventList* = object
    capacity*: int             ## Events max entries
                               ## (MAX_AUTOMATION_EVENTS)
    count*: int                ## Events entries count (== events.len)
    events*: seq[AutomationEvent]

  AutomationEventHandler* = proc (event: AutomationEvent) {.closure.}
    ## Playback sink registered by the input/window layer; see the
    ## module header for the expected wiring.

const automationEventTypeNames: array[24, string] = [
  "EVENT_NONE", "INPUT_KEY_UP", "INPUT_KEY_DOWN", "INPUT_KEY_PRESSED",
  "INPUT_KEY_RELEASED", "INPUT_MOUSE_BUTTON_UP",
  "INPUT_MOUSE_BUTTON_DOWN", "INPUT_MOUSE_POSITION",
  "INPUT_MOUSE_WHEEL_MOTION", "INPUT_GAMEPAD_CONNECT",
  "INPUT_GAMEPAD_DISCONNECT", "INPUT_GAMEPAD_BUTTON_UP",
  "INPUT_GAMEPAD_BUTTON_DOWN", "INPUT_GAMEPAD_AXIS_MOTION",
  "INPUT_TOUCH_UP", "INPUT_TOUCH_DOWN", "INPUT_TOUCH_POSITION",
  "INPUT_GESTURE", "WINDOW_CLOSE", "WINDOW_MAXIMIZE",
  "WINDOW_MINIMIZE", "WINDOW_RESIZE", "ACTION_TAKE_SCREENSHOT",
  "ACTION_SETTARGETFPS"]

proc automationEventTypeName*(eventType: int): string =
  ## Name of an automation event type, for display in event lists
  if eventType >= 0 and eventType < automationEventTypeNames.len:
    automationEventTypeNames[eventType]
  else:
    "EVENT_UNKNOWN"

var
  currentEventList: ptr AutomationEventList
  automationRecording: bool
  automationFrame: int
  automationHandlers: seq[AutomationEventHandler]

proc LoadAutomationEventList*(fileName: string): AutomationEventList =
  ## Load automation events list from file (raylib .rae text format:
  ## "c <count>" then "e <frame> <type> <p0> <p1> <p2> <p3> // name"
  ## lines). An empty fileName returns a new empty list ready to
  ## record into, capacity = MAX_AUTOMATION_EVENTS.
  result = AutomationEventList(capacity: MAX_AUTOMATION_EVENTS,
                               count: 0, events: @[])
  if fileName.len == 0:
    TraceLog(LOG_INFO,
             "AUTOMATION: New empty events list loaded successfully")
    return
  var declaredCount = -1
  try:
    for line in lines(fileName):
      let fields = line.splitWhitespace()
      if fields.len == 0: continue
      case fields[0]
      of "c":
        if fields.len >= 2:
          try: declaredCount = parseInt(fields[1])
          except ValueError: discard
      of "e":
        if fields.len >= 7 and
            result.events.len < MAX_AUTOMATION_EVENTS:
          try:
            result.events.add AutomationEvent(
              frame: parseInt(fields[1]),
              `type`: parseInt(fields[2]),
              params: [parseInt(fields[3]), parseInt(fields[4]),
                       parseInt(fields[5]), parseInt(fields[6])])
          except ValueError:
            TraceLog(LOG_WARNING,
                     "AUTOMATION: Skipping malformed event line: %s",
                     line)
      else:
        discard # comments and anything else
  except IOError, OSError:
    TraceLog(LOG_WARNING,
             "AUTOMATION: Failed to open events file [%s]", fileName)
    return
  result.count = result.events.len
  if declaredCount >= 0 and declaredCount != result.count:
    TraceLog(LOG_WARNING,
      "AUTOMATION: Events read from file [%i] do not match event count specified [%i]",
      result.count, declaredCount)
  TraceLog(LOG_INFO, "AUTOMATION: Events loaded from file: %i",
           result.count)

proc UnloadAutomationEventList*(list: var AutomationEventList) =
  ## Unload automation events list from file.
  if currentEventList == addr list:
    currentEventList = nil
    automationRecording = false
  list = AutomationEventList()

proc ExportAutomationEventList*(list: AutomationEventList,
                                fileName: string): bool =
  ## Export automation events list as text file (.rae, same format
  ## raylib writes).
  var txt = newStringOfCap(list.events.len * 64 + 1024)
  txt.add "#\n"
  txt.add "# Automation events exporter v1.0 - rayndl automation events list\n"
  txt.add "#\n"
  txt.add "#    c <events_count>\n"
  txt.add "#    e <frame> <event_type> <param0> <param1> <param2> <param3> // <event_type_name>\n"
  txt.add "#\n"
  txt.add "# more info and bugs-report:  github.com/raysan5/raylib\n"
  txt.add "# feedback and support:       ray[at]raylib.com\n"
  txt.add "#\n\n"
  txt.add "c " & $list.events.len & "\n"
  for event in list.events:
    txt.add "e " & $event.frame & " " & $event.`type` & " " &
      $event.params[0] & " " & $event.params[1] & " " &
      $event.params[2] & " " & $event.params[3] &
      " // Event: " & automationEventTypeName(event.`type`) & "\n"
  SaveFileText(fileName, txt)

proc SetAutomationEventList*(list: var AutomationEventList) =
  ## Set automation event list to record to. The list must outlive
  ## the recording (its address is kept, as in raylib).
  currentEventList = addr list

proc SetAutomationEventList*(list: ptr AutomationEventList) =
  ## Set automation event list to record to (nil clears it).
  currentEventList = list

proc SetAutomationEventBaseFrame*(frame: int) =
  ## Set automation event internal base frame to start recording
  ## (sets the internal frame counter, as raylib sets frameCounter).
  automationFrame = frame

proc StartAutomationEventRecording*() =
  ## Start recording automation events (AutomationEventList must be
  ## set).
  automationRecording = true

proc StopAutomationEventRecording*() =
  ## Stop recording automation events.
  automationRecording = false

proc IsAutomationEventRecording*(): bool =
  ## Check whether automation event recording is active
  automationRecording

proc automationFrameTick*() =
  ## Internal: advance the automation frame counter. The main loop
  ## calls this once per frame (see module header).
  inc automationFrame

proc getAutomationFrame*(): int =
  ## Internal: current automation frame counter.
  automationFrame

proc recordAutomationEvent*(eventType: AutomationEventType,
                            p0 = 0, p1 = 0, p2 = 0, p3 = 0) =
  ## Internal: feed one translated input/window event into the
  ## recording. No-op unless recording with a list set; stops at
  ## the list capacity.
  if not automationRecording or currentEventList == nil: return
  if currentEventList.capacity > 0 and
      currentEventList.events.len >= currentEventList.capacity:
    return
  currentEventList.events.add AutomationEvent(
    frame: automationFrame, `type`: eventType.ord,
    params: [p0, p1, p2, p3])
  currentEventList.count = currentEventList.events.len

proc registerAutomationEventHandler*(handler: AutomationEventHandler) =
  ## Internal: register a playback handler that applies events to
  ## the real input/window state (see module header).
  if handler != nil:
    automationHandlers.add handler

proc clearAutomationEventHandlers*() =
  ## Internal: drop all registered playback handlers.
  automationHandlers = @[]

proc PlayAutomationEvent*(event: AutomationEvent) =
  ## Play a recorded automation event: dispatches to every handler
  ## registered with registerAutomationEventHandler(). No-op while
  ## recording, as in raylib.
  if automationRecording: return
  if automationHandlers.len == 0:
    TraceLog(LOG_WARNING,
      "AUTOMATION PLAY: no handler registered, event type %i dropped",
      event.`type`)
    return
  for handler in automationHandlers:
    handler(event)
  TraceLog(LOG_INFO,
    "AUTOMATION PLAY: Frame: %i | Event type: %i | Event parameters: %i, %i, %i",
    event.frame, event.`type`, event.params[0], event.params[1],
    event.params[2])

proc playAutomationEventsForFrame*(list: AutomationEventList,
                                   frame: int) =
  ## Internal helper for a playback loop: play every event scheduled
  ## at `frame`, in list order.
  for event in list.events:
    if event.frame == frame:
      PlayAutomationEvent(event)
