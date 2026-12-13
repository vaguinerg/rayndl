## audio.nim — raylib audio API (module: audio) for rayndl.
##
## Backend: a small software mixer of our own on top of one SDL3 audio
## device stream (float32 stereo at 48000 Hz; SDL converts to whatever
## the device wants). Every Sound / Music / AudioStream is a "voice"
## mixed in the SDL audio callback with linear-interpolation resampling
## (that is also how pitch works), per-voice volume and pan, optional
## per-stream processors, and processors on the final mix.
##
## Decoders are vendored single-header libraries in vendor/ (the same
## ones raylib's raudio uses, copied from raylib 5.5 src/external/):
## dr_wav / dr_mp3 / dr_flac (dr_libs), stb_vorbis (ogg), jar_xm (xm)
## and jar_mod (mod), glued by vendor/audio_decoders_impl.c. Music is
## decoded incrementally into a ring buffer (refilled by
## UpdateMusicStream and, if needed, by the mixer itself).
##
## Notes / deliberate deviations from C raylib:
## - Wave.data is a seq[uint8] (like Image.data), not a raw pointer.
##   LoadWave normalizes to 16-bit samples (as raudio does for
##   mp3/ogg/flac; a wav's original bit depth is not preserved).
## - LoadWaveSamples returns a seq[float32]; UnloadWaveSamples clears it.
## - UnloadWave takes `var Wave` (CPU data, like UnloadImage).
## - AudioCallback is a plain cdecl proc: it runs on the audio thread,
##   receives interleaved float32 stereo frames at the mix rate for
##   processors, and must not call rayndl audio functions (the mixer
##   lock is held) or allocate Nim GC memory unsafely.
## - Sounds/music/streams may be loaded before InitAudioDevice; they
##   only make progress once the device is running.
## - Music.looping is synced into the mixer by PlayMusicStream and
##   UpdateMusicStream (set it before playing, or call Update).

import std/[locks, math, os, strutils]
import sdl3 except AudioStream, Color, GamepadButton, GamepadAxis,
                   Texture, BlendMode, PixelFormat

{.compile: "vendor/audio_decoders_impl.c".}

# ------------------------------------------------------------ C decoders
type DecHandle = pointer
proc decOpen(ext: cstring, data: pointer, size: csize_t,
             channels, sampleRate: ptr cint,
             totalFrames: ptr uint64): DecHandle
  {.importc: "rayndl_dec_open", cdecl.}
proc decRead(d: DecHandle, outBuf: ptr float32, frames: uint64): uint64
  {.importc: "rayndl_dec_read", cdecl.}
proc decSeek(d: DecHandle, frame: uint64): cint
  {.importc: "rayndl_dec_seek", cdecl.}
proc decClose(d: DecHandle) {.importc: "rayndl_dec_close", cdecl.}
proc decAll(ext: cstring, data: pointer, size: csize_t,
            channels, sampleRate: ptr cint,
            totalFrames: ptr uint64): ptr float32
  {.importc: "rayndl_dec_all", cdecl.}
proc decFree(p: pointer) {.importc: "rayndl_dec_free", cdecl.}

# ------------------------------------------------------------------ types
type
  AudioCallback* = proc(bufferData: pointer, frames: uint32) {.cdecl.}
    ## raylib AudioCallback. For processors: interleaved float32 stereo
    ## at the mix rate, modified in place. For SetAudioStreamCallback:
    ## fill `frames` frames in the stream's own sample format.

  rAudioBuffer* = object
    ## Opaque internal audio buffer (raylib: rAudioBuffer). rayndl
    ## keeps the voice behind AudioStream.buffer as a plain pointer;
    ## this type exists for API completeness, do not construct it.
  rAudioProcessor* = object
    ## Opaque internal audio processor (raylib: rAudioProcessor).
    ## Same note as rAudioBuffer.

  Wave* = object
    frameCount*: uint32   ## total frames (considering channels)
    sampleRate*: uint32   ## samples per second
    sampleSize*: uint32   ## bits per sample: 8, 16 or 32 (float)
    channels*: uint32     ## 1 = mono, 2 = stereo
    data*: seq[uint8]     ## interleaved samples (raylib: void *data)

  AudioStream* = object
    buffer*: pointer      ## internal voice handle (raylib: rAudioBuffer*)
    processor*: pointer   ## internal, unused (processors live on the voice)
    sampleRate*: uint32
    sampleSize*: uint32
    channels*: uint32
    internalId*: int      ## rayndl voice id; 0 = invalid

  Sound* = object
    stream*: AudioStream
    frameCount*: uint32

  Music* = object
    stream*: AudioStream
    frameCount*: uint32
    looping*: bool        ## enable/disable looping (default true)
    ctxType*: int         ## internal decoder type (see MUSIC_* consts)
    ctxData*: pointer     ## internal voice handle

const
  MUSIC_NONE* = 0
  MUSIC_WAV* = 1
  MUSIC_OGG* = 2
  MUSIC_MP3* = 3
  MUSIC_FLAC* = 4
  MUSIC_XM* = 5
  MUSIC_MOD* = 6

const MixRate = 48000 ## mixer/device-stream sample rate (Hz)

# ------------------------------------------------------------- voice state
type
  VoiceKind = enum vkSound, vkStream, vkMusic
  SharedSamples = ref object
    data: seq[float32]    ## interleaved, native rate/channels
    frames: int
  Voice = ref object
    id: int
    kind: VoiceKind
    sampleRate, sampleSize, channels: int
    playing, paused: bool
    volume, pitch, pan: float32
    processors: seq[AudioCallback]
    # sound
    shared: SharedSamples
    pos: float64          ## playback position, source frames
    # stream + music ring buffer (interleaved float32, native format)
    ring: seq[float32]
    ringCap: int          ## capacity in frames
    ringRead, ringCount: int
    frac: float64         ## fractional read offset into the ring
    bufferFrames: int     ## AudioStream chunk size (raylib default 4096)
    callback: AudioCallback
    cbBuf: seq[uint8]     ## scratch for the user callback
    # music
    dec: DecHandle
    musicFrames: uint64
    musicPos: float64     ## source frames consumed (time played)
    looping, ended, decEof: bool

