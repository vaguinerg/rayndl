## textutils.nim — raylib text string management functions (the
## `Text*` family from raylib.h, module: text).
##
## These operate on plain byte strings (ASCII semantics, like
## raylib: no UTF-8 awareness), adapted to Nim types: where C
## returns a `const char *` into a static buffer or heap memory the
## caller must free, rayndl returns a Nim `string`; where C takes
## `char *dst` / `int *position` out-parameters, rayndl takes
## `var string` / `var int`. No static buffers, no manual freeing,
## and no 1024-byte truncation limit (raylib's
## MAX_TEXT_BUFFER_LENGTH) — results are exact for any length.

import std/[strutils, math]

proc TextCopy*(dst: var string, src: string): int =
  ## Copy one string to another, returns bytes copied.
  dst = src
  src.len

proc TextIsEqual*(text1, text2: string): bool =
  ## Check if two text strings are equal.
  text1 == text2

proc TextLength*(text: string): int =
  ## Get text length in bytes (raylib checks for '\\0' ending;
  ## a Nim string already knows its length).
  text.len

proc formatOne(spec: string, arg: string): string =
  ## Format one argument for one printf conversion specification
  ## (the part after '%', without the conversion letter handling
  ## done by the caller is included: `spec` ends with the letter).
  ## Supports flags `-`, `+`, space, `0`, `#`, field width and
  ## `.precision`, and conversions d i u x X o f F e E g G s c %.
  ## Length modifiers (h, l, ll, z, t, j) are accepted and ignored.
  var i = 0
  var flagLeft, flagPlus, flagSpace, flagZero, flagHash = false
  while i < spec.len and spec[i] in "-+ 0#":
    case spec[i]
    of '-': flagLeft = true
    of '+': flagPlus = true
    of ' ': flagSpace = true
    of '0': flagZero = true
    else: flagHash = true
    inc i
  var width = 0
  while i < spec.len and spec[i] in Digits:
    width = width * 10 + (spec[i].ord - '0'.ord)
    inc i
  var precision = -1
  if i < spec.len and spec[i] == '.':
    inc i
    precision = 0
    while i < spec.len and spec[i] in Digits:
      precision = precision * 10 + (spec[i].ord - '0'.ord)
      inc i
  while i < spec.len and spec[i] in "hlz tjqL": inc i
  if i >= spec.len: return "%" & spec
  let conv = spec[i]
  var body = ""
  var sign = ""
  var prefix = ""
  case conv
  of '%':
    body = "%"
  of 's':
    body = arg
    if precision >= 0 and body.len > precision:
      body = body[0 ..< precision]
  of 'c':
    body = if arg.len > 0: $arg[0] else: ""
  of 'd', 'i', 'u', 'x', 'X', 'o':
    var value: int64 = 0
    try: value = parseBiggestInt(arg.strip)
    except ValueError:
      try: value = int64(parseFloat(arg.strip))
      except ValueError: value = 0
    var digits: string
    if conv in "di":
      if value < 0:
        sign = "-"
        value = -value
      elif flagPlus: sign = "+"
      elif flagSpace: sign = " "
      digits = $value
    elif conv == 'u':
      digits = $cast[uint64](value)
    elif conv in "xX":
      digits = toHex(cast[uint64](value)).strip(leading = true,
                                                trailing = false,
                                                chars = {'0'})
      if digits.len == 0: digits = "0"
      if conv == 'x': digits = digits.toLowerAscii
      if flagHash and value != 0:
        prefix = if conv == 'x': "0x" else: "0X"
    else: # 'o'
      var v = cast[uint64](value)
      digits = if v == 0: "0" else: ""
      while v > 0:
        digits = char('0'.ord + int(v and 7)) & digits
        v = v shr 3
      if flagHash and not digits.startsWith("0"): prefix = "0"
    if precision >= 0:
      flagZero = false
      if digits.len < precision:
        digits = repeat('0', precision - digits.len) & digits
      if precision == 0 and digits == "0": digits = ""
    body = digits
  of 'f', 'F', 'e', 'E', 'g', 'G':
    var value = 0.0
    try: value = parseFloat(arg.strip)
    except ValueError: value = 0.0
    if value < 0 or (value == 0.0 and math.signbit(value)):
      sign = "-"
      value = -value
    elif flagPlus: sign = "+"
    elif flagSpace: sign = " "
    let prec = if precision >= 0: precision else: 6
    if value != value:
      body = if conv in "FEG": "NAN" else: "nan"
      flagZero = false
    elif value == Inf:
      body = if conv in "FEG": "INF" else: "inf"
      flagZero = false
    elif conv in "fF":
      body = formatFloat(value, ffDecimal, prec)
      if flagHash and '.' notin body: body &= "."
    elif conv in "eE":
      body = formatFloat(value, ffScientific, prec)
      if conv == 'E': body = body.toUpperAscii
    else: # g/G: significant digits, trailing zeros removed
      let p = if prec == 0: 1 else: prec
      body = formatFloat(value, ffDefault, p)
      if not flagHash:
        # %g removes trailing zeros (Nim's ffDefault keeps them
        # in scientific notation, e.g. 1.23000e-05).
        var mantissa = body
        var exponent = ""
        let ePos = body.find({'e', 'E'})
        if ePos >= 0:
          mantissa = body[0 ..< ePos]
          exponent = body[ePos .. ^1]
        if '.' in mantissa:
          mantissa = mantissa.strip(leading = false, trailing = true,
                                    chars = {'0'})
          if mantissa.endsWith("."): mantissa.setLen(mantissa.len - 1)
        body = mantissa & exponent
      if flagHash and '.' notin body and 'e' notin body and
         'E' notin body:
        body &= "."
      if conv == 'G': body = body.toUpperAscii
  else:
    # Unknown conversion: pass it through literally, like a
    # lenient printf would not, but never crash or drop text.
    return "%" & spec
  result = sign & prefix & body
  if result.len < width:
    let pad = width - result.len
    if flagLeft:
      result &= repeat(' ', pad)
    elif flagZero and conv notin "sc%":
      result = sign & prefix & repeat('0', pad) & body
    else:
      result = repeat(' ', pad) & result

