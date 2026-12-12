## raylib.lights - Some useful functions to deal with lights data
##
## LICENSE: zlib/libpng
##
## Copyright (c) 2017-2024 Victor Fisac (@victorfisac) and Ramon Santamaria (@raysan5)
##
## This software is provided "as-is", without any express or implied warranty. In no event
## will the authors be held liable for any damages arising from the use of this software.
##
## Permission is granted to anyone to use this software for any purpose, including commercial
## applications, and to alter it and redistribute it freely, subject to the following restrictions:
##
##   1. The origin of this software must not be misrepresented; you must not claim that you
##   wrote the original software. If you use this software in a product, an acknowledgment
##   in the product documentation would be appreciated but is not required.
##
##   2. Altered source versions must be plainly marked as such, and must not be misrepresented
##   as being the original software.
##
##   3. This notice may not be removed or altered from any source distribution.
##
## Nim translation of raylib 5.5 examples/shaders/rlights.h (the C
## header-only helper included by several shader examples).

import rayndl

const MAX_LIGHTS* = 4         # Max dynamic lights supported by shader

type
  Light* = object            # Light data
    `type`*: int
    enabled*: bool
    position*: Vector3
    target*: Vector3
    color*: Color
    attenuation*: float32
    # Shader locations
    enabledLoc*: int
    typeLoc*: int
    positionLoc*: int
    targetLoc*: int
    colorLoc*: int
    attenuationLoc*: int

  LightType* = enum          # Light type
    LIGHT_DIRECTIONAL = 0
    LIGHT_POINT

var lightsCount = 0          # Current amount of created lights

proc UpdateLightValues*(shader: Shader, light: Light) =
  ## Send light properties to shader
  ## NOTE: Light shader locations should be available
  # Send to shader light enabled state and type
  var enabled = if light.enabled: 1'i32 else: 0'i32
  SetShaderValue(shader, light.enabledLoc, enabled)
  var lightType = light.`type`.int32
  SetShaderValue(shader, light.typeLoc, lightType)

  # Send to shader light position values
  SetShaderValue(shader, light.positionLoc, light.position)

  # Send to shader light target position values
  SetShaderValue(shader, light.targetLoc, light.target)

  # Send to shader light color values
  let color = vec4(light.color.r.float32 / 255,
                   light.color.g.float32 / 255,
                   light.color.b.float32 / 255,
                   light.color.a.float32 / 255)
  SetShaderValue(shader, light.colorLoc, color)

proc CreateLight*(`type`: int, position, target: Vector3, color: Color,
                  shader: Shader): Light =
  ## Create a light and get shader locations
  if lightsCount < MAX_LIGHTS:
    result.enabled = true
    result.`type` = `type`
    result.position = position
    result.target = target
    result.color = color

    # NOTE: Lighting shader naming must be the provided ones
    result.enabledLoc = GetShaderLocation(shader,
        TextFormat("lights[%i].enabled", lightsCount))
    result.typeLoc = GetShaderLocation(shader,
        TextFormat("lights[%i].type", lightsCount))
    result.positionLoc = GetShaderLocation(shader,
        TextFormat("lights[%i].position", lightsCount))
    result.targetLoc = GetShaderLocation(shader,
        TextFormat("lights[%i].target", lightsCount))
    result.colorLoc = GetShaderLocation(shader,
        TextFormat("lights[%i].color", lightsCount))

    UpdateLightValues(shader, result)

    inc lightsCount