var
  audioLock: Lock
  lockReady = false
  voices: seq[Voice]
  nextVoiceId = 1
  mixedProcessors: seq[AudioCallback]
  masterVolume = 1.0'f32
  deviceStream: sdl3.AudioStream
  deviceReady = false
  defaultBufferFrames = 4096
  mixBuf: seq[float32]    ## preallocated mixer scratch (audio thread)
  voiceBuf: seq[float32]

proc ensureLock() =
  if not lockReady:
    initLock(audioLock)
    lockReady = true

template withLock(body: untyped) =
  ensureLock()
  acquire(audioLock)
  try: body
  finally: release(audioLock)

proc findVoice(id: int): Voice =
  ## Caller must hold the lock.
  if id == 0: return nil
  for v in voices:
    if v.id == id: return v
  nil

proc newVoice(kind: VoiceKind, sampleRate, sampleSize, channels: int): Voice =
  ## Caller must hold the lock.
  result = Voice(id: nextVoiceId, kind: kind, sampleRate: sampleRate,
                 sampleSize: sampleSize, channels: channels,
                 volume: 1, pitch: 1, pan: 0.5)
  inc nextVoiceId
  voices.add(result)

proc streamOf(v: Voice): AudioStream =
  AudioStream(buffer: cast[pointer](v), sampleRate: v.sampleRate.uint32,
              sampleSize: v.sampleSize.uint32,
              channels: v.channels.uint32, internalId: v.id)

proc removeVoice(v: Voice) =
  ## Caller must hold the lock. Closes the music decoder if any.
  if v.dec != nil:
    decClose(v.dec)
    v.dec = nil
  for i, x in voices:
    if x.id == v.id:
      voices.delete(i)
      break

# --------------------------------------------------------- sample helpers
proc clampF(x: float32): float32 {.inline.} = clamp(x, -1.0'f32, 1.0'f32)

proc readSample(data: pointer, index: int, sampleSize: int): float32 =
  ## One sample (not frame) from raw PCM in raylib sampleSize format.
  case sampleSize
  of 8:
    (cast[ptr UncheckedArray[uint8]](data)[index].float32 - 128) / 128
  of 32:
    cast[ptr UncheckedArray[float32]](data)[index]
  else: # 16
    cast[ptr UncheckedArray[int16]](data)[index].float32 / 32768

proc writeSample(data: pointer, index: int, sampleSize: int, v: float32) =
  case sampleSize
  of 8:
    cast[ptr UncheckedArray[uint8]](data)[index] =
      uint8(clamp(v, -1, 1) * 127 + 128)
  of 32:
    cast[ptr UncheckedArray[float32]](data)[index] = v
  else:
    cast[ptr UncheckedArray[int16]](data)[index] =
      int16(clamp(v, -1, 1) * 32767)

proc frameLR(data: ptr UncheckedArray[float32], frame, channels: int):
    (float32, float32) {.inline.} =
  if channels == 1:
    let s = data[frame]
    (s, s)
  else:
    (data[frame * channels], data[frame * channels + 1])

proc extOf(fileType: string): string =
  ## ".wav" / "wav" / "song.WAV" -> "wav"; "" if unknown.
  var e = fileType.strip().toLowerAscii()
  if e.contains('.'): e = e.rsplit('.', 1)[1]
  if e in ["wav", "mp3", "flac", "ogg", "xm", "mod"]: e else: ""

proc sniffExt(data: openArray[uint8]): string =
  if data.len >= 12 and data[0..3] == [byte 'R', byte 'I', byte 'F', byte 'F']:
    "wav"
  elif data.len >= 4 and data[0..3] == [byte 'f', byte 'L', byte 'a', byte 'C']:
    "flac"
  elif data.len >= 4 and data[0..3] == [byte 'O', byte 'g', byte 'g', byte 'S']:
    "ogg"
  elif data.len >= 3 and data[0..2] == [byte 'I', byte 'D', byte '3']:
    "mp3"
  elif data.len >= 2 and data[0] == 0xFF and (data[1] and 0xE0) == 0xE0:
    "mp3"
  elif data.len >= 17 and
      data[0..16] == [byte 'E', byte 'x', byte 't', byte 'e', byte 'n',
                      byte 'd', byte 'e', byte 'd', byte ' ', byte 'M',
                      byte 'o', byte 'd', byte 'u', byte 'l', byte 'e',
                      byte ':', byte ' ']:
    "xm"
  else: ""

proc ctxTypeFor(ext: string): int =
  case ext
  of "wav": MUSIC_WAV
  of "ogg": MUSIC_OGG
  of "mp3": MUSIC_MP3
  of "flac": MUSIC_FLAC
  of "xm": MUSIC_XM
  of "mod": MUSIC_MOD
  else: MUSIC_NONE

proc readFileBytes(fileName: string): seq[uint8] =
  try:
    let s = readFile(fileName)
    result = newSeq[uint8](s.len)
    if s.len > 0: copyMem(addr result[0], unsafeAddr s[0], s.len)
  except IOError, OSError:
    result = @[]

# ------------------------------------------------------------------- mixer
# Everything below in this section runs on SDL's audio thread with
# audioLock held: no allocation (scratch buffers are preallocated),
# no refcount churn beyond what the lock makes safe.