proc TextFormat*(text: string, args: varargs[string, `$`]): string =
  ## Text formatting with variables (sprintf() style). Arguments
  ## are converted with `$`, so ints, floats, strings, chars and
  ## any `$`-able value work: `TextFormat("%s: %d (%.1f%%)", name,
  ## count, pct)`. Supported conversions: %d %i %u %x %X %o %f %F
  ## %e %E %g %G %s %c %%, with `-+ 0#` flags, width and precision.
  ## Extra arguments are ignored; a conversion with no argument
  ## left is emitted literally.
  result = newStringOfCap(text.len + 16)
  var argIndex = 0
  var i = 0
  while i < text.len:
    if text[i] != '%':
      result.add text[i]
      inc i
      continue
    # Scan the conversion specification.
    var j = i + 1
    while j < text.len and text[j] in "-+ 0#": inc j
    while j < text.len and text[j] in Digits: inc j
    if j < text.len and text[j] == '.':
      inc j
      while j < text.len and text[j] in Digits: inc j
    while j < text.len and text[j] in "hlztjqL": inc j
    if j >= text.len:
      result.add text[i .. ^1]
      break
    let spec = text[i + 1 .. j]
    if text[j] == '%':
      result.add formatOne(spec, "")
    elif argIndex < args.len:
      result.add formatOne(spec, args[argIndex])
      inc argIndex
    else:
      result.add "%" & spec
    i = j + 1

proc TextSubtext*(text: string, position, length: int): string =
  ## Get a piece of a text string. Out-of-range position/length
  ## are clamped (raylib trusts the caller; rayndl does not read
  ## out of bounds).
  if position < 0 or position >= text.len or length <= 0: return ""
  let stop = min(text.len, position + length)
  text[position ..< stop]

proc TextReplace*(text, replace, by: string): string =
  ## Replace every occurrence of `replace` in `text` with `by`.
  ## (raylib: WARNING: memory must be freed! — not in Nim.)
  if replace.len == 0: return text
  text.replace(replace, by)

proc TextInsert*(text, insert: string, position: int): string =
  ## Insert text at a position (clamped to the string bounds).
  ## (raylib: WARNING: memory must be freed! — not in Nim.)
  let pos = clamp(position, 0, text.len)
  text[0 ..< pos] & insert & text[pos .. ^1]

