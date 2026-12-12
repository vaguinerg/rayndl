## test_audio — rayndl audio module tests (no GPU needed).
## Run with the SDL dummy audio driver:
##   SDL_AUDIODRIVER=dummy nim c -r tests/test_audio.nim
## (LD_LIBRARY_PATH must find libSDL3, as for the other tests.)
## mp3/ogg/flac decode checks use ffmpeg to encode, when available;
## otherwise they are skipped. The XM check uses raylib's example file
## when present in the sibling checkout, otherwise it is skipped.

import std/[math, os, osproc, strutils]
import rayndl/audio

var failures = 0
var checks = 0
proc check(cond: bool, name: string) =
  inc checks
  if cond:
    echo "  ok: ", name
  else:
    inc failures
    echo "  FAILED: ", name

proc approx(a, b, eps: float32): bool = abs(a - b) <= eps

let tmpDir = getTempDir() / "rayndl_test_audio"
createDir(tmpDir)

proc makeSine(seconds: float32, rate, channels: int,
              freq = 440.0'f32, amp = 0.5'f32): Wave =
  let frames = int(seconds * rate.float32)
  result = Wave(frameCount: frames.uint32, sampleRate: rate.uint32,
                sampleSize: 16, channels: channels.uint32)
  result.data.setLen(frames * channels * 2)
  for f in 0 ..< frames:
    let s = amp * sin(2 * PI.float32 * freq * f.float32 / rate.float32)
    for c in 0 ..< channels:
      cast[ptr UncheckedArray[int16]](addr result.data[0])[f * channels + c] =
        int16(s * 32767)

proc peakOf(wave: Wave): float32 =
  var samples = LoadWaveSamples(wave)
  for s in samples: result = max(result, abs(s))
  UnloadWaveSamples(samples)

# ------------------------------------------------------------- wave basics
echo "== Wave (no device) =="
var sine = makeSine(0.5, 44100, 1)
check(IsWaveValid(sine), "IsWaveValid generated sine")
check(approx(peakOf(sine), 0.5, 0.02), "LoadWaveSamples peak ~0.5")

let wavPath = tmpDir / "sine.wav"
check(ExportWave(sine, wavPath), "ExportWave")
var loaded = LoadWave(wavPath)
check(IsWaveValid(loaded) and loaded.frameCount == sine.frameCount and
      loaded.sampleRate == 44100 and loaded.channels == 1,
      "LoadWave roundtrip header")
check(approx(peakOf(loaded), 0.5, 0.02), "LoadWave roundtrip peak")

let wavBytes = readFile(wavPath)
var byteSeq = newSeq[uint8](wavBytes.len)
copyMem(addr byteSeq[0], unsafeAddr wavBytes[0], wavBytes.len)
var fromMem = LoadWaveFromMemory(".wav", byteSeq)
check(IsWaveValid(fromMem) and fromMem.frameCount == sine.frameCount,
      "LoadWaveFromMemory")
var sniffed = LoadWaveFromMemory("", byteSeq)
check(IsWaveValid(sniffed), "LoadWaveFromMemory magic sniffing")

var copy = WaveCopy(sine)
check(copy.frameCount == sine.frameCount and copy.data == sine.data,
      "WaveCopy")
WaveCrop(copy, 4410, 4410 + 11025)
check(copy.frameCount == 11025, "WaveCrop frame count")
WaveFormat(copy, 22050, 8, 2)
check(copy.sampleRate == 22050 and copy.sampleSize == 8 and
      copy.channels == 2 and abs(copy.frameCount.int - 5513) <= 2,
      "WaveFormat rate/size/channels")
check(approx(peakOf(copy), 0.5, 0.05), "WaveFormat keeps amplitude")
WaveFormat(copy, 44100, 32, 1)
check(copy.sampleSize == 32 and copy.channels == 1 and
      approx(peakOf(copy), 0.5, 0.05), "WaveFormat to float32 mono")
