## rayndl example - aseprite module, simple and concise.
##
## Medieval character from the nayanim example (JSON + PNG
## packed export), embedded in this file so no binary asset
## needs to live in the repository: the JSON is a string
## constant and the sheet is base64. The sheet was converted
## to an 8-bit palette PNG (13 colors, lossless) and
## optimized with oxipng --zopfli: 6744 -> 3525 bytes.
## Art: Medieval Fantasy Character Pack 4 by OcO.
##
## SPACE, click or tap toggles IDLE / RUN.

import std/base64
import rayndl

const sheetJson =
  "{\"frames\":{\"spritesheet 0.png\":{\"frame\":{\"x\":0,\"y\":66,\"w\":25,\"h\":39},\"rotated\":false,\"trimmed\":t" &
  "rue,\"spriteSourceSize\":{\"x\":50,\"y\":37,\"w\":25,\"h\":39},\"sourceSize\":{\"w\":128,\"h\":128},\"duration\":1" &
  "00},\"spritesheet 1.png\":{\"frame\":{\"x\":127,\"y\":67,\"w\":25,\"h\":39},\"rotated\":false,\"trimmed\":true,\"" &
  "spriteSourceSize\":{\"x\":50,\"y\":37,\"w\":25,\"h\":39},\"sourceSize\":{\"w\":128,\"h\":128},\"duration\":100},\"" &
  "spritesheet 2.png\":{\"frame\":{\"x\":75,\"y\":63,\"w\":27,\"h\":39},\"rotated\":false,\"trimmed\":true,\"sprite" &
  "SourceSize\":{\"x\":48,\"y\":37,\"w\":27,\"h\":39},\"sourceSize\":{\"w\":128,\"h\":128},\"duration\":100},\"sprite" &
  "sheet 3.png\":{\"frame\":{\"x\":38,\"y\":65,\"w\":26,\"h\":38},\"rotated\":false,\"trimmed\":true,\"spriteSource" &
  "Size\":{\"x\":49,\"y\":38,\"w\":26,\"h\":38},\"sourceSize\":{\"w\":128,\"h\":128},\"duration\":100},\"spritesheet " &
  "4.png\":{\"frame\":{\"x\":64,\"y\":102,\"w\":25,\"h\":38},\"rotated\":false,\"trimmed\":true,\"spriteSourceSize\"" &
  ":{\"x\":50,\"y\":38,\"w\":25,\"h\":38},\"sourceSize\":{\"w\":128,\"h\":128},\"duration\":100},\"spritesheet 5.png" &
  "\":{\"frame\":{\"x\":89,\"y\":103,\"w\":25,\"h\":37},\"rotated\":false,\"trimmed\":true,\"spriteSourceSize\":{\"x\"" &
  ":50,\"y\":39,\"w\":25,\"h\":37},\"sourceSize\":{\"w\":128,\"h\":128},\"duration\":100},\"spritesheet 6.png\":{\"f" &
  "rame\":{\"x\":25,\"y\":103,\"w\":25,\"h\":38},\"rotated\":false,\"trimmed\":true,\"spriteSourceSize\":{\"x\":50,\"" &
  "y\":38,\"w\":25,\"h\":38},\"sourceSize\":{\"w\":128,\"h\":128},\"duration\":100},\"spritesheet 7.png\":{\"frame\"" &
  ":{\"x\":102,\"y\":63,\"w\":25,\"h\":40},\"rotated\":false,\"trimmed\":true,\"spriteSourceSize\":{\"x\":50,\"y\":36" &
  ",\"w\":25,\"h\":40},\"sourceSize\":{\"w\":128,\"h\":128},\"duration\":100},\"spritesheet 8.png\":{\"frame\":{\"x\"" &
  ":85,\"y\":32,\"w\":42,\"h\":31},\"rotated\":false,\"trimmed\":true,\"spriteSourceSize\":{\"x\":44,\"y\":45,\"w\":4" &
  "2,\"h\":31},\"sourceSize\":{\"w\":128,\"h\":128},\"duration\":100},\"spritesheet 9.png\":{\"frame\":{\"x\":85,\"y" &
  "\":0,\"w\":42,\"h\":32},\"rotated\":false,\"trimmed\":true,\"spriteSourceSize\":{\"x\":44,\"y\":44,\"w\":42,\"h\":3" &
  "2},\"sourceSize\":{\"w\":128,\"h\":128},\"duration\":100},\"spritesheet 10.png\":{\"frame\":{\"x\":0,\"y\":0,\"w\"" &
  ":43,\"h\":33},\"rotated\":false,\"trimmed\":true,\"spriteSourceSize\":{\"x\":44,\"y\":43,\"w\":43,\"h\":33},\"sou" &
  "rceSize\":{\"w\":128,\"h\":128},\"duration\":100},\"spritesheet 11.png\":{\"frame\":{\"x\":43,\"y\":0,\"w\":42,\"h" &
  "\":33},\"rotated\":false,\"trimmed\":true,\"spriteSourceSize\":{\"x\":44,\"y\":43,\"w\":42,\"h\":33},\"sourceSiz" &
  "e\":{\"w\":128,\"h\":128},\"duration\":100},\"spritesheet 12.png\":{\"frame\":{\"x\":127,\"y\":0,\"w\":40,\"h\":33}" &
  ",\"rotated\":false,\"trimmed\":true,\"spriteSourceSize\":{\"x\":44,\"y\":43,\"w\":40,\"h\":33},\"sourceSize\":{\"" &
  "w\":128,\"h\":128},\"duration\":100},\"spritesheet 13.png\":{\"frame\":{\"x\":0,\"y\":33,\"w\":38,\"h\":33},\"rota" &
  "ted\":false,\"trimmed\":true,\"spriteSourceSize\":{\"x\":43,\"y\":43,\"w\":38,\"h\":33},\"sourceSize\":{\"w\":128" &
  ",\"h\":128},\"duration\":100},\"spritesheet 14.png\":{\"frame\":{\"x\":127,\"y\":33,\"w\":33,\"h\":34},\"rotated\"" &
  ":false,\"trimmed\":true,\"spriteSourceSize\":{\"x\":43,\"y\":42,\"w\":33,\"h\":34},\"sourceSize\":{\"w\":128,\"h\"" &
  ":128},\"duration\":100},\"spritesheet 15.png\":{\"frame\":{\"x\":38,\"y\":33,\"w\":37,\"h\":32},\"rotated\":fals" &
  "e,\"trimmed\":true,\"spriteSourceSize\":{\"x\":43,\"y\":44,\"w\":37,\"h\":32},\"sourceSize\":{\"w\":128,\"h\":128}" &
  ",\"duration\":100}},\"meta\":{\"app\":\"https://www.aseprite.org/\",\"version\":\"1.3.13-x64\",\"image\":\"medi" &
  "eval.png\",\"format\":\"RGBA8888\",\"size\":{\"w\":167,\"h\":141},\"scale\":\"1\",\"frameTags\":[{\"name\":\"IDLE\",\"" &
  "from\":0,\"to\":7,\"direction\":\"forward\",\"color\":\"#000000ff\"},{\"name\":\"RUN\",\"from\":8,\"to\":15,\"direct" &
  "ion\":\"forward\",\"color\":\"#000000ff\"}],\"layers\":[{\"name\":\"Sprite Sheet\",\"opacity\":255,\"blendMode\":" &
  "\"normal\"}]}}"

