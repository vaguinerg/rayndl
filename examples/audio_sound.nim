## audio_sound — play a sound (equivalent to raylib's
## audio_sound_loading example). If a file named "sound.wav" (or
## .mp3/.ogg/.flac) exists in the working directory it is loaded;
## otherwise a short sine beep is generated, so the example always
## works with no external files. Press SPACE or click to play again.
import std/math
import rayndl

proc makeBeep(): Sound =
  ## One second of 440 Hz sine, 16-bit mono, with a fade-out.
  let sampleRate = 22050
  var wave = Wave(frameCount: sampleRate.uint32,
                  sampleRate: sampleRate.uint32, sampleSize: 16,
                  channels: 1)
  wave.data = newSeq[uint8](sampleRate * 2)
  for i in 0 ..< sampleRate:
    let t = i.float32 / sampleRate.float32
    let envelope = 1.0'f32 - t
    let sample = int16(sin(2 * PI.float32 * 440 * t) * envelope * 12000)
    wave.data[i * 2] = uint8(sample.uint16 and 0xff)
    wave.data[i * 2 + 1] = uint8(sample.uint16 shr 8)
  result = LoadSoundFromWave(wave)
  UnloadWave(wave)

proc run() =
  InitWindow(800, 450, "rayndl [audio] example - sound")
  InitAudioDevice()

  var sound: Sound
  var source = "generated 440 Hz beep"
  for name in ["sound.wav", "sound.mp3", "sound.ogg", "sound.flac"]:
    if FileExists(name):
      sound = LoadSound(name)
      source = name
      break
  if not IsSoundValid(sound):
    sound = makeBeep()

  PlaySound(sound)
  SetTargetFPS(60)
  while not WindowShouldClose():
    if IsKeyPressed(KEY_SPACE) or
        IsMouseButtonPressed(MOUSE_BUTTON_LEFT):
      PlaySound(sound)
    BeginDrawing()
    ClearBackground(RAYWHITE)
    DrawText("Sound: " & source, 190, 170, 20, DARKGRAY)
    DrawText(if IsSoundPlaying(sound): "Playing..."
             else: "Press SPACE or click to play", 190, 210, 20,
             if IsSoundPlaying(sound): MAROON else: LIGHTGRAY)
    EndDrawing()

  UnloadSound(sound)
  CloseAudioDevice()
  CloseWindow()

rayndlMain: run()