check(ExportWave(copy, tmpDir / "float.wav"), "ExportWave float32")
var floatLoaded = LoadWave(tmpDir / "float.wav")
check(IsWaveValid(floatLoaded) and approx(peakOf(floatLoaded), 0.5, 0.02),
      "float32 WAV decodes back")

check(ExportWaveAsCode(sine, tmpDir / "sine.h"), "ExportWaveAsCode")
check(readFile(tmpDir / "sine.h").contains("frameCount = 22050"),
      "ExportWaveAsCode content")
UnloadWave(copy)
check(not IsWaveValid(copy), "UnloadWave")

# ------------------------------------------------------------------ device
echo "== device + Sound =="
InitAudioDevice()
check(IsAudioDeviceReady(), "IsAudioDeviceReady")
SetMasterVolume(0.8)
check(approx(GetMasterVolume(), 0.8, 0.001), "Set/GetMasterVolume")
SetMasterVolume(1.0)

var mixPeak = 0.0'f32
proc capturePeak(bufferData: pointer, frames: uint32) {.cdecl.} =
  let buf = cast[ptr UncheckedArray[float32]](bufferData)
  for i in 0 ..< frames.int * 2:
    if abs(buf[i]) > mixPeak: mixPeak = abs(buf[i])
AttachAudioMixedProcessor(capturePeak)

var longSine = makeSine(1.0, 44100, 2)
var sound = LoadSoundFromWave(longSine)
check(IsSoundValid(sound), "IsSoundValid")
mixPeak = 0
PlaySound(sound)
sleep(200)
check(IsSoundPlaying(sound), "IsSoundPlaying while playing")
check(mixPeak > 0.2, "mixed processor sees sound (peak " & $mixPeak & ")")
PauseSound(sound)
sleep(50)
check(not IsSoundPlaying(sound), "PauseSound")
mixPeak = 0
sleep(150)
check(mixPeak < 0.01, "paused sound is silent")
ResumeSound(sound)
sleep(100)
check(IsSoundPlaying(sound) and mixPeak > 0.2, "ResumeSound")
StopSound(sound)
check(not IsSoundPlaying(sound), "StopSound")

# stream processor that zeroes its voice
proc zeroOut(bufferData: pointer, frames: uint32) {.cdecl.} =
  zeroMem(bufferData, frames.int * 2 * sizeof(float32))
AttachAudioStreamProcessor(sound.stream, zeroOut)
mixPeak = 0
PlaySound(sound)
sleep(200)
check(IsSoundPlaying(sound) and mixPeak < 0.01,
      "stream processor zeroes the voice")
DetachAudioStreamProcessor(sound.stream, zeroOut)
StopSound(sound)
mixPeak = 0
PlaySound(sound)
sleep(150)
check(mixPeak > 0.2, "DetachAudioStreamProcessor restores audio")
StopSound(sound)

# alias + pitch/volume/pan + UpdateSound
var alias = LoadSoundAlias(sound)
check(IsSoundValid(alias), "LoadSoundAlias valid")
SetSoundVolume(alias, 0.5)
SetSoundPan(alias, 0.0)
SetSoundPitch(alias, 4.0) # 1s sound ends in ~0.25s
PlaySound(alias)
sleep(600)
check(not IsSoundPlaying(alias), "pitch 4 sound finished early")
UnloadSoundAlias(alias)
check(IsSoundValid(sound), "source survives UnloadSoundAlias")

var silent = LoadSoundFromWave(longSine)
var zeros = newSeq[int16](44100 * 2)
UpdateSound(silent, addr zeros[0], 44100)
mixPeak = 0
PlaySound(silent)
sleep(150)
check(mixPeak < 0.01, "UpdateSound replaced samples with silence")
StopSound(silent)
UnloadSound(silent)
check(not IsSoundValid(silent), "UnloadSound invalidates")

var fileSound = LoadSound(wavPath)
check(IsSoundValid(fileSound), "LoadSound from file")
UnloadSound(fileSound)
UnloadSound(sound)