const sheetPngBase64 =
  "iVBORw0KGgoAAAANSUhEUgAAAKcAAACNCAMAAADl/5qOAAADAFBMVEUAAAAAMDMCMDMKZlwRAApCHhJRACB1Sy2RDiyvf2DM" &
  "xbfkwJT///8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" &
  "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" &
  "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" &
  "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" &
  "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" &
  "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" &
  "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" &
  "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" &
  "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" &
  "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" &
  "AAAAAAAAAAAAAAAAAAAAAACmz1CBAAAAAXRSTlMAQObYZgAACnNJREFUeNqsk4GK9SoMhCPVrLV9/+e9DrEOzcHGC/8AywE+" &
  "vkzSVVZRrbVKFK0LNJDGTqB7s2MnbDfRfWnsNDTkDFQNla3dRP+RFE5D49lIPvOn8Tw15xag21KicBq6NVuv61pytaqe13nm" &
  "GI2ltKqCVcuaBNZBdcpW/v5cR1Ww13Vu9XRSOqlEVG35754DgzONHio9dyulS2FlSRYlatN/xUNqMbJNZx1xTvu5KIkAO5OO" &
  "p5l6S+nKTqABWxqLPCin/3qdtN0icHZ4NnRFDV22HFiCE4rUxJT+mCz6oNiooxjucS+VKS3Ccz4spYqvec/NjZpOYN2ZFBG7" &
  "JEFwDFG1jQp5P/xRoufchsyL1WRO+5pW1Ka72ZgOeA430DZnAA4WxO8tvRSk9RwcMRlJY3k4x3RoIaRUAY4AVIOGkxzJ4ziA" &
  "HmLTV6cfQqtJaVXxSSN+IYQbcTj+AsTV3YmoNBbkOCdR0l5q5CKJKMHxMVfDnZEYUYsgvDyluthoWbOlifov5KanGX3XrMRI" &
  "YvSlo6b/D1lsRNIF7+ZFcrzzmdL2Vi3gllHELlfNudq9tWejqwL0Na1Su3n4p+X6Ss/wgmiRRUrjcxet8l7p1RLzh3Ts7qzW" &
  "CQEHVM24rnlzOmrKKlhB0wiUbOmlDaLHutwdhqIIUC1eaaFTEyPrdAdR9ChrtIfoYncrhaJqnC5bGs6Wx1fRLlHh4T+VRTTc" &
  "fbSamMpnXuc8TLr2fo8mqRIqoaMxlpLEq/sk2TMuGu/+P3s+VNhzuyZ6mk5iJ/cJpBOKYUMiyE5vsr2eMfaql8NLAQ2MRMFl" &
  "k8fnDK1kJOe8MTxt1gSXe1I4Pm+ec7MmiHSkvZ6YDWOOx4MKnZnvInLaJhMP0dCIWM0tX5o/t2bv1txT/tebuai3jqtQODqN" &
  "V5R0v//znprK/0eLzGbG0XCuLUj6WXhuix2zfF8BlNr6tcV+3lZGcU31chGFV8suHKFqfd31Eajjf74RIHdKXVQ9Wkkz/7N2" &
  "OG1dvWT+VqqGszjzP/PTvi53dJO21YNCmbM4dUp7Fxfk4+wjfIm1bs0nbUuqeMk4i8GB5Hn9BujIFMzMQauu4OiGtplkySHu" &
  "uJqBk4vH+5IQAJmohBQrTDilsW0NyuC8ughWyxPQ3eMa6WDCQeBk8t2aigSuKpyTtnU2SQAZDw6oMFV96Cx4HlACs5LmZ217" &
  "hdTxkn3Qky93/mcG+gzjnNc+DbTJmg8VEXSPuZ4nTmnLXudbRqZoR4wTz8Mp7V3nfR/dtE5ZMqRbs5D9y0z/128DJU4q9D8M" &
  "a4xS75T6Iq5jlOPpqKdn3MM5pWYTY8t4BL5ljO9f4f1q79P+5rRS2dvtqx1MgQDqES28r4gyjhPf+rOZANa/v8ATPIJT+tU6" &
  "XXPdbzv3RTJzNS0+vVHjQdHp0wRgUGdelAHglIbx0E5rKGQrJmqiXbiPGV/RX4INwu+M05sNJ6DavMO0XxTGM2xJimIz8Y9P" &
  "zMrPzg0njoTkx5l7rziljwcfrg/rZig0WKiZcDpfUepJVxsWD+NMQa35r5cNIHAa6CjqG0ZlBOUr3JyjmxqbYZxJtNG7XXg8" &
  "d6J649UZJ78UjzfqC+N8/ckwiS1VPdZsFV9zk26lcdrn8apwproXaqDHMsM9qY5zq3B+XOUMXlTFNHNfSLJlqtq0KPQPOW91" &
  "znxrN0oKnFW3Ds7dNqtyjtLH45JNC2dsJXfiaoVApHLa23dayk3auh/RWkpJ+K/u75j7vSmmdXJ/r28CJhxZld3613tp5P2c" &
  "H8PJzx8vXnqn6r0Ol2EiWN518c73c+LgG+jl4VD+xmIwEbZlmAs4t8ejmrgHmMv6cNV1ypymnsoZFmHeiiK8rShJXJwWACur" &
  "SCwGQJA8XtxWTfD+dYD8Ogwmw5nWkbiAWS18ZXVdA/T16z7RAIm6TAUAQrlSrF8k7WV/7GUSogESdZkKAITmSsUdxO74WZX9" &
  "XTkJGiBRlqkAQMyViusXM+1lVVaWJMoyJaMKZTx0JshT9/t9mOEDx8qeZ4maTIwqB6AsPPQI6xePY5dZ2W69ThM1mRhVApCU" &
  "hX7A0fPJq8Zp3uuRaDcSZZnyiYQyCBDExzfOsPbVwNm+Myw82pNERSYk8J0CcFIm9Z+CRFCZta8d5+vnrq3bJ8HCwydqMnEz" &
  "neYAh1KUbZMFIfuC9nzZlmnrljn2HT7BF53OyRPQ6RSAwQWlQt23d6mv/96rnlzW9oQ14BLMqasnc0IC6zQDYHBekEmZhgFh" &
  "sD+a1ndC5k4cCb5o9WROSDAdlY8wOJSKjiOcP9URGw+5hIEWZOKCOKpY5to561vyOK/hfZOx8Inkiy5JsM3KaOf8O5LD4Y9e" &
  "30H7kE9kX3QqAQBTzqhUwASn//yztrrs980n0i86kwCAeZlvZz72fuB0HTgj1ccf1YIz/aJDqJ9MJCpl4QWJd3XJ/12FFcEp" &
  "WQGJ/IsOd88nEji7mtV5paacsuKdk6sGj3pvTSKRftHh7vlE4kSjUrFIaoNnr3I19vveuvG4xNkXHULziZSVcmGY8Binswzh" &
  "bD4h8UVPZSLkJgJAVSnCa3Pw+BebhVof24zZnKYyEXITAaCuVMT8+DiA3N+aG38fFSSMk3FO50QoTqSmVAgwpdbVAGU/Iv7c" &
  "QkLqjPN0TlwRJ3KmlNUBEDmtxsp7+2hM0R6RRWs+of57nNkOah+Jvf9hAJlSfYeZgkqWMhx2UO4RyYP6m2n/lmD+DwkM5e9K" &
  "dQQJnBqyuaUAnE0OFM7xHbQ+xpnstux9Ph0DSJTS+NZiL/avfV2j8Rv7IQEF07S2AcxB4wUocKaU6C13LvnBMYugATenfUxO" &
  "phT0RqdRqv2hm6JSETT8ALOOfx0NMCe+u2y5xAUA1JTKOfkpaUBCJvFFXwKID93zIsqSBtyclM0p6bROkHuD+fGiTEmnCxYM" &
  "pGoyFTpd4e+TqcsUY/WCoY6ZT379goHzi+PigoHzq+N1dRXzn4ACcGEVswpUnXf+9YIhd94vBzuWfOVDO7LwxrUl/sQG3hw4" &
  "8ryTLxjixsUuyJ33y4Ejf2HBICk/fz1w5OsLhriKsUx+/mpgdKcLhnwVsx+fn18BKgu/Snmke4ifjnZYxSzgxJHvYpVyumCY" &
  "blxYxYTzbwdtzW84nsmCIWxcLNFIuPPvj9YmAPkeAuM6OPqcf3+osfJRsjH5uYegbO7ob2s42/fKRxnnmXEtkbgt5XROrxLn" &
  "/My4xtH3nI8lnDi9cgC1VYxP6OYaeH+4VUoHIIT8Zsj/Zdw5+oeeSzD9KqUDEEKTzdCp8f9YwmkxnnMA+R4CGnXO+wYWxHB6" &
  "e5M6AFPOuGCIxj+ZFX+iHwauBEDkzFcxGk7xaszWDeOVYMKTr2IWYja1YdwDMLWa44KBFYc/vyTsmXbodfbMwIwLBsN0hv5C" &
  "zGGhskk5KTM51WQHqLNT3Z9fyCl1/1DWTt8FdAsG5FwMalsNZ9w3Awjx27huLtM4zvn1oNG4nxvXlDVAOb8kzIQOK4rAKTYZ" &
  "x5l8xbEg7ncHOvcldRObDM648xwnsQb05ncpRX/fg4rzK0FTRzoxhJPEglj9Tj3+D4Z/nu+TuedjAAAAAElFTkSuQmCC"