proc TextJoin*(textList: openArray[string], delimiter: string): string =
  ## Join text strings with delimiter.
  textList.join(delimiter)

proc TextJoin*(textList: openArray[string], count: int,
               delimiter: string): string =
  ## Join the first `count` text strings with delimiter
  ## (raylib signature order).
  let n = clamp(count, 0, textList.len)
  if n == 0: return ""
  textList.toOpenArray(0, n - 1).join(delimiter)

proc TextSplit*(text: string, delimiter: char): seq[string] =
  ## Split text into multiple strings. Empty pieces are kept,
  ## matching raylib (a leading/trailing delimiter yields an
  ## empty first/last piece). No 128-piece / 1024-byte limits.
  text.split(delimiter)

proc TextSplit*(text: string, delimiter: char,
                count: var int): seq[string] =
  ## Split text into multiple strings, count returned by parameter
  ## (raylib signature).
  result = TextSplit(text, delimiter)
  count = result.len

proc TextAppend*(text: var string, append: string,
                 position: var int) =
  ## Append text at a specific position and move cursor!
  ## Writes `append` starting at `position` (overwriting what was
  ## there, extending the string as needed) and advances
  ## `position` past the appended text, like raylib.
  if position < 0: position = 0
  if position > text.len:
    text &= repeat(' ', position - text.len)
  let endPos = position + append.len
  if endPos > text.len: text.setLen(endPos)
  for k, c in append: text[position + k] = c
  position = endPos

proc TextFindIndex*(text, find: string): int =
  ## Find first text occurrence within a string, -1 if not found.
  text.find(find)

proc TextToUpper*(text: string): string =
  ## Get upper case version of provided string (ASCII, like raylib).
  text.toUpperAscii

proc TextToLower*(text: string): string =
  ## Get lower case version of provided string (ASCII, like raylib).
  text.toLowerAscii

proc TextToPascal*(text: string): string =
  ## Get Pascal case notation version of provided string:
  ## "hello_world" -> "HelloWorld". Underscores are removed and
  ## the following character is upper-cased.
  result = newStringOfCap(text.len)
  var upperNext = true
  for c in text:
    if c == '_':
      upperNext = true
    elif upperNext:
      result.add c.toUpperAscii
      upperNext = false
    else:
      result.add c

proc TextToSnake*(text: string): string =
  ## Get Snake case notation version of provided string:
  ## "helloWorld" -> "hello_world".
  result = newStringOfCap(text.len + 4)
  for i, c in text:
    if c in 'A' .. 'Z':
      if i >= 1: result.add '_'
      result.add c.toLowerAscii
    else:
      result.add c

proc TextToCamel*(text: string): string =
  ## Get Camel case notation version of provided string:
  ## "hello_world" -> "helloWorld".
  result = newStringOfCap(text.len)
  var upperNext = false
  var first = true
  for c in text:
    if c == '_':
      if not first: upperNext = true
    elif first:
      result.add c.toLowerAscii
      first = false
    elif upperNext:
      result.add c.toUpperAscii
      upperNext = false
    else:
      result.add c

proc TextToInteger*(text: string): int =
  ## Get integer value from text. An optional leading `+`/`-` sign
  ## is honoured (raylib 5.5 does too, despite the header note);
  ## parsing stops at the first non-digit.
  var i = 0
  var sign = 1
  if i < text.len and text[i] in "+-":
    if text[i] == '-': sign = -1
    inc i
  var value = 0
  while i < text.len and text[i] in Digits:
    value = value * 10 + (text[i].ord - '0'.ord)
    inc i
  value * sign

proc TextToFloat*(text: string): float32 =
  ## Get float value from text. An optional leading `+`/`-` sign
  ## is honoured; parsing stops at the first character that is not
  ## a digit or the single decimal point.
  var i = 0
  var sign = 1.0
  if i < text.len and text[i] in "+-":
    if text[i] == '-': sign = -1.0
    inc i
  var value = 0.0
  while i < text.len and text[i] in Digits:
    value = value * 10.0 + float(text[i].ord - '0'.ord)
    inc i
  if i < text.len and text[i] == '.':
    inc i
    var divisor = 10.0
    while i < text.len and text[i] in Digits:
      value += float(text[i].ord - '0'.ord) / divisor
      divisor *= 10.0
      inc i
  float32(value * sign)