# ------------------------------------------------------------------- Music
echo "== Music =="
var musicWave = makeSine(2.0, 44100, 2, freq = 220)
let musicPath = tmpDir / "music.wav"
discard ExportWave(musicWave, musicPath)
var music = LoadMusicStream(musicPath)
check(IsMusicValid(music), "IsMusicValid")
check(approx(GetMusicTimeLength(music), 2.0, 0.05),
      "GetMusicTimeLength ~2s (" & $GetMusicTimeLength(music) & ")")
check(music.looping, "music looping by default")
SetMusicVolume(music, 0.9)
SetMusicPan(music, 0.5)
SetMusicPitch(music, 1.0)
PlayMusicStream(music)
for i in 0 ..< 5:
  UpdateMusicStream(music)
  sleep(60)
check(IsMusicPlaying(music) and IsMusicStreamPlaying(music),
      "IsMusicPlaying")
check(GetMusicTimePlayed(music) > 0.15,
      "GetMusicTimePlayed advances (" & $GetMusicTimePlayed(music) & ")")
SeekMusicStream(music, 1.5)
check(approx(GetMusicTimePlayed(music), 1.5, 0.1),
      "SeekMusicStream to 1.5s (" & $GetMusicTimePlayed(music) & ")")
PauseMusicStream(music)
sleep(50)
let pausedAt = GetMusicTimePlayed(music)
sleep(200)
check(not IsMusicPlaying(music) and
      approx(GetMusicTimePlayed(music), pausedAt, 0.05),
      "PauseMusicStream freezes time")
ResumeMusicStream(music)
sleep(100)
check(IsMusicPlaying(music), "ResumeMusicStream")

# looping wraps; non-looping ends
SeekMusicStream(music, 1.85)
for i in 0 ..< 8:
  UpdateMusicStream(music)
  sleep(60)
check(IsMusicPlaying(music) and GetMusicTimePlayed(music) < 1.0,
      "looping music wraps (" & $GetMusicTimePlayed(music) & ")")
music.looping = false
UpdateMusicStream(music)
SeekMusicStream(music, 1.85)
for i in 0 ..< 10:
  UpdateMusicStream(music)
  sleep(60)
check(not IsMusicPlaying(music), "non-looping music ends")
check(approx(GetMusicTimePlayed(music), 2.0, 0.1),
      "time played at end ~2s")
PlayMusicStream(music) # restarts after ending
sleep(100)
check(IsMusicPlaying(music) and GetMusicTimePlayed(music) < 0.5,
      "PlayMusicStream restarts after end")
StopMusicStream(music)
check(not IsMusicPlaying(music) and GetMusicTimePlayed(music) < 0.05,
      "StopMusicStream rewinds")
UnloadMusicStream(music)
check(not IsMusicValid(music), "UnloadMusicStream invalidates")

var musicMem = LoadMusicStreamFromMemory(".wav", byteSeq)
check(IsMusicValid(musicMem) and
      approx(GetMusicTimeLength(musicMem), 0.5, 0.05),
      "LoadMusicStreamFromMemory")
UnloadMusicStream(musicMem)

# ------------------------------------------------------------- AudioStream
echo "== AudioStream =="
SetAudioStreamBufferSizeDefault(4096)
var stream = LoadAudioStream(44100, 16, 1)
check(IsAudioStreamValid(stream), "IsAudioStreamValid")
check(IsAudioStreamProcessed(stream), "empty stream needs refill")
var pcm = newSeq[int16](4096)
for i in 0 ..< 4096:
  pcm[i] = int16(0.4 * 32767 * sin(2 * PI.float32 * 440 * i.float32 / 44100))