proc ringPush(v: Voice, src: ptr UncheckedArray[float32], frames: int) =
  ## Append interleaved float frames to the ring, dropping the oldest
  ## frames on overflow.
  if frames <= 0 or v.ringCap == 0: return
  var srcOff = 0
  var n = frames
  if n > v.ringCap: # keep only the newest ringCap frames
    srcOff = n - v.ringCap
    n = v.ringCap
  let overflow = v.ringCount + n - v.ringCap
  if overflow > 0:
    v.ringRead = (v.ringRead + overflow) mod v.ringCap
    v.ringCount -= overflow
    if v.kind == vkMusic: v.musicPos += overflow.float64
  let ch = v.channels
  var writePos = (v.ringRead + v.ringCount) mod v.ringCap
  var left = n
  var off = srcOff
  while left > 0:
    let chunk = min(left, v.ringCap - writePos)
    copyMem(addr v.ring[writePos * ch], addr src[off * ch],
            chunk * ch * sizeof(float32))
    writePos = (writePos + chunk) mod v.ringCap
    off += chunk
    left -= chunk
  v.ringCount += n

proc ringPeek(v: Voice, index: int): (float32, float32) {.inline.} =
  ## Frame at ringRead+index (index < ringCount), as stereo.
  let f = (v.ringRead + index) mod v.ringCap
  if v.channels == 1:
    let s = v.ring[f]
    (s, s)
  else:
    (v.ring[f * v.channels], v.ring[f * v.channels + 1])

proc ringDrop(v: Voice, frames: int) =
  let n = min(frames, v.ringCount)
  if n <= 0: return
  v.ringRead = (v.ringRead + n) mod v.ringCap
  v.ringCount -= n
  if v.kind == vkMusic: v.musicPos += n.float64

proc refillMusic(v: Voice, wantFrames: int) =
  ## Decode into the ring until it holds wantFrames (or EOF/loop).
  ## Caller holds the lock; also used by UpdateMusicStream.
  if v.dec == nil: return
  var guard = 0
  while v.ringCount < wantFrames and v.ringCount < v.ringCap:
    inc guard
    if guard > 64: break
    if v.decEof:
      if v.looping and v.musicFrames > 0:
        discard decSeek(v.dec, 0)
        v.decEof = false
        # musicPos wraps once the pre-loop frames are consumed; the
        # ring may still hold the tail, so only wrap the counter when
        # it passes the end (handled in renderVoice).
      else:
        break
    let space = v.ringCap - v.ringCount
    let want = min(min(wantFrames - v.ringCount, space), 8192)
    if want <= 0: break
    # decode straight into the ring's free span(s)
    let writePos = (v.ringRead + v.ringCount) mod v.ringCap
    let span = min(want, v.ringCap - writePos)
    let got = decRead(v.dec,
                      cast[ptr float32](addr v.ring[writePos * v.channels]),
                      span.uint64).int
    if got == 0:
      v.decEof = true
    else:
      v.ringCount += got
      if got < span: v.decEof = true

proc fillFromCallback(v: Voice) =
  ## AudioStream user callback: ask for one buffer of raw PCM.
  if v.callback == nil: return
  let bytesPerFrame = v.channels * (v.sampleSize div 8)
  if v.cbBuf.len < v.bufferFrames * bytesPerFrame:
    v.cbBuf.setLen(v.bufferFrames * bytesPerFrame)
  zeroMem(addr v.cbBuf[0], v.bufferFrames * bytesPerFrame)
  v.callback(addr v.cbBuf[0], v.bufferFrames.uint32)
  # convert into the ring via voiceBuf scratch tail (sized by caller)
  let tmp = cast[ptr UncheckedArray[float32]](addr voiceBuf[0])
  for i in 0 ..< v.bufferFrames:
    for c in 0 ..< v.channels:
      tmp[i * v.channels + c] =
        readSample(addr v.cbBuf[0], i * v.channels + c, v.sampleSize)
  ringPush(v, tmp, v.bufferFrames)

proc renderVoice(v: Voice, frames: int) =
  ## Render `frames` stereo float frames at MixRate into voiceBuf.
  zeroMem(addr voiceBuf[0], frames * 2 * sizeof(float32))
  let step = v.pitch.float64 * v.sampleRate.float64 / MixRate.float64
  case v.kind
  of vkSound:
    if v.shared == nil or v.shared.frames == 0:
      v.playing = false
      return
    let data = cast[ptr UncheckedArray[float32]](addr v.shared.data[0])
    for i in 0 ..< frames:
      if v.pos >= v.shared.frames.float64:
        v.playing = false
        break
      let idx = v.pos.int
      let t = float32(v.pos - idx.float64)
      let (l0, r0) = frameLR(data, idx, v.channels)
      var l1 = l0; var r1 = r0
      if idx + 1 < v.shared.frames:
        (l1, r1) = frameLR(data, idx + 1, v.channels)
      voiceBuf[i * 2] = l0 + (l1 - l0) * t
      voiceBuf[i * 2 + 1] = r0 + (r1 - r0) * t
      v.pos += step
    if v.pos >= v.shared.frames.float64: v.playing = false
  of vkStream, vkMusic:
    if v.kind == vkMusic:
      refillMusic(v, int(frames.float64 * step) + 4096)
    elif v.callback != nil and v.ringCount < v.bufferFrames:
      fillFromCallback(v)
    for i in 0 ..< frames:
      let idx = v.frac.int
      if idx >= v.ringCount:
        # underrun (stream) or end of music
        if v.kind == vkMusic and v.decEof and not v.looping:
          v.ended = true
          v.playing = false
        break
      let t = float32(v.frac - idx.float64)
      let (l0, r0) = ringPeek(v, idx)
      var l1 = l0; var r1 = r0
      if idx + 1 < v.ringCount:
        (l1, r1) = ringPeek(v, idx + 1)
      voiceBuf[i * 2] = l0 + (l1 - l0) * t
      voiceBuf[i * 2 + 1] = r0 + (r1 - r0) * t
      v.frac += step
    let consumed = v.frac.int
    if consumed > 0:
      ringDrop(v, consumed)
      v.frac -= consumed.float64
    if v.kind == vkMusic and v.looping and v.musicFrames > 0 and
        v.musicPos >= v.musicFrames.float64:
      v.musicPos -= v.musicFrames.float64
      if v.musicPos < 0: v.musicPos = 0