proc run() =
  InitWindow(800, 450, "rayndl [aseprite] simple")
  SetTargetFPS(60)

  let png = decode(sheetPngBase64)
  var bytes = newSeq[uint8](png.len)
  for i, c in png: bytes[i] = uint8(c)
  var sheet = LoadImageFromMemory(".png", bytes)
  var hero = LoadAsepriteFromMemory(sheetJson, sheet)
  UnloadImage(sheet)

  var anim = NewAsepriteAnimation(hero, "IDLE")
  var running = false

  while not WindowShouldClose():
    if IsKeyPressed(KEY_SPACE) or
       IsGestureDetected(GESTURE_TAP):
      running = not running
      PlayAsepriteAnimation(anim,
        if running: "RUN" else: "IDLE")
    UpdateAsepriteAnimation(anim)

    BeginDrawing()
    ClearBackground(RAYWHITE)
    DrawAsepriteAnimationEx(anim,
      vec2(GetScreenWidth().float32 / 2 - 192,
           GetScreenHeight().float32 / 2 - 192),
      0, 3)
    DrawText(if running: "RUN" else: "IDLE", 20, 20, 30, DARKGRAY)
    DrawText("SPACE / tap: toggle animation",
             20, GetScreenHeight() - 40, 20, GRAY)
    EndDrawing()

  UnloadAseprite(hero)
  CloseWindow()

rayndlMain: run()