UpdateAudioStream(stream, addr pcm[0], 4096)
check(not IsAudioStreamProcessed(stream), "filled stream not processed")
SetAudioStreamVolume(stream, 1.0)
SetAudioStreamPitch(stream, 1.0)
SetAudioStreamPan(stream, 0.5)
mixPeak = 0
PlayAudioStream(stream)
sleep(80)
check(IsAudioStreamPlaying(stream), "IsAudioStreamPlaying")
check(mixPeak > 0.1, "stream audio reaches mix (peak " & $mixPeak & ")")
sleep(300) # 4096 frames @44100 drains in ~93ms
check(IsAudioStreamProcessed(stream), "drained stream needs refill")
PauseAudioStream(stream)
check(not IsAudioStreamPlaying(stream), "PauseAudioStream")
ResumeAudioStream(stream)
check(IsAudioStreamPlaying(stream), "ResumeAudioStream")
StopAudioStream(stream)
check(not IsAudioStreamPlaying(stream), "StopAudioStream")
UnloadAudioStream(stream)
check(not IsAudioStreamValid(stream), "UnloadAudioStream invalidates")

var cbCount = 0
proc fillCallback(bufferData: pointer, frames: uint32) {.cdecl.} =
  inc cbCount
  let buf = cast[ptr UncheckedArray[int16]](bufferData)
  for i in 0 ..< frames.int:
    buf[i] = if (i div 50) mod 2 == 0: 12000'i16 else: -12000'i16
var cbStream = LoadAudioStream(44100, 16, 1)
SetAudioStreamCallback(cbStream, fillCallback)
mixPeak = 0
PlayAudioStream(cbStream)
sleep(400)
check(cbCount > 0, "SetAudioStreamCallback called (" & $cbCount & "x)")
check(mixPeak > 0.1, "callback audio reaches mix (peak " & $mixPeak & ")")
StopAudioStream(cbStream)
UnloadAudioStream(cbStream)

# mixed processor that zeroes everything downstream of capture
proc zeroMix(bufferData: pointer, frames: uint32) {.cdecl.} =
  zeroMem(bufferData, frames.int * 2 * sizeof(float32))
DetachAudioMixedProcessor(capturePeak)
AttachAudioMixedProcessor(zeroMix)
AttachAudioMixedProcessor(capturePeak) # after zeroMix: must see silence
var s2 = LoadSoundFromWave(longSine)
mixPeak = 0
PlaySound(s2)
sleep(200)
check(mixPeak < 0.01, "mixed processors run in attach order")
StopSound(s2)
UnloadSound(s2)
DetachAudioMixedProcessor(zeroMix)
DetachAudioMixedProcessor(capturePeak)

# ------------------------------------------- compressed formats via ffmpeg
echo "== mp3/ogg/flac (ffmpeg encode, if available) =="
if findExe("ffmpeg") != "":
  for (ext, args) in [("mp3", "-codec:a libmp3lame -q:a 4"),
                      ("ogg", "-codec:a libvorbis -q:a 4"),
                      ("flac", "-codec:a flac")]:
    let path = tmpDir / ("sine." & ext)
    let (outp, code) = execCmdEx("ffmpeg -y -v error -i " & wavPath &
                                 " " & args & " " & path)
    if code != 0:
      check(false, "ffmpeg encode " & ext & ": " & outp)
      continue
    var w = LoadWave(path)
    check(IsWaveValid(w) and w.sampleRate == 44100 and
          abs(w.frameCount.int - 22050) < 4410 and peakOf(w) > 0.3,
          "LoadWave ." & ext & " (" & $w.frameCount & " frames, peak " &
          $peakOf(w) & ")")
    var m = LoadMusicStream(path)
    check(IsMusicValid(m) and GetMusicTimeLength(m) > 0.3,
          "LoadMusicStream ." & ext & " length " & $GetMusicTimeLength(m))
    if IsMusicValid(m):
      m.looping = false
      PlayMusicStream(m)
      SeekMusicStream(m, 0.25)
      sleep(120)
      UpdateMusicStream(m)
      check(GetMusicTimePlayed(m) > 0.2,
            "music ." & ext & " seek+play (" & $GetMusicTimePlayed(m) & ")")
      StopMusicStream(m)
      UnloadMusicStream(m)
    UnloadWave(w)
