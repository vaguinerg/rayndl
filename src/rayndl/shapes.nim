## shapes.nim — 2D shapes and collisions, raylib API and semantics.
## Angles in degrees, 0 = +X axis, increasing clockwise on screen
## (y pointing down), as in raylib.

import std/math
import ./types
import ./backend

proc segmentsFor(radius: float32): int =
  ## Adaptive tessellation (aggressive): segment count follows
  ## on-screen radius with a low cap; large circles read as
  ## polygons, which the SDF path below avoids for the common
  ## filled circle/ring/ellipse/rounded cases.
  clamp(int(radius * screenScale() * 0.35'f32), 8, 32)

# ------------------------------------------------------- shapes texture
# raylib draws shapes sampling a texture (a white pixel by default) so
# shapes can batch with a font atlas in a single draw call. We keep the
# same state and semantics: when a real texture is set, every shape
# vertex samples the center of the source rectangle (the intended use
# is a solid white rectangle, so the result is color * texel, exactly
# as in raylib; raylib spreads the rectangle's UVs across each shape,
# which only differs for a non-solid source rectangle).
var shapesTexture = Texture2D(id: 1, width: 1, height: 1, mipmaps: 1,
                              format: 7) # white pixel, as in raylib
var shapesTextureRec = rect(0, 0, 1, 1)
var shapesTextureIsDefault = true
  ## The default shapes texture is a fake white pixel with id 1;
  ## it must NOT resolve through the backend id registry, where
  ## id 1 is the first real texture created (usually the default
  ## font atlas) — shapes would sample the atlas and turn black.

proc SetShapesTexture*(texture: Texture2D, source: Rectangle) =
  ## Set texture and rectangle to be used on shapes drawing.
  ## An id of 0 or an empty source resets to the default white pixel.
  if texture.id == 0 or source.width == 0 or source.height == 0:
    shapesTexture = Texture2D(id: 1, width: 1, height: 1, mipmaps: 1,
                              format: 7)
    shapesTextureRec = rect(0, 0, 1, 1)
    shapesTextureIsDefault = true
  else:
    shapesTexture = texture
    shapesTextureRec = source
    shapesTextureIsDefault = false
proc GetShapesTexture*(): Texture2D =
  ## Get texture that is used for shapes drawing.
  shapesTexture
proc GetShapesTextureRectangle*(): Rectangle =
  ## Get texture source rectangle that is used for shapes drawing.
  shapesTextureRec

proc shapeBatch(prim: PrimKind, quad: bool = false) =
  if not shapesTextureIsDefault:
    shapesTexture = resolveTexture(shapesTexture)
  if shapesTexture.internalTex != nil:
    if shapesTexture.internalSampler == nil:
      shapesTexture.internalSampler =
        samplerFor(shapesTexture.internalFilter, shapesTexture.internalWrap)
    batchBegin(prim, tkColor, shapesTexture.internalTex,
               shapesTexture.internalSampler, slim = true,
               quad = quad)
  else:
    batchBegin(prim, slim = true, quad = quad)
proc shapeUv(): Vector2 =
  if shapesTexture.internalTex != nil and shapesTexture.width > 0 and
     shapesTexture.height > 0:
    vec2((shapesTextureRec.x + shapesTextureRec.width / 2) /
           shapesTexture.width.float32,
         (shapesTextureRec.y + shapesTextureRec.height / 2) /
           shapesTexture.height.float32)
  else:
    vec2(0, 0)
proc shapeVert(p: Vector2, col: Color) =
  vert2d(p, col, shapeUv())
proc shapeTri(a, b, c: Vector2, col: Color) =
  if not visible2dPoints([a, b, c]): return
  shapeBatch(pkTri)
  shapeVert(a, col); shapeVert(b, col); shapeVert(c, col)
proc shapeQuad(a, b, c, d: Vector2, col: Color) =
  ## a-b-c-d in order (perimeter): one quad, 4 slim vertices +
  ## 6 indices on the slim path.
  if not visible2dPoints([a, b, c, d]): return
  shapeBatch(pkTri, quad = true)
  let uv = shapeUv()
  quad2dUv(a, b, c, d, col, [uv, uv, uv, uv])
proc shapeLine(a, b: Vector2, col: Color) =
  if not visible2dPoints([a, b]): return
  shapeBatch(pkLine)
  shapeVert(a, col); shapeVert(b, col)
proc shapeThickLine(a, b: Vector2, thick: float32, col: Color) =
  let d = b - a
  let len = d.length
  if len < 1e-6: return
  let n = vec2(-d.y / len, d.x / len) * (thick / 2)
  shapeQuad(a + n, b + n, b - n, a - n, col)

proc circleBounds(center: Vector2, radius: float32): Rectangle =
  rect(center.x - radius, center.y - radius, radius * 2, radius * 2)

proc DrawPixelV*(position: Vector2, color: Color) =
  let s = 1.0'f32 / screenScale()
  shapeQuad(position, vec2(position.x + s, position.y),
         vec2(position.x + s, position.y + s),
         vec2(position.x, position.y + s), color)
proc DrawPixel*(posX, posY: int, color: Color) =
  DrawPixelV(vec2(posX.float32, posY.float32), color)

proc DrawLine*(startPosX, startPosY, endPosX, endPosY: int, color: Color) =
  shapeLine(vec2(startPosX.float32, startPosY.float32),
         vec2(endPosX.float32, endPosY.float32), color)
proc DrawLineV*(startPos, endPos: Vector2, color: Color) =
  shapeLine(startPos, endPos, color)
proc DrawLineEx*(startPos, endPos: Vector2, thick: float32, color: Color) =
  shapeThickLine(startPos, endPos, thick, color)
proc DrawLineBezier*(startPos, endPos: Vector2, thick: float32,
                     color: Color) =
  ## Cubic Bezier with control points as in raylib
  ## (start + (end-start)/2 in x, etc. — see rshapes.c).
  let c1 = vec2(startPos.x + (endPos.x - startPos.x) / 2, startPos.y)
  let c2 = vec2(endPos.x - (endPos.x - startPos.x) / 2, endPos.y)
  if not visible2dPointsPrecheck([startPos, c1, c2, endPos],
                                 abs(thick) / 2): return
  const Steps = 24
  var prev = startPos
  for i in 1 .. Steps:
    let t = i.float32 / Steps.float32
    let mt = 1 - t
    let p = vec2(
      mt*mt*mt*startPos.x + 3*mt*mt*t*c1.x + 3*mt*t*t*c2.x + t*t*t*endPos.x,
      mt*mt*mt*startPos.y + 3*mt*mt*t*c1.y + 3*mt*t*t*c2.y + t*t*t*endPos.y)
    shapeThickLine(prev, p, thick, color)
    prev = p
proc DrawLineStrip*(points: openArray[Vector2], color: Color) =
  if points.len >= 2 and not visible2dPointsPrecheck(points): return
  for i in 0 ..< points.len - 1:
    shapeLine(points[i], points[i + 1], color)

proc DrawCircleSector*(center: Vector2, radius, startAngle, endAngle: float32,
                       segments: int, color: Color) =
  if not visible2dPrecheck(circleBounds(center, radius)): return
  let segs = if segments > 0: segments else: segmentsFor(radius)
  shapeBatch(pkTri)
  for i in 0 ..< segs:
    let a0 = (startAngle + (endAngle - startAngle) * i.float32 /
              segs.float32) * DEG2RAD
    let a1 = (startAngle + (endAngle - startAngle) * (i + 1).float32 /
              segs.float32) * DEG2RAD
    shapeVert(center, color)
    shapeVert(vec2(center.x + cos(a0) * radius, center.y + sin(a0) * radius),
           color)
    shapeVert(vec2(center.x + cos(a1) * radius, center.y + sin(a1) * radius),
           color)
proc DrawCircleSectorLines*(center: Vector2, radius, startAngle,
                            endAngle: float32, segments: int,
                            color: Color) =
  if not visible2dPrecheck(circleBounds(center, radius)): return
  let segs = if segments > 0: segments else: segmentsFor(radius)
  var prev = vec2(center.x + cos(startAngle * DEG2RAD) * radius,
                  center.y + sin(startAngle * DEG2RAD) * radius)
  shapeLine(center, prev, color)
  for i in 1 .. segs:
    let a = (startAngle + (endAngle - startAngle) * i.float32 /
             segs.float32) * DEG2RAD
    let p = vec2(center.x + cos(a) * radius, center.y + sin(a) * radius)
    shapeLine(prev, p, color)
    prev = p
  shapeLine(prev, center, color)
proc DrawCircleGradient*(centerX, centerY: int, radius: float32,
                         inner, outer: Color) =
  let center = vec2(centerX.float32, centerY.float32)
  if not visible2dPrecheck(circleBounds(center, radius)): return
  let segs = segmentsFor(radius)
  shapeBatch(pkTri)
  for i in 0 ..< segs:
    let a0 = i.float32 / segs.float32 * 2 * PI_F
    let a1 = (i + 1).float32 / segs.float32 * 2 * PI_F
    shapeVert(center, inner)
    shapeVert(vec2(center.x + cos(a0) * radius, center.y + sin(a0) * radius),
           outer)
    shapeVert(vec2(center.x + cos(a1) * radius, center.y + sin(a1) * radius),
           outer)
proc DrawCircleV*(center: Vector2, radius: float32, color: Color) =
  if not begin2DCullingGate(circleBounds(center, radius)): return
  defer: end2DCullingGate()
  if shapesTextureIsDefault:
    shapeBatch(pkTri, quad = true)
    if sdfQuad2d(rect(center.x - radius, center.y - radius,
                      radius * 2, radius * 2), color, 3):
      return
  DrawCircleSector(center, radius, 0, 360, 0, color)
proc DrawCircle*(centerX, centerY: int, radius: float32, color: Color) =
  DrawCircleV(vec2(centerX.float32, centerY.float32), radius, color)
proc DrawCircleLinesV*(center: Vector2, radius: float32, color: Color) =
  if not visible2dPrecheck(circleBounds(center, radius)): return
  let segs = segmentsFor(radius)
  shapeBatch(pkLine)
  for i in 0 ..< segs:
    let a0 = i.float32 / segs.float32 * 2 * PI_F
    let a1 = (i + 1).float32 / segs.float32 * 2 * PI_F
    shapeVert(vec2(center.x + cos(a0) * radius, center.y + sin(a0) * radius),
           color)
    shapeVert(vec2(center.x + cos(a1) * radius, center.y + sin(a1) * radius),
           color)
proc DrawCircleLines*(centerX, centerY: int, radius: float32,
                      color: Color) =
  DrawCircleLinesV(vec2(centerX.float32, centerY.float32), radius, color)

proc DrawEllipse*(centerX, centerY: int, radiusH, radiusV: float32,
                  color: Color) =
  if not begin2DCullingGate(rect(centerX.float32 - radiusH,
      centerY.float32 - radiusV, radiusH * 2, radiusV * 2)): return
  defer: end2DCullingGate()
  if shapesTextureIsDefault:
    shapeBatch(pkTri, quad = true)
    if sdfQuad2d(rect(centerX.float32 - radiusH,
                      centerY.float32 - radiusV,
                      radiusH * 2, radiusV * 2), color, 3):
      return
  let center = vec2(centerX.float32, centerY.float32)
  let segs = segmentsFor(max(radiusH, radiusV))
  shapeBatch(pkTri)
  for i in 0 ..< segs:
    let a0 = i.float32 / segs.float32 * 2 * PI_F
    let a1 = (i + 1).float32 / segs.float32 * 2 * PI_F
    shapeVert(center, color)
    shapeVert(vec2(center.x + cos(a0) * radiusH, center.y + sin(a0) * radiusV),
           color)
    shapeVert(vec2(center.x + cos(a1) * radiusH, center.y + sin(a1) * radiusV),
           color)
proc DrawEllipseLines*(centerX, centerY: int, radiusH, radiusV: float32,
                       color: Color) =
  if not visible2dPrecheck(rect(centerX.float32 - radiusH,
      centerY.float32 - radiusV, radiusH * 2, radiusV * 2)): return
  let center = vec2(centerX.float32, centerY.float32)
  let segs = segmentsFor(max(radiusH, radiusV))
  shapeBatch(pkLine)
  for i in 0 ..< segs:
    let a0 = i.float32 / segs.float32 * 2 * PI_F
    let a1 = (i + 1).float32 / segs.float32 * 2 * PI_F
    shapeVert(vec2(center.x + cos(a0) * radiusH, center.y + sin(a0) * radiusV),
           color)
    shapeVert(vec2(center.x + cos(a1) * radiusH, center.y + sin(a1) * radiusV),
           color)

proc DrawRing*(center: Vector2, innerRadius, outerRadius, startAngle,
               endAngle: float32, segments: int, color: Color) =
  if not begin2DCullingGate(circleBounds(center, outerRadius)): return
  defer: end2DCullingGate()
  if shapesTextureIsDefault and segments <= 0 and
     abs(abs(endAngle - startAngle) - 360) < 0.01 and
     outerRadius > 0:
    shapeBatch(pkTri, quad = true)
    if sdfQuad2d(rect(center.x - outerRadius,
                      center.y - outerRadius,
                      outerRadius * 2, outerRadius * 2),
                 color, 4, innerRadius / outerRadius):
      return
  let segs = if segments > 0: segments else: segmentsFor(outerRadius)
  shapeBatch(pkTri)
  for i in 0 ..< segs:
    let a0 = (startAngle + (endAngle - startAngle) * i.float32 /
              segs.float32) * DEG2RAD
    let a1 = (startAngle + (endAngle - startAngle) * (i + 1).float32 /
              segs.float32) * DEG2RAD
    let i0 = vec2(center.x + cos(a0) * innerRadius,
                  center.y + sin(a0) * innerRadius)
    let o0 = vec2(center.x + cos(a0) * outerRadius,
                  center.y + sin(a0) * outerRadius)
    let i1 = vec2(center.x + cos(a1) * innerRadius,
                  center.y + sin(a1) * innerRadius)
    let o1 = vec2(center.x + cos(a1) * outerRadius,
                  center.y + sin(a1) * outerRadius)
    shapeVert(i0, color); shapeVert(o0, color); shapeVert(o1, color)
    shapeVert(i0, color); shapeVert(o1, color); shapeVert(i1, color)
proc DrawRingLines*(center: Vector2, innerRadius, outerRadius, startAngle,
                    endAngle: float32, segments: int, color: Color) =
  if not visible2dPrecheck(circleBounds(center, outerRadius)): return
  let segs = if segments > 0: segments else: segmentsFor(outerRadius)
  for i in 0 ..< segs:
    let a0 = (startAngle + (endAngle - startAngle) * i.float32 /
              segs.float32) * DEG2RAD
    let a1 = (startAngle + (endAngle - startAngle) * (i + 1).float32 /
              segs.float32) * DEG2RAD
    shapeLine(vec2(center.x + cos(a0) * innerRadius,
                center.y + sin(a0) * innerRadius),
           vec2(center.x + cos(a1) * innerRadius,
                center.y + sin(a1) * innerRadius), color)
    shapeLine(vec2(center.x + cos(a0) * outerRadius,
                center.y + sin(a0) * outerRadius),
           vec2(center.x + cos(a1) * outerRadius,
                center.y + sin(a1) * outerRadius), color)
  let a0 = startAngle * DEG2RAD
  let a1 = endAngle * DEG2RAD
  shapeLine(vec2(center.x + cos(a0) * innerRadius,
              center.y + sin(a0) * innerRadius),
         vec2(center.x + cos(a0) * outerRadius,
              center.y + sin(a0) * outerRadius), color)
  shapeLine(vec2(center.x + cos(a1) * innerRadius,
              center.y + sin(a1) * innerRadius),
         vec2(center.x + cos(a1) * outerRadius,
              center.y + sin(a1) * outerRadius), color)

proc DrawRectangleRec*(rec: Rectangle, color: Color) =
  shapeQuad(vec2(rec.x, rec.y), vec2(rec.x + rec.width, rec.y),
         vec2(rec.x + rec.width, rec.y + rec.height),
         vec2(rec.x, rec.y + rec.height), color)
proc DrawRectangle*(posX, posY, width, height: int, color: Color) =
  DrawRectangleRec(rect(posX.float32, posY.float32, width.float32,
                        height.float32), color)
proc DrawRectangleV*(position, size: Vector2, color: Color) =
  DrawRectangleRec(rect(position.x, position.y, size.x, size.y), color)
proc DrawRectanglePro*(rec: Rectangle, origin: Vector2, rotation: float32,
                       color: Color) =
  let a = rotation * DEG2RAD
  let ca = cos(a); let sa = sin(a)
  proc rot(p: Vector2): Vector2 =
    let dx = p.x - origin.x
    let dy = p.y - origin.y
    vec2(rec.x + ca * dx - sa * dy, rec.y + sa * dx + ca * dy)
  shapeQuad(rot(vec2(0, 0)), rot(vec2(rec.width, 0)),
         rot(vec2(rec.width, rec.height)), rot(vec2(0, rec.height)), color)
proc DrawRectangleGradientEx*(rec: Rectangle, topLeft, bottomLeft,
                              topRight, bottomRight: Color) =
  if not visible2d(rec): return
  shapeBatch(pkTri)
  shapeVert(vec2(rec.x, rec.y), topLeft)
  shapeVert(vec2(rec.x + rec.width, rec.y), topRight)
  shapeVert(vec2(rec.x + rec.width, rec.y + rec.height), bottomRight)
  shapeVert(vec2(rec.x, rec.y), topLeft)
  shapeVert(vec2(rec.x + rec.width, rec.y + rec.height), bottomRight)
  shapeVert(vec2(rec.x, rec.y + rec.height), bottomLeft)
proc DrawRectangleGradientV*(posX, posY, width, height: int,
                             top, bottom: Color) =
  DrawRectangleGradientEx(rect(posX.float32, posY.float32, width.float32,
                               height.float32), top, bottom, top, bottom)
proc DrawRectangleGradientH*(posX, posY, width, height: int,
                             left, right: Color) =
  DrawRectangleGradientEx(rect(posX.float32, posY.float32, width.float32,
                               height.float32), left, left, right, right)
proc DrawRectangleLines*(posX, posY, width, height: int, color: Color) =
  if not visible2dPrecheck(rect(posX.float32, posY.float32,
                                width.float32, height.float32)): return
  let x = posX.float32; let y = posY.float32
  let w = width.float32; let h = height.float32
  shapeLine(vec2(x, y), vec2(x + w, y), color)
  shapeLine(vec2(x + w, y), vec2(x + w, y + h), color)
  shapeLine(vec2(x + w, y + h), vec2(x, y + h), color)
  shapeLine(vec2(x, y + h), vec2(x, y), color)
proc DrawRectangleLinesEx*(rec: Rectangle, lineThick: float32,
                           color: Color) =
  if not visible2dPrecheck(rec): return
  let t = lineThick
  DrawRectangleRec(rect(rec.x, rec.y, rec.width, t), color)
  DrawRectangleRec(rect(rec.x, rec.y + rec.height - t, rec.width, t), color)
  DrawRectangleRec(rect(rec.x, rec.y + t, t, rec.height - 2 * t), color)
  DrawRectangleRec(rect(rec.x + rec.width - t, rec.y + t, t,
                        rec.height - 2 * t), color)

proc roundedPoints(rec: Rectangle, roundness: float32,
                   segments: int): seq[Vector2] =
  ## Perimeter points (clockwise from the top-left corner).
  let r = min(rec.width, rec.height) / 2 * clamp(roundness, 0, 1)
  let segs = max(segments, 1)
  let corners = [
    (vec2(rec.x + rec.width - r, rec.y + r), -90.0'f32),
    (vec2(rec.x + rec.width - r, rec.y + rec.height - r), 0.0'f32),
    (vec2(rec.x + r, rec.y + rec.height - r), 90.0'f32),
    (vec2(rec.x + r, rec.y + r), 180.0'f32)]
  for (c, start) in corners:
    for i in 0 .. segs:
      let a = (start + 90.0'f32 * i.float32 / segs.float32) * DEG2RAD
      result.add vec2(c.x + cos(a) * r, c.y + sin(a) * r)

proc DrawRectangleRounded*(rec: Rectangle, roundness: float32,
                           segments: int, color: Color) =
  if not begin2DCullingGate(rec): return
  defer: end2DCullingGate()
  if shapesTextureIsDefault and rec.height > 0:
    shapeBatch(pkTri, quad = true)
    let r = min(rec.width, rec.height) / 2 *
            clamp(roundness, 0, 1)
    if sdfQuad2d(rec, color, 5, r / rec.height):
      return
  let pts = roundedPoints(rec, roundness, segments)
  let center = vec2(rec.x + rec.width / 2, rec.y + rec.height / 2)
  shapeBatch(pkTri)
  for i in 0 ..< pts.len:
    shapeVert(center, color)
    shapeVert(pts[i], color)
    shapeVert(pts[(i + 1) mod pts.len], color)
proc DrawRectangleRoundedLinesEx*(rec: Rectangle, roundness: float32,
                                  segments: int, lineThick: float32,
                                  color: Color) =
  if not visible2dPrecheck(rec, abs(lineThick) / 2 *
                           screenScale()): return
  let pts = roundedPoints(rec, roundness, segments)
  for i in 0 ..< pts.len:
    shapeThickLine(pts[i], pts[(i + 1) mod pts.len], lineThick, color)
proc DrawRectangleRoundedLines*(rec: Rectangle, roundness: float32,
                                segments: int, color: Color) =
  if not visible2dPrecheck(rec): return
  let pts = roundedPoints(rec, roundness, segments)
  for i in 0 ..< pts.len:
    shapeLine(pts[i], pts[(i + 1) mod pts.len], color)

proc DrawTriangle*(v1, v2, v3: Vector2, color: Color) =
  shapeTri(v1, v2, v3, color)
proc DrawTriangleLines*(v1, v2, v3: Vector2, color: Color) =
  if not visible2dPointsPrecheck([v1, v2, v3]): return
  shapeLine(v1, v2, color); shapeLine(v2, v3, color); shapeLine(v3, v1, color)
proc DrawTriangleFan*(points: openArray[Vector2], color: Color) =
  if points.len >= 3 and not visible2dPointsPrecheck(points): return
  for i in 1 ..< points.len - 1:
    shapeTri(points[0], points[i], points[i + 1], color)
proc DrawTriangleStrip*(points: openArray[Vector2], color: Color) =
  if points.len >= 3 and not visible2dPointsPrecheck(points): return
  for i in 0 ..< points.len - 2:
    shapeTri(points[i], points[i + 1], points[i + 2], color)

proc polyPoint(center: Vector2, radius, rotation: float32,
               i, sides: int): Vector2 =
  let a = (rotation + 360.0'f32 * i.float32 / sides.float32 - 90) * DEG2RAD
  vec2(center.x + cos(a) * radius, center.y + sin(a) * radius)
proc DrawPoly*(center: Vector2, sides: int, radius, rotation: float32,
               color: Color) =
  if sides < 3: return
  if not visible2dPrecheck(circleBounds(center, radius)): return
  shapeBatch(pkTri)
  for i in 0 ..< sides:
    shapeVert(center, color)
    shapeVert(polyPoint(center, radius, rotation, i, sides), color)
    shapeVert(polyPoint(center, radius, rotation, i + 1, sides), color)
proc DrawPolyLinesEx*(center: Vector2, sides: int, radius, rotation,
                      lineThick: float32, color: Color) =
  if sides < 3: return
  if not visible2dPrecheck(circleBounds(center, radius),
                           abs(lineThick) / 2 * screenScale()): return
  for i in 0 ..< sides:
    shapeThickLine(polyPoint(center, radius, rotation, i, sides),
                polyPoint(center, radius, rotation, i + 1, sides),
                lineThick, color)
proc DrawPolyLines*(center: Vector2, sides: int, radius, rotation: float32,
                    color: Color) =
  if sides < 3: return
  if not visible2dPrecheck(circleBounds(center, radius)): return
  for i in 0 ..< sides:
    shapeLine(polyPoint(center, radius, rotation, i, sides),
           polyPoint(center, radius, rotation, i + 1, sides), color)


# ---------------------------------------------------------------- splines
# Math and strip construction identical to raylib's rshapes.c
# (SPLINE_SEGMENT_DIVISIONS = 24, no miter joins, circle caps on the
# multi-segment Basis/Catmull-Rom splines). The only deviation: a
# zero-length step (duplicate points) yields a zero-width strip joint
# instead of the NaN vertices the C code produces there.

const SplineSegmentDivisions = 24

proc GetSplinePointLinear*(startPos, endPos: Vector2, t: float32): Vector2 =
  ## Get (evaluate) spline point: Linear, t in [0.0 .. 1.0].
  vec2(startPos.x * (1.0'f32 - t) + endPos.x * t,
       startPos.y * (1.0'f32 - t) + endPos.y * t)
proc GetSplinePointBasis*(p1, p2, p3, p4: Vector2, t: float32): Vector2 =
  ## Get (evaluate) spline point: B-Spline, t in [0.0 .. 1.0].
  let a0 = (-p1.x + 3 * p2.x - 3 * p3.x + p4.x) / 6.0'f32
  let a1 = (3 * p1.x - 6 * p2.x + 3 * p3.x) / 6.0'f32
  let a2 = (-3 * p1.x + 3 * p3.x) / 6.0'f32
  let a3 = (p1.x + 4 * p2.x + p3.x) / 6.0'f32
  let b0 = (-p1.y + 3 * p2.y - 3 * p3.y + p4.y) / 6.0'f32
  let b1 = (3 * p1.y - 6 * p2.y + 3 * p3.y) / 6.0'f32
  let b2 = (-3 * p1.y + 3 * p3.y) / 6.0'f32
  let b3 = (p1.y + 4 * p2.y + p3.y) / 6.0'f32
  vec2(a3 + t * (a2 + t * (a1 + t * a0)),
       b3 + t * (b2 + t * (b1 + t * b0)))
proc GetSplinePointCatmullRom*(p1, p2, p3, p4: Vector2,
                               t: float32): Vector2 =
  ## Get (evaluate) spline point: Catmull-Rom, t in [0.0 .. 1.0].
  let q0 = (-1 * t * t * t) + (2 * t * t) + (-1 * t)
  let q1 = (3 * t * t * t) + (-5 * t * t) + 2
  let q2 = (-3 * t * t * t) + (4 * t * t) + t
  let q3 = t * t * t - t * t
  vec2(0.5'f32 * ((p1.x * q0) + (p2.x * q1) + (p3.x * q2) + (p4.x * q3)),
       0.5'f32 * ((p1.y * q0) + (p2.y * q1) + (p3.y * q2) + (p4.y * q3)))
proc GetSplinePointBezierQuad*(p1, c2, p3: Vector2, t: float32): Vector2 =
  ## Get (evaluate) spline point: Quadratic Bezier, t in [0.0 .. 1.0].
  let a = (1.0'f32 - t) * (1.0'f32 - t)
  let b = 2.0'f32 * (1.0'f32 - t) * t
  let c = t * t
  vec2(a * p1.x + b * c2.x + c * p3.x,
       a * p1.y + b * c2.y + c * p3.y)
proc GetSplinePointBezierCubic*(p1, c2, c3, p4: Vector2,
                                t: float32): Vector2 =
  ## Get (evaluate) spline point: Cubic Bezier, t in [0.0 .. 1.0].
  let mt = 1.0'f32 - t
  let a = mt * mt * mt
  let b = 3.0'f32 * mt * mt * t
  let c = 3.0'f32 * mt * t * t
  let d = t * t * t
  vec2(a * p1.x + b * c2.x + c * c3.x + d * p4.x,
       a * p1.y + b * c2.y + c * c3.y + d * p4.y)

proc splineCenters(eval: proc(t: float32): Vector2 {.closure.}):
    seq[Vector2] =
  ## Center points of one segment, t = 0 .. 1 in
  ## SplineSegmentDivisions steps.
  result = newSeq[Vector2](SplineSegmentDivisions + 1)
  for i in 0 .. SplineSegmentDivisions:
    result[i] = eval(i.float32 / SplineSegmentDivisions.float32)

proc drawSplineSegments(segments: openArray[seq[Vector2]], thick: float32,
                        color: Color) =
  ## Thick triangle strip per segment, exactly as rshapes.c builds it:
  ## each joint is offset perpendicular to the step that reaches it,
  ## and the first joint of a following segment reuses the previous
  ## segment's last step direction (continuous joins).
  var dy = 0.0'f32
  var dx = 0.0'f32
  var size = 0.0'f32
  for si, centers in segments:
    var vertices = newSeq[Vector2](2 * SplineSegmentDivisions + 2)
    if si > 0:
      vertices[0] = vec2(centers[0].x + dy * size,
                         centers[0].y - dx * size)
      vertices[1] = vec2(centers[0].x - dy * size,
                         centers[0].y + dx * size)
    for j in 1 .. SplineSegmentDivisions:
      let prev = centers[j - 1]
      let next = centers[j]
      dy = next.y - prev.y
      dx = next.x - prev.x
      let lenSq = dx * dx + dy * dy
      size = if lenSq > 0: 0.5'f32 * thick / sqrt(lenSq) else: 0.0'f32
      if si == 0 and j == 1:
        vertices[0] = vec2(prev.x + dy * size, prev.y - dx * size)
        vertices[1] = vec2(prev.x - dy * size, prev.y + dx * size)
      vertices[2 * j] = vec2(next.x + dy * size, next.y - dx * size)
      vertices[2 * j + 1] = vec2(next.x - dy * size, next.y + dx * size)
    DrawTriangleStrip(vertices, color)

proc DrawSplineSegmentLinear*(p1, p2: Vector2, thick: float32,
                              color: Color) =
  ## Draw spline segment: Linear, 2 points.
  if not visible2dPointsPrecheck([p1, p2], abs(thick) / 2): return
  let delta = vec2(p2.x - p1.x, p2.y - p1.y)
  let length = sqrt(delta.x * delta.x + delta.y * delta.y)
  if length > 0 and thick > 0:
    let scale = thick / (2 * length)
    let radius = vec2(-scale * delta.y, scale * delta.x)
    let strip = [vec2(p1.x - radius.x, p1.y - radius.y),
                 vec2(p1.x + radius.x, p1.y + radius.y),
                 vec2(p2.x - radius.x, p2.y - radius.y),
                 vec2(p2.x + radius.x, p2.y + radius.y)]
    DrawTriangleStrip(strip, color)
proc DrawSplineSegmentBasis*(p1, p2, p3, p4: Vector2, thick: float32,
                             color: Color) =
  ## Draw spline segment: B-Spline, 4 points.
  if not visible2dPointsPrecheck([p1, p2, p3, p4],
                                 abs(thick) / 2): return
  drawSplineSegments(
    [splineCenters(proc(t: float32): Vector2 =
       GetSplinePointBasis(p1, p2, p3, p4, t))], thick, color)
proc DrawSplineSegmentCatmullRom*(p1, p2, p3, p4: Vector2, thick: float32,
                                  color: Color) =
  ## Draw spline segment: Catmull-Rom, 4 points.
  if not visible2dPointsPrecheck([p1, p2, p3, p4],
                                 abs(thick) / 2): return
  drawSplineSegments(
    [splineCenters(proc(t: float32): Vector2 =
       GetSplinePointCatmullRom(p1, p2, p3, p4, t))], thick, color)
proc DrawSplineSegmentBezierQuadratic*(p1, c2, p3: Vector2, thick: float32,
                                       color: Color) =
  ## Draw spline segment: Quadratic Bezier, 2 points, 1 control point.
  if not visible2dPointsPrecheck([p1, c2, p3],
                                 abs(thick) / 2): return
  drawSplineSegments(
    [splineCenters(proc(t: float32): Vector2 =
       GetSplinePointBezierQuad(p1, c2, p3, t))], thick, color)
proc DrawSplineSegmentBezierCubic*(p1, c2, c3, p4: Vector2, thick: float32,
                                   color: Color) =
  ## Draw spline segment: Cubic Bezier, 2 points, 2 control points.
  if not visible2dPointsPrecheck([p1, c2, c3, p4],
                                 abs(thick) / 2): return
  drawSplineSegments(
    [splineCenters(proc(t: float32): Vector2 =
       GetSplinePointBezierCubic(p1, c2, c3, p4, t))], thick, color)

proc DrawSplineLinear*(points: openArray[Vector2], thick: float32,
                       color: Color) =
  ## Draw spline: Linear, minimum 2 points.
  if points.len < 2: return
  if not visible2dPointsPrecheck(points, abs(thick) / 2): return
  var scale = 0.0'f32
  for i in 0 ..< points.len - 1:
    let delta = vec2(points[i + 1].x - points[i].x,
                     points[i + 1].y - points[i].y)
    let length = sqrt(delta.x * delta.x + delta.y * delta.y)
    if length > 0: scale = thick / (2 * length)
    let radius = vec2(-scale * delta.y, scale * delta.x)
    let strip = [vec2(points[i].x - radius.x, points[i].y - radius.y),
                 vec2(points[i].x + radius.x, points[i].y + radius.y),
                 vec2(points[i + 1].x - radius.x,
                      points[i + 1].y - radius.y),
                 vec2(points[i + 1].x + radius.x,
                      points[i + 1].y + radius.y)]
    DrawTriangleStrip(strip, color)
proc DrawSplineBasis*(points: openArray[Vector2], thick: float32,
                      color: Color) =
  ## Draw spline: B-Spline, minimum 4 points.
  if points.len < 4: return
  if not visible2dPointsPrecheck(points, abs(thick) / 2): return
  var segments: seq[seq[Vector2]]
  for i in 0 ..< points.len - 3:
    let p1 = points[i]; let p2 = points[i + 1]
    let p3 = points[i + 2]; let p4 = points[i + 3]
    segments.add splineCenters(proc(t: float32): Vector2 =
      GetSplinePointBasis(p1, p2, p3, p4, t))
  DrawCircleV(segments[0][0], thick / 2, color) # init circle cap
  drawSplineSegments(segments, thick, color)
  DrawCircleV(segments[^1][^1], thick / 2, color) # end circle cap
proc DrawSplineCatmullRom*(points: openArray[Vector2], thick: float32,
                           color: Color) =
  ## Draw spline: Catmull-Rom, minimum 4 points.
  if points.len < 4: return
  if not visible2dPointsPrecheck(points, abs(thick) / 2): return
  var segments: seq[seq[Vector2]]
  for i in 0 ..< points.len - 3:
    let p1 = points[i]; let p2 = points[i + 1]
    let p3 = points[i + 2]; let p4 = points[i + 3]
    segments.add splineCenters(proc(t: float32): Vector2 =
      GetSplinePointCatmullRom(p1, p2, p3, p4, t))
  DrawCircleV(points[1], thick / 2, color) # init circle cap
  drawSplineSegments(segments, thick, color)
  DrawCircleV(segments[^1][^1], thick / 2, color) # end circle cap
proc DrawSplineBezierQuadratic*(points: openArray[Vector2], thick: float32,
                                color: Color) =
  ## Draw spline: Quadratic Bezier, minimum 3 points (1 control point):
  ## [p1, c2, p3, c4...]
  if points.len >= 3:
    if not visible2dPointsPrecheck(points, abs(thick) / 2): return
    var i = 0
    while i < points.len - 2:
      DrawSplineSegmentBezierQuadratic(points[i], points[i + 1],
                                       points[i + 2], thick, color)
      i += 2
proc DrawSplineBezierCubic*(points: openArray[Vector2], thick: float32,
                            color: Color) =
  ## Draw spline: Cubic Bezier, minimum 4 points (2 control points):
  ## [p1, c2, c3, p4, c5, c6...]
  if points.len >= 4:
    if not visible2dPointsPrecheck(points, abs(thick) / 2): return
    var i = 0
    while i < points.len - 3:
      DrawSplineSegmentBezierCubic(points[i], points[i + 1], points[i + 2],
                                   points[i + 3], thick, color)
      i += 3

# -------------------------------------------------------------- collisions
proc CheckCollisionRecs*(rec1, rec2: Rectangle): bool =
  rec1.x < rec2.x + rec2.width and rec1.x + rec1.width > rec2.x and
  rec1.y < rec2.y + rec2.height and rec1.y + rec1.height > rec2.y
proc CheckCollisionCircles*(center1: Vector2, radius1: float32,
                            center2: Vector2, radius2: float32): bool =
  let d = center2 - center1
  d.length <= radius1 + radius2
proc CheckCollisionCircleRec*(center: Vector2, radius: float32,
                              rec: Rectangle): bool =
  let cx = clamp(center.x, rec.x, rec.x + rec.width)
  let cy = clamp(center.y, rec.y, rec.y + rec.height)
  let dx = center.x - cx
  let dy = center.y - cy
  dx * dx + dy * dy <= radius * radius
proc CheckCollisionPointRec*(point: Vector2, rec: Rectangle): bool =
  point.x >= rec.x and point.x <= rec.x + rec.width and
  point.y >= rec.y and point.y <= rec.y + rec.height
proc CheckCollisionPointCircle*(point, center: Vector2,
                                radius: float32): bool =
  (point - center).length <= radius
proc CheckCollisionPointTriangle*(point, p1, p2, p3: Vector2): bool =
  proc sign(a, b, c: Vector2): float32 =
    (a.x - c.x) * (b.y - c.y) - (b.x - c.x) * (a.y - c.y)
  let d1 = sign(point, p1, p2)
  let d2 = sign(point, p2, p3)
  let d3 = sign(point, p3, p1)
  let hasNeg = d1 < 0 or d2 < 0 or d3 < 0
  let hasPos = d1 > 0 or d2 > 0 or d3 > 0
  not (hasNeg and hasPos)
proc CheckCollisionPointLine*(point, p1, p2: Vector2,
                              threshold: int): bool =
  let d = p2 - p1
  let lenSq = d.x * d.x + d.y * d.y
  var t = 0.0'f32
  if lenSq > 0:
    t = clamp(((point.x - p1.x) * d.x + (point.y - p1.y) * d.y) / lenSq,
              0, 1)
  let closest = vec2(p1.x + t * d.x, p1.y + t * d.y)
  (point - closest).length <= threshold.float32
proc CheckCollisionPointPoly*(point: Vector2, points: openArray[Vector2]):
    bool =
  ## Check if point is within a polygon described by array of vertices
  ## (ray casting, as in rshapes.c).
  result = false
  if points.len > 2:
    var j = points.len - 1
    for i in 0 ..< points.len:
      if (points[i].y > point.y) != (points[j].y > point.y) and
         point.x < (points[j].x - points[i].x) * (point.y - points[i].y) /
                   (points[j].y - points[i].y) + points[i].x:
        result = not result
      j = i
proc CheckCollisionCircleLine*(center: Vector2, radius: float32,
                               p1, p2: Vector2): bool =
  ## Check if circle collides with a line created between two points
  ## [p1] and [p2] (formula as in rshapes.c).
  let dx = p1.x - p2.x
  let dy = p1.y - p2.y
  if abs(dx) + abs(dy) <= 1.1920929e-07'f32: # FLT_EPSILON
    return CheckCollisionCircles(p1, 0, center, radius)
  let lengthSq = dx * dx + dy * dy
  var dotProduct = ((center.x - p1.x) * (p2.x - p1.x) +
                    (center.y - p1.y) * (p2.y - p1.y)) / lengthSq
  if dotProduct > 1: dotProduct = 1
  elif dotProduct < 0: dotProduct = 0
  let dx2 = (p1.x - dotProduct * dx) - center.x
  let dy2 = (p1.y - dotProduct * dy) - center.y
  dx2 * dx2 + dy2 * dy2 <= radius * radius
proc CheckCollisionLines*(startPos1, endPos1, startPos2, endPos2: Vector2,
                          collisionPoint: var Vector2): bool =
  let d1 = endPos1 - startPos1
  let d2 = endPos2 - startPos2
  let denom = d1.x * d2.y - d1.y * d2.x
  if abs(denom) < 1e-9: return false
  let t = ((startPos2.x - startPos1.x) * d2.y -
           (startPos2.y - startPos1.y) * d2.x) / denom
  let u = ((startPos2.x - startPos1.x) * d1.y -
           (startPos2.y - startPos1.y) * d1.x) / denom
  if t >= 0 and t <= 1 and u >= 0 and u <= 1:
    collisionPoint = vec2(startPos1.x + t * d1.x, startPos1.y + t * d1.y)
    return true
  false
proc GetCollisionRec*(rec1, rec2: Rectangle): Rectangle =
  let x = max(rec1.x, rec2.x)
  let y = max(rec1.y, rec2.y)
  let w = min(rec1.x + rec1.width, rec2.x + rec2.width) - x
  let h = min(rec1.y + rec1.height, rec2.y + rec2.height) - y
  if w <= 0 or h <= 0: rect(0, 0, 0, 0)
  else: rect(x, y, w, h)
