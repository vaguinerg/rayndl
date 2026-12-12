## shapes.nim — formas 2D e colisoes, API e semantica do raylib.
## Angulos em graus, 0 = eixo +X, crescendo no sentido horario na tela
## (y para baixo), como no raylib.

import std/math
import ./types
import ./backend

proc segmentsFor(radius: float32): int =
  clamp(int(radius * 0.5'f32), 12, 72)

proc DrawPixelV*(position: Vector2, color: Color) =
  let s = 1.0'f32 / screenScale()
  quad2d(position, vec2(position.x + s, position.y),
         vec2(position.x + s, position.y + s),
         vec2(position.x, position.y + s), color)
proc DrawPixel*(posX, posY: int, color: Color) =
  DrawPixelV(vec2(posX.float32, posY.float32), color)

proc DrawLine*(startPosX, startPosY, endPosX, endPosY: int, color: Color) =
  line2d(vec2(startPosX.float32, startPosY.float32),
         vec2(endPosX.float32, endPosY.float32), color)
proc DrawLineV*(startPos, endPos: Vector2, color: Color) =
  line2d(startPos, endPos, color)
proc DrawLineEx*(startPos, endPos: Vector2, thick: float32, color: Color) =
  thickLine2d(startPos, endPos, thick, color)
proc DrawLineBezier*(startPos, endPos: Vector2, thick: float32,
                     color: Color) =
  ## Bezier cubica com pontos de controle como no raylib
  ## (start + (end-start)/2 em x, etc. — ver rshapes.c).
  let c1 = vec2(startPos.x + (endPos.x - startPos.x) / 2, startPos.y)
  let c2 = vec2(endPos.x - (endPos.x - startPos.x) / 2, endPos.y)
  const Steps = 24
  var prev = startPos
  for i in 1 .. Steps:
    let t = i.float32 / Steps.float32
    let mt = 1 - t
    let p = vec2(
      mt*mt*mt*startPos.x + 3*mt*mt*t*c1.x + 3*mt*t*t*c2.x + t*t*t*endPos.x,
      mt*mt*mt*startPos.y + 3*mt*mt*t*c1.y + 3*mt*t*t*c2.y + t*t*t*endPos.y)
    thickLine2d(prev, p, thick, color)
    prev = p
proc DrawLineStrip*(points: openArray[Vector2], color: Color) =
  for i in 0 ..< points.len - 1:
    line2d(points[i], points[i + 1], color)

proc DrawCircleSector*(center: Vector2, radius, startAngle, endAngle: float32,
                       segments: int, color: Color) =
  let segs = if segments > 0: segments else: segmentsFor(radius)
  batchBegin(pkTri)
  for i in 0 ..< segs:
    let a0 = (startAngle + (endAngle - startAngle) * i.float32 /
              segs.float32) * DEG2RAD
    let a1 = (startAngle + (endAngle - startAngle) * (i + 1).float32 /
              segs.float32) * DEG2RAD
    vert2d(center, color)
    vert2d(vec2(center.x + cos(a0) * radius, center.y + sin(a0) * radius),
           color)
    vert2d(vec2(center.x + cos(a1) * radius, center.y + sin(a1) * radius),
           color)
proc DrawCircleSectorLines*(center: Vector2, radius, startAngle,
                            endAngle: float32, segments: int,
                            color: Color) =
  let segs = if segments > 0: segments else: segmentsFor(radius)
  var prev = vec2(center.x + cos(startAngle * DEG2RAD) * radius,
                  center.y + sin(startAngle * DEG2RAD) * radius)
  line2d(center, prev, color)
  for i in 1 .. segs:
    let a = (startAngle + (endAngle - startAngle) * i.float32 /
             segs.float32) * DEG2RAD
    let p = vec2(center.x + cos(a) * radius, center.y + sin(a) * radius)
    line2d(prev, p, color)
    prev = p
  line2d(prev, center, color)
proc DrawCircleGradient*(centerX, centerY: int, radius: float32,
                         inner, outer: Color) =
  let center = vec2(centerX.float32, centerY.float32)
  let segs = segmentsFor(radius)
  batchBegin(pkTri)
  for i in 0 ..< segs:
    let a0 = i.float32 / segs.float32 * 2 * PI_F
    let a1 = (i + 1).float32 / segs.float32 * 2 * PI_F
    vert2d(center, inner)
    vert2d(vec2(center.x + cos(a0) * radius, center.y + sin(a0) * radius),
           outer)
    vert2d(vec2(center.x + cos(a1) * radius, center.y + sin(a1) * radius),
           outer)
proc DrawCircleV*(center: Vector2, radius: float32, color: Color) =
  DrawCircleSector(center, radius, 0, 360, 0, color)
proc DrawCircle*(centerX, centerY: int, radius: float32, color: Color) =
  DrawCircleV(vec2(centerX.float32, centerY.float32), radius, color)
proc DrawCircleLinesV*(center: Vector2, radius: float32, color: Color) =
  let segs = segmentsFor(radius)
  batchBegin(pkLine)
  for i in 0 ..< segs:
    let a0 = i.float32 / segs.float32 * 2 * PI_F
    let a1 = (i + 1).float32 / segs.float32 * 2 * PI_F
    vert2d(vec2(center.x + cos(a0) * radius, center.y + sin(a0) * radius),
           color)
    vert2d(vec2(center.x + cos(a1) * radius, center.y + sin(a1) * radius),
           color)
proc DrawCircleLines*(centerX, centerY: int, radius: float32,
                      color: Color) =
  DrawCircleLinesV(vec2(centerX.float32, centerY.float32), radius, color)

proc DrawEllipse*(centerX, centerY: int, radiusH, radiusV: float32,
                  color: Color) =
  let center = vec2(centerX.float32, centerY.float32)
  let segs = segmentsFor(max(radiusH, radiusV))
  batchBegin(pkTri)
  for i in 0 ..< segs:
    let a0 = i.float32 / segs.float32 * 2 * PI_F
    let a1 = (i + 1).float32 / segs.float32 * 2 * PI_F
    vert2d(center, color)
    vert2d(vec2(center.x + cos(a0) * radiusH, center.y + sin(a0) * radiusV),
           color)
    vert2d(vec2(center.x + cos(a1) * radiusH, center.y + sin(a1) * radiusV),
           color)
proc DrawEllipseLines*(centerX, centerY: int, radiusH, radiusV: float32,
                       color: Color) =
  let center = vec2(centerX.float32, centerY.float32)
  let segs = segmentsFor(max(radiusH, radiusV))
  batchBegin(pkLine)
  for i in 0 ..< segs:
    let a0 = i.float32 / segs.float32 * 2 * PI_F
    let a1 = (i + 1).float32 / segs.float32 * 2 * PI_F
    vert2d(vec2(center.x + cos(a0) * radiusH, center.y + sin(a0) * radiusV),
           color)
    vert2d(vec2(center.x + cos(a1) * radiusH, center.y + sin(a1) * radiusV),
           color)

proc DrawRing*(center: Vector2, innerRadius, outerRadius, startAngle,
               endAngle: float32, segments: int, color: Color) =
  let segs = if segments > 0: segments else: segmentsFor(outerRadius)
  batchBegin(pkTri)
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
    vert2d(i0, color); vert2d(o0, color); vert2d(o1, color)
    vert2d(i0, color); vert2d(o1, color); vert2d(i1, color)
proc DrawRingLines*(center: Vector2, innerRadius, outerRadius, startAngle,
                    endAngle: float32, segments: int, color: Color) =
  let segs = if segments > 0: segments else: segmentsFor(outerRadius)
  for i in 0 ..< segs:
    let a0 = (startAngle + (endAngle - startAngle) * i.float32 /
              segs.float32) * DEG2RAD
    let a1 = (startAngle + (endAngle - startAngle) * (i + 1).float32 /
              segs.float32) * DEG2RAD
    line2d(vec2(center.x + cos(a0) * innerRadius,
                center.y + sin(a0) * innerRadius),
           vec2(center.x + cos(a1) * innerRadius,
                center.y + sin(a1) * innerRadius), color)
    line2d(vec2(center.x + cos(a0) * outerRadius,
                center.y + sin(a0) * outerRadius),
           vec2(center.x + cos(a1) * outerRadius,
                center.y + sin(a1) * outerRadius), color)
  let a0 = startAngle * DEG2RAD
  let a1 = endAngle * DEG2RAD
  line2d(vec2(center.x + cos(a0) * innerRadius,
              center.y + sin(a0) * innerRadius),
         vec2(center.x + cos(a0) * outerRadius,
              center.y + sin(a0) * outerRadius), color)
  line2d(vec2(center.x + cos(a1) * innerRadius,
              center.y + sin(a1) * innerRadius),
         vec2(center.x + cos(a1) * outerRadius,
              center.y + sin(a1) * outerRadius), color)

proc DrawRectangleRec*(rec: Rectangle, color: Color) =
  quad2d(vec2(rec.x, rec.y), vec2(rec.x + rec.width, rec.y),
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
  quad2d(rot(vec2(0, 0)), rot(vec2(rec.width, 0)),
         rot(vec2(rec.width, rec.height)), rot(vec2(0, rec.height)), color)
proc DrawRectangleGradientEx*(rec: Rectangle, topLeft, bottomLeft,
                              topRight, bottomRight: Color) =
  batchBegin(pkTri)
  vert2d(vec2(rec.x, rec.y), topLeft)
  vert2d(vec2(rec.x + rec.width, rec.y), topRight)
  vert2d(vec2(rec.x + rec.width, rec.y + rec.height), bottomRight)
  vert2d(vec2(rec.x, rec.y), topLeft)
  vert2d(vec2(rec.x + rec.width, rec.y + rec.height), bottomRight)
  vert2d(vec2(rec.x, rec.y + rec.height), bottomLeft)
proc DrawRectangleGradientV*(posX, posY, width, height: int,
                             top, bottom: Color) =
  DrawRectangleGradientEx(rect(posX.float32, posY.float32, width.float32,
                               height.float32), top, bottom, top, bottom)
proc DrawRectangleGradientH*(posX, posY, width, height: int,
                             left, right: Color) =
  DrawRectangleGradientEx(rect(posX.float32, posY.float32, width.float32,
                               height.float32), left, left, right, right)
proc DrawRectangleLines*(posX, posY, width, height: int, color: Color) =
  let x = posX.float32; let y = posY.float32
  let w = width.float32; let h = height.float32
  line2d(vec2(x, y), vec2(x + w, y), color)
  line2d(vec2(x + w, y), vec2(x + w, y + h), color)
  line2d(vec2(x + w, y + h), vec2(x, y + h), color)
  line2d(vec2(x, y + h), vec2(x, y), color)
proc DrawRectangleLinesEx*(rec: Rectangle, lineThick: float32,
                           color: Color) =
  let t = lineThick
  DrawRectangleRec(rect(rec.x, rec.y, rec.width, t), color)
  DrawRectangleRec(rect(rec.x, rec.y + rec.height - t, rec.width, t), color)
  DrawRectangleRec(rect(rec.x, rec.y + t, t, rec.height - 2 * t), color)
  DrawRectangleRec(rect(rec.x + rec.width - t, rec.y + t, t,
                        rec.height - 2 * t), color)

proc roundedPoints(rec: Rectangle, roundness: float32,
                   segments: int): seq[Vector2] =
  ## Pontos do perimetro (sentido horario a partir do canto sup. esquerdo).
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
  let pts = roundedPoints(rec, roundness, segments)
  let center = vec2(rec.x + rec.width / 2, rec.y + rec.height / 2)
  batchBegin(pkTri)
  for i in 0 ..< pts.len:
    vert2d(center, color)
    vert2d(pts[i], color)
    vert2d(pts[(i + 1) mod pts.len], color)
proc DrawRectangleRoundedLinesEx*(rec: Rectangle, roundness: float32,
                                  segments: int, lineThick: float32,
                                  color: Color) =
  let pts = roundedPoints(rec, roundness, segments)
  for i in 0 ..< pts.len:
    thickLine2d(pts[i], pts[(i + 1) mod pts.len], lineThick, color)
proc DrawRectangleRoundedLines*(rec: Rectangle, roundness: float32,
                                segments: int, color: Color) =
  let pts = roundedPoints(rec, roundness, segments)
  for i in 0 ..< pts.len:
    line2d(pts[i], pts[(i + 1) mod pts.len], color)

proc DrawTriangle*(v1, v2, v3: Vector2, color: Color) =
  tri2d(v1, v2, v3, color)
proc DrawTriangleLines*(v1, v2, v3: Vector2, color: Color) =
  line2d(v1, v2, color); line2d(v2, v3, color); line2d(v3, v1, color)
proc DrawTriangleFan*(points: openArray[Vector2], color: Color) =
  for i in 1 ..< points.len - 1:
    tri2d(points[0], points[i], points[i + 1], color)
proc DrawTriangleStrip*(points: openArray[Vector2], color: Color) =
  for i in 0 ..< points.len - 2:
    tri2d(points[i], points[i + 1], points[i + 2], color)

proc polyPoint(center: Vector2, radius, rotation: float32,
               i, sides: int): Vector2 =
  let a = (rotation + 360.0'f32 * i.float32 / sides.float32 - 90) * DEG2RAD
  vec2(center.x + cos(a) * radius, center.y + sin(a) * radius)
proc DrawPoly*(center: Vector2, sides: int, radius, rotation: float32,
               color: Color) =
  if sides < 3: return
  batchBegin(pkTri)
  for i in 0 ..< sides:
    vert2d(center, color)
    vert2d(polyPoint(center, radius, rotation, i, sides), color)
    vert2d(polyPoint(center, radius, rotation, i + 1, sides), color)
proc DrawPolyLinesEx*(center: Vector2, sides: int, radius, rotation,
                      lineThick: float32, color: Color) =
  if sides < 3: return
  for i in 0 ..< sides:
    thickLine2d(polyPoint(center, radius, rotation, i, sides),
                polyPoint(center, radius, rotation, i + 1, sides),
                lineThick, color)
proc DrawPolyLines*(center: Vector2, sides: int, radius, rotation: float32,
                    color: Color) =
  if sides < 3: return
  for i in 0 ..< sides:
    line2d(polyPoint(center, radius, rotation, i, sides),
           polyPoint(center, radius, rotation, i + 1, sides), color)

# ---------------------------------------------------------------- colisoes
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