else:
  echo "  skip: ffmpeg not found, mp3/ogg/flac decode not exercised"

# ------------------------------------------------------------ MOD (built)
echo "== MOD (generated in code) =="
proc makeMod(): seq[uint8] =
  ## Minimal ProTracker MOD: 1 pattern, 1 looping square-ish sample.
  result.setLen(1084 + 1024 + 512)
  let title = "rayndl test"
  for i, c in title: result[i] = uint8(c)
  # sample 1 header at 20: name 22, length(words) 2, finetune 1,
  # volume 1, loop start(words) 2, loop length(words) 2
  let sh = 20
  result[sh + 22] = 0; result[sh + 23] = 128 # 128 words = 256 bytes... use 256
  result[sh + 23] = 0; result[sh + 22] = 1   # 256 words = 512 bytes
  result[sh + 25] = 64                       # volume
  result[sh + 28] = 0; result[sh + 29] = 2   # loop length 2 words (no loop
                                             # in jar_mod terms is 1; use
                                             # full loop below)
  result[sh + 28] = 1; result[sh + 29] = 0   # loop length 256 words
  result[950] = 1                            # song length
  result[951] = 127                          # restart
  result[952] = 0                            # pattern order[0]
  for i, c in "M.K.": result[1080 + i] = uint8(c)
  # pattern at 1084: row 0, channel 0: sample 1, period 428 (C-2)
  let period = 428
  result[1084] = uint8((1 and 0xF0) or (period shr 8))
  result[1085] = uint8(period and 0xFF)
  result[1086] = uint8((1 and 0x0F) shl 4)
  result[1087] = 0
  # sample data: signed 8-bit square wave
  for i in 0 ..< 512:
    result[1084 + 1024 + i] = if (i div 32) mod 2 == 0: 100'u8
                              else: uint8(256 - 100)
let modBytes = makeMod()
var modMusic = LoadMusicStreamFromMemory(".mod", modBytes)
check(IsMusicValid(modMusic), "LoadMusicStreamFromMemory .mod")
if IsMusicValid(modMusic):
  check(GetMusicTimeLength(modMusic) > 0.5,
        "MOD length " & $GetMusicTimeLength(modMusic) & "s")
  PlayMusicStream(modMusic)
  sleep(300)
  UpdateMusicStream(modMusic)
  check(IsMusicPlaying(modMusic) and GetMusicTimePlayed(modMusic) > 0.1,
        "MOD plays (" & $GetMusicTimePlayed(modMusic) & "s)")
  SeekMusicStream(modMusic, 0)
  check(GetMusicTimePlayed(modMusic) < 0.05, "MOD seek to start")
  StopMusicStream(modMusic)
  UnloadMusicStream(modMusic)

# ------------------------------------------------- XM (raylib example file)
echo "== XM (if raylib example present) =="
let xmPath = currentSourcePath().parentDir() / ".." / ".." / "raylib-5.5" /
             "examples" / "audio" / "resources" / "mini1111.xm"
if fileExists(xmPath):
  var xm = LoadMusicStream(xmPath)
  check(IsMusicValid(xm), "LoadMusicStream .xm")
  if IsMusicValid(xm):
    check(GetMusicTimeLength(xm) > 1,
          "XM length " & $GetMusicTimeLength(xm) & "s")
    PlayMusicStream(xm)
    sleep(300)
    UpdateMusicStream(xm)
    check(IsMusicPlaying(xm) and GetMusicTimePlayed(xm) > 0.1,
          "XM plays (" & $GetMusicTimePlayed(xm) & "s)")
    SeekMusicStream(xm, 0)
    StopMusicStream(xm)
    UnloadMusicStream(xm)
else:
  echo "  skip: ", xmPath, " not found"

CloseAudioDevice()
check(not IsAudioDeviceReady(), "CloseAudioDevice")

echo ""
echo checks, " checks, ", failures, " failures"
if failures > 0: quit(1)
echo "ALL AUDIO TESTS PASSED"