proc mixChunk(stream: sdl3.AudioStream, frames: int) =
  ## Mix `frames` frames and queue them on the SDL stream. Lock held.
  zeroMem(addr mixBuf[0], frames * 2 * sizeof(float32))
  for vi in 0 ..< voices.len:
    let v = voices[vi]
    if not v.playing or v.paused: continue
    renderVoice(v, frames)
    for p in v.processors:
      if p != nil: p(addr voiceBuf[0], frames.uint32)
    # pan law: 0 = full left, 0.5 = center (both 1), 1 = full right
    let pan = clamp(v.pan, 0.0'f32, 1.0'f32)
    let gl = v.volume * (if pan <= 0.5: 1.0'f32 else: 2 * (1 - pan))
    let gr = v.volume * (if pan >= 0.5: 1.0'f32 else: 2 * pan)
    for i in 0 ..< frames:
      mixBuf[i * 2] += voiceBuf[i * 2] * gl
      mixBuf[i * 2 + 1] += voiceBuf[i * 2 + 1] * gr
  for i in 0 ..< frames * 2:
    mixBuf[i] *= masterVolume
  for p in mixedProcessors:
    if p != nil: p(addr mixBuf[0], frames.uint32)
  for i in 0 ..< frames * 2:
    mixBuf[i] = clampF(mixBuf[i])
  discard putAudioStreamData(stream, addr mixBuf[0],
                             cint(frames * 2 * sizeof(float32)))

proc sdlAudioCallback(userdata: pointer, stream: sdl3.AudioStream,
                      additionalAmount, totalAmount: cint) {.cdecl.} =
  var frames = additionalAmount.int div (2 * sizeof(float32))
  if frames <= 0: frames = 1024
  ensureLock()
  acquire(audioLock)
  try:
    while frames > 0:
      let chunk = min(frames, 8192)
      mixChunk(stream, chunk)
      frames -= chunk
  finally:
    release(audioLock)

# ---------------------------------------------------------- audio device
proc InitAudioDevice*() =
  ## Initialize audio device and context.
  ensureLock()
  withLock:
    if deviceReady: return
    if mixBuf.len < 8192 * 2: mixBuf.setLen(8192 * 2)
    if voiceBuf.len < 8192 * 2: voiceBuf.setLen(8192 * 2)
  if not initSubSystem(INIT_AUDIO):
    echo "rayndl audio: SDL_InitSubSystem(AUDIO) failed: ", getError()
    return
  var spec = AudioSpec(format: AUDIO_F32, channels: 2, freq: MixRate)
  let stream = openAudioDeviceStream(AUDIO_DEVICE_DEFAULT_PLAYBACK,
                                     addr spec, sdlAudioCallback, nil)
  if stream == nil:
    echo "rayndl audio: SDL_OpenAudioDeviceStream failed: ", getError()
    return
  withLock:
    deviceStream = stream
    deviceReady = true
  discard resumeAudioStreamDevice(stream)

proc CloseAudioDevice*() =
  ## Close the audio device and context. All sounds/music/streams are
  ## unloaded; their handles become invalid.
  ensureLock()
  var stream: sdl3.AudioStream
  withLock:
    stream = deviceStream
    deviceStream = nil
    deviceReady = false
  if stream != nil:
    destroyAudioStream(stream) # waits for the callback; lock not held
  withLock:
    for v in voices:
      if v.dec != nil: decClose(v.dec)
    voices.setLen(0)
    mixedProcessors.setLen(0)
  quitSubSystem(INIT_AUDIO)

proc IsAudioDeviceReady*(): bool =
  ## Check if audio device has been initialized successfully.
  ensureLock()
  withLock: result = deviceReady

proc SetMasterVolume*(volume: float32) =
  ## Set master volume (listener), 0.0 .. 1.0.
  ensureLock()
  withLock: masterVolume = clamp(volume, 0.0'f32, 1.0'f32)

proc GetMasterVolume*(): float32 =
  ## Get master volume (listener).
  ensureLock()
  withLock: result = masterVolume

# -------------------------------------------------------------------- Wave
proc waveFromFloat(data: ptr float32, frames: uint64,
                   channels, sampleRate: int): Wave =
  ## Decoded float -> 16-bit Wave (raudio's normalization).
  result = Wave(frameCount: frames.uint32, sampleRate: sampleRate.uint32,
                sampleSize: 16, channels: channels.uint32)
  result.data.setLen(int(frames) * channels * 2)
  if frames > 0:
    let src = cast[ptr UncheckedArray[float32]](data)
    for i in 0 ..< int(frames) * channels:
      writeSample(addr result.data[0], i, 16, src[i])

proc LoadWaveFromMemory*(fileType: string,
                         fileData: openArray[uint8]): Wave =
  ## Load wave from memory buffer; fileType is the extension (".wav",
  ## ".mp3", ".ogg", ".flac", ".xm", ".mod"). Unknown extensions are
  ## sniffed from the file magic where possible.
  if fileData.len == 0: return Wave()
  var ext = extOf(fileType)
  if ext == "": ext = sniffExt(fileData)
  if ext == "": return Wave()
  var channels, sampleRate: cint
  var frames: uint64
  let data = decAll(ext.cstring, unsafeAddr fileData[0],
                    fileData.len.csize_t, addr channels, addr sampleRate,
                    addr frames)
  if data == nil: return Wave()
  result = waveFromFloat(data, frames, channels.int, sampleRate.int)
  decFree(data)

proc LoadWave*(fileName: string): Wave =
  ## Load wave data from file (wav/mp3/ogg/flac/xm/mod).
  let bytes = readFileBytes(fileName)
  if bytes.len == 0:
    echo "rayndl audio: LoadWave failed: ", fileName
    return Wave()
  result = LoadWaveFromMemory(splitFile(fileName).ext, bytes)
  if result.frameCount == 0:
    echo "rayndl audio: LoadWave could not decode: ", fileName

proc IsWaveValid*(wave: Wave): bool =
  ## Checks if wave data is valid (data loaded and parameters).
  wave.frameCount > 0 and wave.sampleRate > 0 and wave.channels > 0 and
    wave.sampleSize in [8'u32, 16, 32] and
    wave.data.len >= int(wave.frameCount) * int(wave.channels) *
                     int(wave.sampleSize div 8)

proc UnloadWave*(wave: var Wave) =
  ## Unload wave data.
  wave.data.setLen(0)
  wave.frameCount = 0

proc WaveCopy*(wave: Wave): Wave =
  ## Copy a wave to a new wave.
  result = wave
  result.data = wave.data # seq assignment copies the samples

proc WaveCrop*(wave: var Wave, initFrame, finalFrame: int) =
  ## Crop a wave to the defined frames range [initFrame, finalFrame).
  if not IsWaveValid(wave): return
  let init = clamp(initFrame, 0, wave.frameCount.int)
  let final = clamp(finalFrame, init, wave.frameCount.int)
  let frameBytes = int(wave.channels) * int(wave.sampleSize div 8)
  wave.data = wave.data[init * frameBytes ..< final * frameBytes]
  wave.frameCount = uint32(final - init)

proc waveSamplesFloat(wave: Wave): seq[float32] =
  result.setLen(int(wave.frameCount) * int(wave.channels))
  if result.len > 0:
    for i in 0 ..< result.len:
      result[i] = readSample(unsafeAddr wave.data[0], i, wave.sampleSize.int)

proc LoadWaveSamples*(wave: Wave): seq[float32] =
  ## Load samples data from wave as a 32-bit float array (interleaved).
  ## (C raylib returns float*; here a seq — see UnloadWaveSamples.)
  if not IsWaveValid(wave): return @[]
  waveSamplesFloat(wave)

proc UnloadWaveSamples*(samples: var seq[float32]) =
  ## Unload samples data loaded with LoadWaveSamples().
  samples.setLen(0)

proc WaveFormat*(wave: var Wave, sampleRate, sampleSize, channels: int) =
  ## Convert wave data to the desired format (resample + channel mix +
  ## bit-depth conversion). sampleSize: 8, 16 or 32 (float).
  if not IsWaveValid(wave): return
  let dstRate = if sampleRate > 0: sampleRate else: wave.sampleRate.int
  let dstSize = if sampleSize in [8, 16, 32]: sampleSize
                else: wave.sampleSize.int
  let dstCh = if channels > 0: channels else: wave.channels.int
  let src = waveSamplesFloat(wave)
  let srcFrames = wave.frameCount.int
  let srcCh = wave.channels.int
  let dstFrames = max(1, int(round(srcFrames.float64 * dstRate.float64 /
                                   wave.sampleRate.float64)))
  var outData = newSeq[uint8](dstFrames * dstCh * (dstSize div 8))
  for f in 0 ..< dstFrames:
    let pos = f.float64 * wave.sampleRate.float64 / dstRate.float64
    let idx = min(pos.int, srcFrames - 1)
    let t = float32(pos - idx.float64)
    let idx2 = min(idx + 1, srcFrames - 1)
    for c in 0 ..< dstCh:
      proc chanVal(frame, ch: int): float32 =
        if srcCh == 1: src[frame]
        elif ch < srcCh: src[frame * srcCh + ch]
        else: src[frame * srcCh + (srcCh - 1)]
      var v: float32
      if dstCh == 1 and srcCh > 1: # downmix: average all channels
        var sum = 0.0'f32
        for sc in 0 ..< srcCh:
          sum += src[idx * srcCh + sc] +
                 (src[idx2 * srcCh + sc] - src[idx * srcCh + sc]) * t
        v = sum / srcCh.float32
      else:
        let a = chanVal(idx, c)
        v = a + (chanVal(idx2, c) - a) * t
      writeSample(addr outData[0], f * dstCh + c, dstSize, v)
  wave.data = outData
  wave.frameCount = dstFrames.uint32
  wave.sampleRate = dstRate.uint32
  wave.sampleSize = dstSize.uint32
  wave.channels = dstCh.uint32

proc ExportWave*(wave: Wave, fileName: string): bool =
  ## Export wave data to a WAV file (8/16-bit PCM or 32-bit float,
  ## matching wave.sampleSize). Returns true on success.
  if not IsWaveValid(wave): return false
  let bytesPerSample = int(wave.sampleSize div 8)
  let dataBytes = int(wave.frameCount) * int(wave.channels) * bytesPerSample
  var buf = newSeq[uint8](44 + dataBytes)
  proc putStr(off: int, s: string) =
    for i, c in s: buf[off + i] = uint8(c)
  proc put32(off: int, v: uint32) =
    for i in 0 .. 3: buf[off + i] = uint8(v shr (8 * i))
  proc put16(off: int, v: uint16) =
    buf[off] = uint8(v); buf[off + 1] = uint8(v shr 8)
  putStr(0, "RIFF"); put32(4, uint32(36 + dataBytes)); putStr(8, "WAVE")
  putStr(12, "fmt "); put32(16, 16)
  put16(20, if wave.sampleSize == 32: 3'u16 else: 1'u16) # float / PCM
  put16(22, wave.channels.uint16)
  put32(24, wave.sampleRate)
  put32(28, wave.sampleRate * wave.channels * bytesPerSample.uint32)
  put16(32, uint16(wave.channels * bytesPerSample.uint32))
  put16(34, wave.sampleSize.uint16)
  putStr(36, "data"); put32(40, dataBytes.uint32)
  copyMem(addr buf[44], unsafeAddr wave.data[0], dataBytes)
  try:
    var s = newString(buf.len)
    copyMem(addr s[0], addr buf[0], buf.len)
    writeFile(fileName, s)
    true
  except IOError, OSError:
    false

proc ExportWaveAsCode*(wave: Wave, fileName: string): bool =
  ## Export wave sample data to code (.h), returns true on success.
  if not IsWaveValid(wave): return false
  var s = "// Wave data exported by rayndl (raylib ExportWaveAsCode)\n"
  s.add "unsigned int frameCount = " & $wave.frameCount & ";\n"
  s.add "unsigned int sampleRate = " & $wave.sampleRate & ";\n"
  s.add "unsigned int sampleSize = " & $wave.sampleSize & ";\n"
  s.add "unsigned int channels = " & $wave.channels & ";\n"
  let count = int(wave.frameCount) * int(wave.channels)
  case wave.sampleSize
  of 8:
    s.add "unsigned char data[" & $count & "] = {"
    for i in 0 ..< count:
      if i mod 16 == 0: s.add "\n    "
      s.add $wave.data[i] & ", "
  of 32:
    s.add "float data[" & $count & "] = {"
    for i in 0 ..< count:
      if i mod 8 == 0: s.add "\n    "
      s.add formatFloat(readSample(unsafeAddr wave.data[0], i, 32),
                        ffDecimal, 6) & "f, "
  else:
    s.add "short data[" & $count & "] = {"
    for i in 0 ..< count:
      if i mod 16 == 0: s.add "\n    "
      s.add $cast[ptr UncheckedArray[int16]](unsafeAddr wave.data[0])[i] & ", "
  s.add "\n};\n"
  try:
    writeFile(fileName, s)
    true
  except IOError, OSError:
    false

# ------------------------------------------------------------------- Sound
proc soundFromShared(shared: SharedSamples, sampleRate, sampleSize,
                     channels: int): Sound =
  ensureLock()
  withLock:
    let v = newVoice(vkSound, sampleRate, sampleSize, channels)
    v.shared = shared
    result = Sound(stream: streamOf(v), frameCount: shared.frames.uint32)

proc LoadSoundFromWave*(wave: Wave): Sound =
  ## Load sound from wave data.
  if not IsWaveValid(wave): return Sound()
  let shared = SharedSamples(data: waveSamplesFloat(wave),
                             frames: wave.frameCount.int)
  soundFromShared(shared, wave.sampleRate.int, wave.sampleSize.int,
                  wave.channels.int)

proc LoadSound*(fileName: string): Sound =
  ## Load sound from file (wav/mp3/ogg/flac/xm/mod; decoded fully).
  let wave = LoadWave(fileName)
  if not IsWaveValid(wave): return Sound()
  LoadSoundFromWave(wave)

proc LoadSoundAlias*(source: Sound): Sound =
  ## Create a new sound that shares the same sample data as the source
  ## sound; does not own the sound data (unload with UnloadSoundAlias).
  ## Each alias plays independently — the way to get polyphony.
  ensureLock()
  withLock:
    let src = findVoice(source.stream.internalId)
    if src == nil or src.kind != vkSound: return Sound()
    let v = newVoice(vkSound, src.sampleRate, src.sampleSize, src.channels)
    v.shared = src.shared
    v.volume = src.volume; v.pitch = src.pitch; v.pan = src.pan
    result = Sound(stream: streamOf(v), frameCount: source.frameCount)

proc IsSoundValid*(sound: Sound): bool =
  ## Checks if a sound is valid (data loaded and buffers initialized).
  ensureLock()
  withLock:
    let v = findVoice(sound.stream.internalId)
    result = v != nil and v.kind == vkSound and v.shared != nil and
             v.shared.frames > 0

proc UpdateSound*(sound: Sound, data: pointer, sampleCount: int) =
  ## Update sound buffer with new data: `sampleCount` frames of raw PCM
  ## in the sound's sampleSize/channels format, written from the start.
  ## Aliases sharing the data hear the update too.
  if data == nil or sampleCount <= 0: return
  ensureLock()
  withLock:
    let v = findVoice(sound.stream.internalId)
    if v == nil or v.kind != vkSound or v.shared == nil: return
    let n = min(sampleCount, v.shared.frames)
    for i in 0 ..< n * v.channels:
      v.shared.data[i] = readSample(data, i, v.sampleSize)

proc UnloadSound*(sound: Sound) =
  ## Unload sound.
  ensureLock()
  withLock:
    let v = findVoice(sound.stream.internalId)
    if v != nil: removeVoice(v)

proc UnloadSoundAlias*(alias: Sound) =
  ## Unload a sound alias (does not deallocate sample data).
  UnloadSound(alias)

proc PlaySound*(sound: Sound) =
  ## Play a sound (restarts from the beginning if already playing).
  ensureLock()
  withLock:
    let v = findVoice(sound.stream.internalId)
    if v != nil:
      v.pos = 0
      v.playing = true
      v.paused = false

proc StopSound*(sound: Sound) =
  ## Stop playing a sound.
  ensureLock()
  withLock:
    let v = findVoice(sound.stream.internalId)
    if v != nil:
      v.playing = false
      v.paused = false
      v.pos = 0

proc PauseSound*(sound: Sound) =
  ## Pause a sound.
  ensureLock()
  withLock:
    let v = findVoice(sound.stream.internalId)
    if v != nil and v.playing: v.paused = true

proc ResumeSound*(sound: Sound) =
  ## Resume a paused sound.
  ensureLock()
  withLock:
    let v = findVoice(sound.stream.internalId)
    if v != nil: v.paused = false

proc IsSoundPlaying*(sound: Sound): bool =
  ## Check if a sound is currently playing.
  ensureLock()
  withLock:
    let v = findVoice(sound.stream.internalId)
    result = v != nil and v.playing and not v.paused

proc SetSoundVolume*(sound: Sound, volume: float32) =
  ## Set volume for a sound (1.0 is max level).
  ensureLock()
  withLock:
    let v = findVoice(sound.stream.internalId)
    if v != nil: v.volume = max(volume, 0.0'f32)

proc SetSoundPitch*(sound: Sound, pitch: float32) =
  ## Set pitch for a sound (1.0 is base level).
  ensureLock()
  withLock:
    let v = findVoice(sound.stream.internalId)
    if v != nil and pitch > 0: v.pitch = pitch

proc SetSoundPan*(sound: Sound, pan: float32) =
  ## Set pan for a sound (0.0 left, 0.5 center, 1.0 right).
  ensureLock()
  withLock:
    let v = findVoice(sound.stream.internalId)
    if v != nil: v.pan = clamp(pan, 0.0'f32, 1.0'f32)

# ------------------------------------------------------------------- Music
proc LoadMusicStreamFromMemory*(fileType: string,
                                fileData: openArray[uint8]): Music =
  ## Load music stream from data (wav/mp3/ogg/flac/xm/mod), decoded
  ## incrementally while playing. Looping is enabled by default.
  if fileData.len == 0: return Music()
  var ext = extOf(fileType)
  if ext == "": ext = sniffExt(fileData)
  if ext == "": return Music()
  var channels, sampleRate: cint
  var frames: uint64
  let dec = decOpen(ext.cstring, unsafeAddr fileData[0],
                    fileData.len.csize_t, addr channels, addr sampleRate,
                    addr frames)
  if dec == nil: return Music()
  ensureLock()
  withLock:
    let v = newVoice(vkMusic, sampleRate.int, 32, channels.int)
    v.dec = dec
    v.musicFrames = frames
    v.looping = true
    v.bufferFrames = defaultBufferFrames
    v.ringCap = max(16384, sampleRate.int) # ~1 second of ring
    v.ring.setLen(v.ringCap * v.channels)
    refillMusic(v, v.ringCap)
    result = Music(stream: streamOf(v), frameCount: frames.uint32,
                   looping: true, ctxType: ctxTypeFor(ext),
                   ctxData: cast[pointer](v))

proc LoadMusicStream*(fileName: string): Music =
  ## Load music stream from file. The whole file is kept in memory
  ## (decoders work on it) but PCM is decoded incrementally.
  let bytes = readFileBytes(fileName)
  if bytes.len == 0:
    echo "rayndl audio: LoadMusicStream failed: ", fileName
    return Music()
  result = LoadMusicStreamFromMemory(splitFile(fileName).ext, bytes)
  if result.ctxType == MUSIC_NONE:
    echo "rayndl audio: LoadMusicStream could not decode: ", fileName

proc IsMusicValid*(music: Music): bool =
  ## Checks if a music stream is valid (context and buffers initialized).
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    result = v != nil and v.kind == vkMusic and v.dec != nil

proc UnloadMusicStream*(music: Music) =
  ## Unload music stream.
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    if v != nil: removeVoice(v)

proc seekMusicLocked(v: Voice, frame: uint64) =
  discard decSeek(v.dec, frame)
  v.ringRead = 0
  v.ringCount = 0
  v.frac = 0
  v.decEof = false
  v.ended = false
  v.musicPos = frame.float64
  refillMusic(v, v.ringCap)

proc PlayMusicStream*(music: Music) =
  ## Start music playing (restarts if it had ended).
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    if v != nil:
      v.looping = music.looping
      if v.ended: seekMusicLocked(v, 0)
      v.playing = true
      v.paused = false

proc StopMusicStream*(music: Music) =
  ## Stop music playing (rewinds to the beginning).
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    if v != nil:
      v.playing = false
      v.paused = false
      seekMusicLocked(v, 0)

proc PauseMusicStream*(music: Music) =
  ## Pause music playing.
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    if v != nil and v.playing: v.paused = true

proc ResumeMusicStream*(music: Music) =
  ## Resume playing paused music.
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    if v != nil: v.paused = false

proc IsMusicStreamPlaying*(music: Music): bool =
  ## Check if music is playing.
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    result = v != nil and v.playing and not v.paused

proc IsMusicPlaying*(music: Music): bool =
  ## Alias of IsMusicStreamPlaying.
  IsMusicStreamPlaying(music)

proc UpdateMusicStream*(music: Music) =
  ## Updates buffers for music streaming: syncs `music.looping` and
  ## decodes ahead into the ring buffer. Call every frame.
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    if v != nil and v.kind == vkMusic:
      v.looping = music.looping
      refillMusic(v, v.ringCap)

proc SeekMusicStream*(music: Music, position: float32) =
  ## Seek music to a position (in seconds).
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    if v != nil and v.dec != nil:
      var frame = uint64(max(position, 0.0'f32) * v.sampleRate.float32)
      if v.musicFrames > 0 and frame > v.musicFrames:
        frame = v.musicFrames
      seekMusicLocked(v, frame)

proc SetMusicVolume*(music: Music, volume: float32) =
  ## Set volume for music (1.0 is max level).
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    if v != nil: v.volume = max(volume, 0.0'f32)

proc SetMusicPitch*(music: Music, pitch: float32) =
  ## Set pitch for music (1.0 is base level).
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    if v != nil and pitch > 0: v.pitch = pitch

proc SetMusicPan*(music: Music, pan: float32) =
  ## Set pan for music (0.0 left, 0.5 center, 1.0 right).
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    if v != nil: v.pan = clamp(pan, 0.0'f32, 1.0'f32)

proc GetMusicTimeLength*(music: Music): float32 =
  ## Get music time length (in seconds).
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    if v != nil and v.sampleRate > 0:
      result = v.musicFrames.float32 / v.sampleRate.float32

proc GetMusicTimePlayed*(music: Music): float32 =
  ## Get current music time played (in seconds).
  ensureLock()
  withLock:
    let v = findVoice(music.stream.internalId)
    if v != nil and v.sampleRate > 0:
      var pos = v.musicPos + v.frac
      if v.musicFrames > 0:
        pos = min(pos, v.musicFrames.float64)
      result = float32(pos / v.sampleRate.float64)

# ------------------------------------------------------------- AudioStream
proc LoadAudioStream*(sampleRate, sampleSize, channels: uint32): AudioStream =
  ## Load audio stream (to stream raw audio pcm data). Feed it with
  ## UpdateAudioStream when IsAudioStreamProcessed, or set a callback
  ## with SetAudioStreamCallback.
  ensureLock()
  withLock:
    let v = newVoice(vkStream, max(sampleRate.int, 1),
                     if sampleSize.int in [8, 16, 32]: sampleSize.int
                     else: 16,
                     max(channels.int, 1))
    v.bufferFrames = defaultBufferFrames
    v.ringCap = v.bufferFrames * 2
    v.ring.setLen(v.ringCap * v.channels)
    if voiceBuf.len < v.bufferFrames * v.channels:
      voiceBuf.setLen(v.bufferFrames * v.channels)
    result = streamOf(v)

proc IsAudioStreamValid*(stream: AudioStream): bool =
  ## Checks if an audio stream is valid (buffers initialized).
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    result = v != nil and v.ringCap > 0

proc UnloadAudioStream*(stream: AudioStream) =
  ## Unload audio stream and free memory.
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    if v != nil: removeVoice(v)

proc UpdateAudioStream*(stream: AudioStream, data: pointer,
                        frameCount: int) =
  ## Update audio stream buffers with data: `frameCount` frames of raw
  ## PCM in the stream's sampleSize/channels format.
  if data == nil or frameCount <= 0: return
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    if v == nil or v.ringCap == 0: return
    var tmp = newSeq[float32](frameCount * v.channels)
    for i in 0 ..< frameCount * v.channels:
      tmp[i] = readSample(data, i, v.sampleSize)
    ringPush(v, cast[ptr UncheckedArray[float32]](addr tmp[0]), frameCount)

proc IsAudioStreamProcessed*(stream: AudioStream): bool =
  ## Check if any audio stream buffers requires refill (less than one
  ## buffer of frames queued).
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    result = v != nil and v.ringCount < v.bufferFrames

proc PlayAudioStream*(stream: AudioStream) =
  ## Play audio stream.
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    if v != nil:
      v.playing = true
      v.paused = false

proc PauseAudioStream*(stream: AudioStream) =
  ## Pause audio stream.
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    if v != nil and v.playing: v.paused = true

proc ResumeAudioStream*(stream: AudioStream) =
  ## Resume audio stream.
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    if v != nil: v.paused = false

proc IsAudioStreamPlaying*(stream: AudioStream): bool =
  ## Check if audio stream is playing.
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    result = v != nil and v.playing and not v.paused

proc StopAudioStream*(stream: AudioStream) =
  ## Stop audio stream (queued frames are discarded).
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    if v != nil:
      v.playing = false
      v.paused = false
      v.ringRead = 0
      v.ringCount = 0
      v.frac = 0

proc SetAudioStreamVolume*(stream: AudioStream, volume: float32) =
  ## Set volume for audio stream (1.0 is max level).
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    if v != nil: v.volume = max(volume, 0.0'f32)

proc SetAudioStreamPitch*(stream: AudioStream, pitch: float32) =
  ## Set pitch for audio stream (1.0 is base level).
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    if v != nil and pitch > 0: v.pitch = pitch

proc SetAudioStreamPan*(stream: AudioStream, pan: float32) =
  ## Set pan for audio stream (0.0 left, 0.5 centered, 1.0 right).
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    if v != nil: v.pan = clamp(pan, 0.0'f32, 1.0'f32)

proc SetAudioStreamBufferSizeDefault*(size: int) =
  ## Default size (in frames) for new audio streams.
  ensureLock()
  withLock:
    if size > 0: defaultBufferFrames = size

proc SetAudioStreamCallback*(stream: AudioStream,
                             callback: AudioCallback) =
  ## Audio thread callback to request new data: fill `frames` frames
  ## (the stream's buffer size) in the stream's sample format.
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    if v != nil:
      v.callback = callback
      # Preallocate the callback scratch here, on the caller's thread:
      # the mixer runs on SDL's audio thread and must not allocate
      # (Nim 2.2.14 ORC segfaults on seq growth from a foreign thread).
      let cbBytes = v.bufferFrames * v.channels * (v.sampleSize div 8)
      if v.cbBuf.len < cbBytes: v.cbBuf.setLen(cbBytes)
      if voiceBuf.len < v.bufferFrames * v.channels:
        voiceBuf.setLen(v.bufferFrames * v.channels)

# -------------------------------------------------------------- processors
proc AttachAudioStreamProcessor*(stream: AudioStream,
                                 processor: AudioCallback) =
  ## Attach audio stream processor to stream; it receives the stream's
  ## samples as interleaved float32 stereo at the mix rate, in place,
  ## before volume/pan. Works for Sound.stream and Music.stream too.
  if processor == nil: return
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    if v != nil: v.processors.add(processor)

proc DetachAudioStreamProcessor*(stream: AudioStream,
                                 processor: AudioCallback) =
  ## Detach audio stream processor from stream.
  ensureLock()
  withLock:
    let v = findVoice(stream.internalId)
    if v != nil:
      for i, p in v.processors:
        if p == processor:
          v.processors.delete(i)
          break

proc AttachAudioMixedProcessor*(processor: AudioCallback) =
  ## Attach audio stream processor to the entire audio pipeline; it
  ## receives the final mix as interleaved float32 stereo, in place,
  ## after master volume. Processors run in attach order.
  if processor == nil: return
  ensureLock()
  withLock: mixedProcessors.add(processor)

proc DetachAudioMixedProcessor*(processor: AudioCallback) =
  ## Detach audio stream processor from the entire audio pipeline.
  ensureLock()
  withLock:
    for i, p in mixedProcessors:
      if p == processor:
        mixedProcessors.delete(i)
        break
