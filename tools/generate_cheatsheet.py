#!/usr/bin/env python3
"""Generate CHEATSHEET.md from the exported Nim signatures in src/.

The cheatsheet lists every public symbol reachable through
`import rayndl`: all exported procs/funcs/templates (with overloads),
types, enums and constants, grouped like the raylib cheatsheet
(core / shapes / textures / text / models / audio, then rlgl and
raymath) plus the extra modules (raygui, reasings, mobile)
and rayndl's own extensions.

Signatures and doc comments are extracted from the Nim sources, so
the file can never drift from the code: rerun this script after any
API change and commit the regenerated CHEATSHEET.md.

    python3 tools/generate_cheatsheet.py

The category/description map for the 880 raylib/rlgl/raymath
functions (RAYLIB_MAP below) mirrors the section banners and
trailing comments of raylib 5.5's raylib.h / rlgl.h / raymath.h;
it is embedded so generation needs nothing but this repository.
Descriptions prefer the Nim doc comment when one exists and fall
back to the raylib header comment.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "src"
OUT = ROOT / "CHEATSHEET.md"

# name -> (section, subcategory, raylib header description), in
# raylib.h / rlgl.h / raymath.h declaration order.
RAYLIB_MAP = {
    'InitWindow': ('core', 'Window-related functions', 'Initialize window and OpenGL context'),
    'CloseWindow': ('core', 'Window-related functions', 'Close window and unload OpenGL context'),
    'WindowShouldClose': ('core', 'Window-related functions', 'Check if application should close (KEY_ESCAPE pressed or windows close icon clicked)'),
    'IsWindowReady': ('core', 'Window-related functions', 'Check if window has been initialized successfully'),
    'IsWindowFullscreen': ('core', 'Window-related functions', 'Check if window is currently fullscreen'),
    'IsWindowHidden': ('core', 'Window-related functions', 'Check if window is currently hidden'),
    'IsWindowMinimized': ('core', 'Window-related functions', 'Check if window is currently minimized'),
    'IsWindowMaximized': ('core', 'Window-related functions', 'Check if window is currently maximized'),
    'IsWindowFocused': ('core', 'Window-related functions', 'Check if window is currently focused'),
    'IsWindowResized': ('core', 'Window-related functions', 'Check if window has been resized last frame'),
    'IsWindowState': ('core', 'Window-related functions', 'Check if one specific window flag is enabled'),
    'SetWindowState': ('core', 'Window-related functions', 'Set window configuration state using flags'),
    'ClearWindowState': ('core', 'Window-related functions', 'Clear window configuration state flags'),
    'ToggleFullscreen': ('core', 'Window-related functions', 'Toggle window state: fullscreen/windowed, resizes monitor to match window resolution'),
    'ToggleBorderlessWindowed': ('core', 'Window-related functions', 'Toggle window state: borderless windowed, resizes window to match monitor resolution'),
    'MaximizeWindow': ('core', 'Window-related functions', 'Set window state: maximized, if resizable'),
    'MinimizeWindow': ('core', 'Window-related functions', 'Set window state: minimized, if resizable'),
    'RestoreWindow': ('core', 'Window-related functions', 'Set window state: not minimized/maximized'),
    'SetWindowIcon': ('core', 'Window-related functions', 'Set icon for window (single image, RGBA 32bit)'),
    'SetWindowIcons': ('core', 'Window-related functions', 'Set icon for window (multiple images, RGBA 32bit)'),
    'SetWindowTitle': ('core', 'Window-related functions', 'Set title for window'),
    'SetWindowPosition': ('core', 'Window-related functions', 'Set window position on screen'),
    'SetWindowMonitor': ('core', 'Window-related functions', 'Set monitor for the current window'),
    'SetWindowMinSize': ('core', 'Window-related functions', 'Set window minimum dimensions (for FLAG_WINDOW_RESIZABLE)'),
    'SetWindowMaxSize': ('core', 'Window-related functions', 'Set window maximum dimensions (for FLAG_WINDOW_RESIZABLE)'),
    'SetWindowSize': ('core', 'Window-related functions', 'Set window dimensions'),
    'SetWindowOpacity': ('core', 'Window-related functions', 'Set window opacity [0.0f..1.0f]'),
    'SetWindowFocused': ('core', 'Window-related functions', 'Set window focused'),
    'GetWindowHandle': ('core', 'Window-related functions', 'Get native window handle'),
    'GetScreenWidth': ('core', 'Window-related functions', 'Get current screen width'),
    'GetScreenHeight': ('core', 'Window-related functions', 'Get current screen height'),
    'GetRenderWidth': ('core', 'Window-related functions', 'Get current render width (it considers HiDPI)'),
    'GetRenderHeight': ('core', 'Window-related functions', 'Get current render height (it considers HiDPI)'),
    'GetMonitorCount': ('core', 'Window-related functions', 'Get number of connected monitors'),
    'GetCurrentMonitor': ('core', 'Window-related functions', 'Get current monitor where window is placed'),
    'GetMonitorPosition': ('core', 'Window-related functions', 'Get specified monitor position'),
    'GetMonitorWidth': ('core', 'Window-related functions', 'Get specified monitor width (current video mode used by monitor)'),
    'GetMonitorHeight': ('core', 'Window-related functions', 'Get specified monitor height (current video mode used by monitor)'),
    'GetMonitorPhysicalWidth': ('core', 'Window-related functions', 'Get specified monitor physical width in millimetres'),
    'GetMonitorPhysicalHeight': ('core', 'Window-related functions', 'Get specified monitor physical height in millimetres'),
    'GetMonitorRefreshRate': ('core', 'Window-related functions', 'Get specified monitor refresh rate'),
    'GetWindowPosition': ('core', 'Window-related functions', 'Get window position XY on monitor'),
    'GetWindowScaleDPI': ('core', 'Window-related functions', 'Get window scale DPI factor'),
    'GetMonitorName': ('core', 'Window-related functions', 'Get the human-readable, UTF-8 encoded name of the specified monitor'),
    'SetClipboardText': ('core', 'Window-related functions', 'Set clipboard text content'),
    'GetClipboardText': ('core', 'Window-related functions', 'Get clipboard text content'),
    'GetClipboardImage': ('core', 'Window-related functions', 'Get clipboard image content'),
    'EnableEventWaiting': ('core', 'Window-related functions', 'Enable waiting for events on EndDrawing(), no automatic event polling'),
    'DisableEventWaiting': ('core', 'Window-related functions', 'Disable waiting for events on EndDrawing(), automatic events polling'),
    'ShowCursor': ('core', 'Cursor-related functions', 'Shows cursor'),
    'HideCursor': ('core', 'Cursor-related functions', 'Hides cursor'),
    'IsCursorHidden': ('core', 'Cursor-related functions', 'Check if cursor is not visible'),
    'EnableCursor': ('core', 'Cursor-related functions', 'Enables cursor (unlock cursor)'),
    'DisableCursor': ('core', 'Cursor-related functions', 'Disables cursor (lock cursor)'),
    'IsCursorOnScreen': ('core', 'Cursor-related functions', 'Check if cursor is on the screen'),
    'ClearBackground': ('core', 'Drawing-related functions', 'Set background color (framebuffer clear color)'),
    'BeginDrawing': ('core', 'Drawing-related functions', 'Setup canvas (framebuffer) to start drawing'),
    'EndDrawing': ('core', 'Drawing-related functions', 'End canvas drawing and swap buffers (double buffering)'),
    'BeginMode2D': ('core', 'Drawing-related functions', 'Begin 2D mode with custom camera (2D)'),
    'EndMode2D': ('core', 'Drawing-related functions', 'Ends 2D mode with custom camera'),
    'BeginMode3D': ('core', 'Drawing-related functions', 'Begin 3D mode with custom camera (3D)'),
    'EndMode3D': ('core', 'Drawing-related functions', 'Ends 3D mode and returns to default 2D orthographic mode'),
    'BeginTextureMode': ('core', 'Drawing-related functions', 'Begin drawing to render texture'),
    'EndTextureMode': ('core', 'Drawing-related functions', 'Ends drawing to render texture'),
    'BeginShaderMode': ('core', 'Drawing-related functions', 'Begin custom shader drawing'),
    'EndShaderMode': ('core', 'Drawing-related functions', 'End custom shader drawing (use default shader)'),
    'BeginBlendMode': ('core', 'Drawing-related functions', 'Begin blending mode (alpha, additive, multiplied, subtract, custom)'),
    'EndBlendMode': ('core', 'Drawing-related functions', 'End blending mode (reset to default: alpha blending)'),
    'BeginScissorMode': ('core', 'Drawing-related functions', 'Begin scissor mode (define screen area for following drawing)'),
    'EndScissorMode': ('core', 'Drawing-related functions', 'End scissor mode'),
    'BeginVrStereoMode': ('core', 'Drawing-related functions', 'Begin stereo rendering (requires VR simulator)'),
    'EndVrStereoMode': ('core', 'Drawing-related functions', 'End stereo rendering (requires VR simulator)'),
    'LoadVrStereoConfig': ('core', 'VR stereo config functions for VR simulator', 'Load VR stereo config for VR simulator device parameters'),
    'UnloadVrStereoConfig': ('core', 'VR stereo config functions for VR simulator', 'Unload VR stereo config'),
    'LoadShader': ('core', 'Shader management functions', 'Load shader from files and bind default locations'),
    'LoadShaderFromMemory': ('core', 'Shader management functions', 'Load shader from code strings and bind default locations'),
    'IsShaderValid': ('core', 'Shader management functions', 'Check if a shader is valid (loaded on GPU)'),
    'GetShaderLocation': ('core', 'Shader management functions', 'Get shader uniform location'),
    'GetShaderLocationAttrib': ('core', 'Shader management functions', 'Get shader attribute location'),
    'SetShaderValue': ('core', 'Shader management functions', 'Set shader uniform value'),
    'SetShaderValueV': ('core', 'Shader management functions', 'Set shader uniform value vector'),
    'SetShaderValueMatrix': ('core', 'Shader management functions', 'Set shader uniform value (matrix 4x4)'),
    'SetShaderValueTexture': ('core', 'Shader management functions', 'Set shader uniform value for texture (sampler2d)'),
    'UnloadShader': ('core', 'Shader management functions', 'Unload shader from GPU memory (VRAM)'),
    'GetScreenToWorldRay': ('core', 'Screen-space-related functions', 'Get a ray trace from screen position (i.e mouse)'),
    'GetScreenToWorldRayEx': ('core', 'Screen-space-related functions', 'Get a ray trace from screen position (i.e mouse) in a viewport'),
    'GetWorldToScreen': ('core', 'Screen-space-related functions', 'Get the screen space position for a 3d world space position'),
    'GetWorldToScreenEx': ('core', 'Screen-space-related functions', 'Get size position for a 3d world space position'),
    'GetWorldToScreen2D': ('core', 'Screen-space-related functions', 'Get the screen space position for a 2d camera world space position'),
    'GetScreenToWorld2D': ('core', 'Screen-space-related functions', 'Get the world space position for a 2d camera screen space position'),
    'GetCameraMatrix': ('core', 'Screen-space-related functions', 'Get camera transform matrix (view matrix)'),
    'GetCameraMatrix2D': ('core', 'Screen-space-related functions', 'Get camera 2d transform matrix'),
    'SetTargetFPS': ('core', 'Timing-related functions', 'Set target FPS (maximum)'),
    'GetFrameTime': ('core', 'Timing-related functions', 'Get time in seconds for last frame drawn (delta time)'),
    'GetTime': ('core', 'Timing-related functions', 'Get elapsed time in seconds since InitWindow()'),
    'GetFPS': ('core', 'Timing-related functions', 'Get current FPS'),
    'SwapScreenBuffer': ('core', 'Custom frame control functions', 'Swap back buffer with front buffer (screen drawing)'),
    'PollInputEvents': ('core', 'Custom frame control functions', 'Register all input events'),
    'WaitTime': ('core', 'Custom frame control functions', 'Wait for some time (halt program execution)'),
    'SetRandomSeed': ('core', 'Random values generation functions', 'Set the seed for the random number generator'),
    'GetRandomValue': ('core', 'Random values generation functions', 'Get a random value between min and max (both included)'),
    'LoadRandomSequence': ('core', 'Random values generation functions', 'Load random values sequence, no values repeated'),
    'UnloadRandomSequence': ('core', 'Random values generation functions', 'Unload random values sequence'),
    'TakeScreenshot': ('core', 'Misc. functions', 'Takes a screenshot of current screen (filename extension defines format)'),
    'SetConfigFlags': ('core', 'Misc. functions', 'Setup init configuration flags (view FLAGS)'),
    'OpenURL': ('core', 'Misc. functions', 'Open URL with default system browser (if available)'),
    'TraceLog': ('core', 'Misc. functions', 'Show trace log messages (LOG_DEBUG, LOG_INFO, LOG_WARNING, LOG_ERROR...)'),
    'SetTraceLogLevel': ('core', 'Misc. functions', 'Set the current threshold (minimum) log level'),
    'MemAlloc': ('core', 'Misc. functions', 'Internal memory allocator'),
    'MemRealloc': ('core', 'Misc. functions', 'Internal memory reallocator'),
    'MemFree': ('core', 'Misc. functions', 'Internal memory free'),
    'SetTraceLogCallback': ('core', 'Misc. functions', 'Set custom trace log'),
    'SetLoadFileDataCallback': ('core', 'Misc. functions', 'Set custom file binary data loader'),
    'SetSaveFileDataCallback': ('core', 'Misc. functions', 'Set custom file binary data saver'),
    'SetLoadFileTextCallback': ('core', 'Misc. functions', 'Set custom file text data loader'),
    'SetSaveFileTextCallback': ('core', 'Misc. functions', 'Set custom file text data saver'),
    'LoadFileData': ('core', 'Files management functions', 'Load file data as byte array (read)'),
    'UnloadFileData': ('core', 'Files management functions', 'Unload file data allocated by LoadFileData()'),
    'SaveFileData': ('core', 'Files management functions', 'Save data to file from byte array (write), returns true on success'),
    'ExportDataAsCode': ('core', 'Files management functions', 'Export data to code (.h), returns true on success'),
    'LoadFileText': ('core', 'Files management functions', "Load text data from file (read), returns a '\\0' terminated string"),
    'UnloadFileText': ('core', 'Files management functions', 'Unload file text data allocated by LoadFileText()'),
    'SaveFileText': ('core', 'Files management functions', "Save text data to file (write), string must be '\\0' terminated, returns true on success"),
    'FileExists': ('core', 'File system functions', 'Check if file exists'),
    'DirectoryExists': ('core', 'File system functions', 'Check if a directory path exists'),
    'IsFileExtension': ('core', 'File system functions', 'Check file extension (including point: .png, .wav)'),
    'GetFileLength': ('core', 'File system functions', 'Get file length in bytes (NOTE: GetFileSize() conflicts with windows.h)'),
    'GetFileExtension': ('core', 'File system functions', "Get pointer to extension for a filename string (includes dot: '.png')"),
    'GetFileName': ('core', 'File system functions', 'Get pointer to filename for a path string'),
    'GetFileNameWithoutExt': ('core', 'File system functions', 'Get filename string without extension (uses static string)'),
    'GetDirectoryPath': ('core', 'File system functions', 'Get full path for a given fileName with path (uses static string)'),
    'GetPrevDirectoryPath': ('core', 'File system functions', 'Get previous directory path for a given path (uses static string)'),
    'GetWorkingDirectory': ('core', 'File system functions', 'Get current working directory (uses static string)'),
    'GetApplicationDirectory': ('core', 'File system functions', 'Get the directory of the running application (uses static string)'),
    'MakeDirectory': ('core', 'File system functions', 'Create directories (including full path requested), returns 0 on success'),
    'ChangeDirectory': ('core', 'File system functions', 'Change working directory, return true on success'),
    'IsPathFile': ('core', 'File system functions', 'Check if a given path is a file or a directory'),
    'IsFileNameValid': ('core', 'File system functions', 'Check if fileName is valid for the platform/OS'),
    'LoadDirectoryFiles': ('core', 'File system functions', 'Load directory filepaths'),
    'LoadDirectoryFilesEx': ('core', 'File system functions', "Load directory filepaths with extension filtering and recursive directory scan. Use 'DIR' in the filter string to include directories in the result"),
    'UnloadDirectoryFiles': ('core', 'File system functions', 'Unload filepaths'),
    'IsFileDropped': ('core', 'File system functions', 'Check if a file has been dropped into window'),
    'LoadDroppedFiles': ('core', 'File system functions', 'Load dropped filepaths'),
    'UnloadDroppedFiles': ('core', 'File system functions', 'Unload dropped filepaths'),
    'GetFileModTime': ('core', 'File system functions', 'Get file modification time (last write time)'),
    'CompressData': ('core', 'File system functions', 'Compress data (DEFLATE algorithm), memory must be MemFree()'),
    'DecompressData': ('core', 'File system functions', 'Decompress data (DEFLATE algorithm), memory must be MemFree()'),
    'EncodeDataBase64': ('core', 'File system functions', 'Encode data to Base64 string, memory must be MemFree()'),
    'DecodeDataBase64': ('core', 'File system functions', 'Decode Base64 string data, memory must be MemFree()'),
    'ComputeCRC32': ('core', 'File system functions', 'Compute CRC32 hash code'),
    'ComputeMD5': ('core', 'File system functions', 'Compute MD5 hash code, returns static int[4] (16 bytes)'),
    'ComputeSHA1': ('core', 'File system functions', 'Compute SHA1 hash code, returns static int[5] (20 bytes)'),
    'LoadAutomationEventList': ('core', 'File system functions', 'Load automation events list from file, NULL for empty list, capacity = MAX_AUTOMATION_EVENTS'),
    'UnloadAutomationEventList': ('core', 'File system functions', 'Unload automation events list from file'),
    'ExportAutomationEventList': ('core', 'File system functions', 'Export automation events list as text file'),
    'SetAutomationEventList': ('core', 'File system functions', 'Set automation event list to record to'),
    'SetAutomationEventBaseFrame': ('core', 'File system functions', 'Set automation event internal base frame to start recording'),
    'StartAutomationEventRecording': ('core', 'File system functions', 'Start recording automation events (AutomationEventList must be set)'),
    'StopAutomationEventRecording': ('core', 'File system functions', 'Stop recording automation events'),
    'PlayAutomationEvent': ('core', 'File system functions', 'Play a recorded automation event'),
    'IsKeyPressed': ('core', 'Input-related functions: keyboard', 'Check if a key has been pressed once'),
    'IsKeyPressedRepeat': ('core', 'Input-related functions: keyboard', 'Check if a key has been pressed again'),
    'IsKeyDown': ('core', 'Input-related functions: keyboard', 'Check if a key is being pressed'),
    'IsKeyReleased': ('core', 'Input-related functions: keyboard', 'Check if a key has been released once'),
    'IsKeyUp': ('core', 'Input-related functions: keyboard', 'Check if a key is NOT being pressed'),
    'GetKeyPressed': ('core', 'Input-related functions: keyboard', 'Get key pressed (keycode), call it multiple times for keys queued, returns 0 when the queue is empty'),
    'GetCharPressed': ('core', 'Input-related functions: keyboard', 'Get char pressed (unicode), call it multiple times for chars queued, returns 0 when the queue is empty'),
    'SetExitKey': ('core', 'Input-related functions: keyboard', 'Set a custom key to exit program (default is ESC)'),
    'IsGamepadAvailable': ('core', 'Input-related functions: gamepads', 'Check if a gamepad is available'),
    'GetGamepadName': ('core', 'Input-related functions: gamepads', 'Get gamepad internal name id'),
    'IsGamepadButtonPressed': ('core', 'Input-related functions: gamepads', 'Check if a gamepad button has been pressed once'),
    'IsGamepadButtonDown': ('core', 'Input-related functions: gamepads', 'Check if a gamepad button is being pressed'),
    'IsGamepadButtonReleased': ('core', 'Input-related functions: gamepads', 'Check if a gamepad button has been released once'),
    'IsGamepadButtonUp': ('core', 'Input-related functions: gamepads', 'Check if a gamepad button is NOT being pressed'),
    'GetGamepadButtonPressed': ('core', 'Input-related functions: gamepads', 'Get the last gamepad button pressed'),
    'GetGamepadAxisCount': ('core', 'Input-related functions: gamepads', 'Get gamepad axis count for a gamepad'),
    'GetGamepadAxisMovement': ('core', 'Input-related functions: gamepads', 'Get axis movement value for a gamepad axis'),
    'SetGamepadMappings': ('core', 'Input-related functions: gamepads', 'Set internal gamepad mappings (SDL_GameControllerDB)'),
    'SetGamepadVibration': ('core', 'Input-related functions: gamepads', 'Set gamepad vibration for both motors (duration in seconds)'),
    'IsMouseButtonPressed': ('core', 'Input-related functions: mouse', 'Check if a mouse button has been pressed once'),
    'IsMouseButtonDown': ('core', 'Input-related functions: mouse', 'Check if a mouse button is being pressed'),
    'IsMouseButtonReleased': ('core', 'Input-related functions: mouse', 'Check if a mouse button has been released once'),
    'IsMouseButtonUp': ('core', 'Input-related functions: mouse', 'Check if a mouse button is NOT being pressed'),
    'GetMouseX': ('core', 'Input-related functions: mouse', 'Get mouse position X'),
    'GetMouseY': ('core', 'Input-related functions: mouse', 'Get mouse position Y'),
    'GetMousePosition': ('core', 'Input-related functions: mouse', 'Get mouse position XY'),
    'GetMouseDelta': ('core', 'Input-related functions: mouse', 'Get mouse delta between frames'),
    'SetMousePosition': ('core', 'Input-related functions: mouse', 'Set mouse position XY'),
    'SetMouseOffset': ('core', 'Input-related functions: mouse', 'Set mouse offset'),
    'SetMouseScale': ('core', 'Input-related functions: mouse', 'Set mouse scaling'),
    'GetMouseWheelMove': ('core', 'Input-related functions: mouse', 'Get mouse wheel movement for X or Y, whichever is larger'),
    'GetMouseWheelMoveV': ('core', 'Input-related functions: mouse', 'Get mouse wheel movement for both X and Y'),
    'SetMouseCursor': ('core', 'Input-related functions: mouse', 'Set mouse cursor'),
    'GetTouchX': ('core', 'Input-related functions: touch', 'Get touch position X for touch point 0 (relative to screen size)'),
    'GetTouchY': ('core', 'Input-related functions: touch', 'Get touch position Y for touch point 0 (relative to screen size)'),
    'GetTouchPosition': ('core', 'Input-related functions: touch', 'Get touch position XY for a touch point index (relative to screen size)'),
    'GetTouchPointId': ('core', 'Input-related functions: touch', 'Get touch point identifier for given index'),
    'GetTouchPointCount': ('core', 'Input-related functions: touch', 'Get number of touch points'),
    'SetGesturesEnabled': ('rgestures', 'rgestures', 'Enable a set of gestures using flags'),
    'IsGestureDetected': ('rgestures', 'rgestures', 'Check if a gesture have been detected'),
    'GetGestureDetected': ('rgestures', 'rgestures', 'Get latest detected gesture'),
    'GetGestureHoldDuration': ('rgestures', 'rgestures', 'Get gesture hold time in seconds'),
    'GetGestureDragVector': ('rgestures', 'rgestures', 'Get gesture drag vector'),
    'GetGestureDragAngle': ('rgestures', 'rgestures', 'Get gesture drag angle'),
    'GetGesturePinchVector': ('rgestures', 'rgestures', 'Get gesture pinch delta'),
    'GetGesturePinchAngle': ('rgestures', 'rgestures', 'Get gesture pinch angle'),
    'UpdateCamera': ('rcamera', 'rcamera', 'Update camera position for selected mode'),
    'UpdateCameraPro': ('rcamera', 'rcamera', 'Update camera movement/rotation'),
    'SetShapesTexture': ('shapes', 'shapes', 'Set texture and rectangle to be used on shapes drawing'),
    'GetShapesTexture': ('shapes', 'shapes', 'Get texture that is used for shapes drawing'),
    'GetShapesTextureRectangle': ('shapes', 'shapes', 'Get texture source rectangle that is used for shapes drawing'),
    'DrawPixel': ('shapes', 'Basic shapes drawing functions', 'Draw a pixel using geometry [Can be slow, use with care]'),
    'DrawPixelV': ('shapes', 'Basic shapes drawing functions', 'Draw a pixel using geometry (Vector version) [Can be slow, use with care]'),
    'DrawLine': ('shapes', 'Basic shapes drawing functions', 'Draw a line'),
    'DrawLineV': ('shapes', 'Basic shapes drawing functions', 'Draw a line (using gl lines)'),
    'DrawLineEx': ('shapes', 'Basic shapes drawing functions', 'Draw a line (using triangles/quads)'),
    'DrawLineStrip': ('shapes', 'Basic shapes drawing functions', 'Draw lines sequence (using gl lines)'),
    'DrawLineBezier': ('shapes', 'Basic shapes drawing functions', 'Draw line segment cubic-bezier in-out interpolation'),
    'DrawCircle': ('shapes', 'Basic shapes drawing functions', 'Draw a color-filled circle'),
    'DrawCircleSector': ('shapes', 'Basic shapes drawing functions', 'Draw a piece of a circle'),
    'DrawCircleSectorLines': ('shapes', 'Basic shapes drawing functions', 'Draw circle sector outline'),
    'DrawCircleGradient': ('shapes', 'Basic shapes drawing functions', 'Draw a gradient-filled circle'),
    'DrawCircleV': ('shapes', 'Basic shapes drawing functions', 'Draw a color-filled circle (Vector version)'),
    'DrawCircleLines': ('shapes', 'Basic shapes drawing functions', 'Draw circle outline'),
    'DrawCircleLinesV': ('shapes', 'Basic shapes drawing functions', 'Draw circle outline (Vector version)'),
    'DrawEllipse': ('shapes', 'Basic shapes drawing functions', 'Draw ellipse'),
    'DrawEllipseLines': ('shapes', 'Basic shapes drawing functions', 'Draw ellipse outline'),
    'DrawRing': ('shapes', 'Basic shapes drawing functions', 'Draw ring'),
    'DrawRingLines': ('shapes', 'Basic shapes drawing functions', 'Draw ring outline'),
    'DrawRectangle': ('shapes', 'Basic shapes drawing functions', 'Draw a color-filled rectangle'),
    'DrawRectangleV': ('shapes', 'Basic shapes drawing functions', 'Draw a color-filled rectangle (Vector version)'),
    'DrawRectangleRec': ('shapes', 'Basic shapes drawing functions', 'Draw a color-filled rectangle'),
    'DrawRectanglePro': ('shapes', 'Basic shapes drawing functions', 'Draw a color-filled rectangle with pro parameters'),
    'DrawRectangleGradientV': ('shapes', 'Basic shapes drawing functions', 'Draw a vertical-gradient-filled rectangle'),
    'DrawRectangleGradientH': ('shapes', 'Basic shapes drawing functions', 'Draw a horizontal-gradient-filled rectangle'),
    'DrawRectangleGradientEx': ('shapes', 'Basic shapes drawing functions', 'Draw a gradient-filled rectangle with custom vertex colors'),
    'DrawRectangleLines': ('shapes', 'Basic shapes drawing functions', 'Draw rectangle outline'),
    'DrawRectangleLinesEx': ('shapes', 'Basic shapes drawing functions', 'Draw rectangle outline with extended parameters'),
    'DrawRectangleRounded': ('shapes', 'Basic shapes drawing functions', 'Draw rectangle with rounded edges'),
    'DrawRectangleRoundedLines': ('shapes', 'Basic shapes drawing functions', 'Draw rectangle lines with rounded edges'),
    'DrawRectangleRoundedLinesEx': ('shapes', 'Basic shapes drawing functions', 'Draw rectangle with rounded edges outline'),
    'DrawTriangle': ('shapes', 'Basic shapes drawing functions', 'Draw a color-filled triangle (vertex in counter-clockwise order!)'),
    'DrawTriangleLines': ('shapes', 'Basic shapes drawing functions', 'Draw triangle outline (vertex in counter-clockwise order!)'),
    'DrawTriangleFan': ('shapes', 'Basic shapes drawing functions', 'Draw a triangle fan defined by points (first vertex is the center)'),
    'DrawTriangleStrip': ('shapes', 'Basic shapes drawing functions', 'Draw a triangle strip defined by points'),
    'DrawPoly': ('shapes', 'Basic shapes drawing functions', 'Draw a regular polygon (Vector version)'),
    'DrawPolyLines': ('shapes', 'Basic shapes drawing functions', 'Draw a polygon outline of n sides'),
    'DrawPolyLinesEx': ('shapes', 'Basic shapes drawing functions', 'Draw a polygon outline of n sides with extended parameters'),
    'DrawSplineLinear': ('shapes', 'Splines drawing functions', 'Draw spline: Linear, minimum 2 points'),
    'DrawSplineBasis': ('shapes', 'Splines drawing functions', 'Draw spline: B-Spline, minimum 4 points'),
    'DrawSplineCatmullRom': ('shapes', 'Splines drawing functions', 'Draw spline: Catmull-Rom, minimum 4 points'),
    'DrawSplineBezierQuadratic': ('shapes', 'Splines drawing functions', 'Draw spline: Quadratic Bezier, minimum 3 points (1 control point): [p1, c2, p3, c4...]'),
    'DrawSplineBezierCubic': ('shapes', 'Splines drawing functions', 'Draw spline: Cubic Bezier, minimum 4 points (2 control points): [p1, c2, c3, p4, c5, c6...]'),
    'DrawSplineSegmentLinear': ('shapes', 'Splines drawing functions', 'Draw spline segment: Linear, 2 points'),
    'DrawSplineSegmentBasis': ('shapes', 'Splines drawing functions', 'Draw spline segment: B-Spline, 4 points'),
    'DrawSplineSegmentCatmullRom': ('shapes', 'Splines drawing functions', 'Draw spline segment: Catmull-Rom, 4 points'),
    'DrawSplineSegmentBezierQuadratic': ('shapes', 'Splines drawing functions', 'Draw spline segment: Quadratic Bezier, 2 points, 1 control point'),
    'DrawSplineSegmentBezierCubic': ('shapes', 'Splines drawing functions', 'Draw spline segment: Cubic Bezier, 2 points, 2 control points'),
    'GetSplinePointLinear': ('shapes', 'Spline segment point evaluation functions, for a given t [0.0f .. 1.0f]', 'Get (evaluate) spline point: Linear'),
    'GetSplinePointBasis': ('shapes', 'Spline segment point evaluation functions, for a given t [0.0f .. 1.0f]', 'Get (evaluate) spline point: B-Spline'),
    'GetSplinePointCatmullRom': ('shapes', 'Spline segment point evaluation functions, for a given t [0.0f .. 1.0f]', 'Get (evaluate) spline point: Catmull-Rom'),
    'GetSplinePointBezierQuad': ('shapes', 'Spline segment point evaluation functions, for a given t [0.0f .. 1.0f]', 'Get (evaluate) spline point: Quadratic Bezier'),
    'GetSplinePointBezierCubic': ('shapes', 'Spline segment point evaluation functions, for a given t [0.0f .. 1.0f]', 'Get (evaluate) spline point: Cubic Bezier'),
    'CheckCollisionRecs': ('shapes', 'Basic shapes collision detection functions', 'Check collision between two rectangles'),
    'CheckCollisionCircles': ('shapes', 'Basic shapes collision detection functions', 'Check collision between two circles'),
    'CheckCollisionCircleRec': ('shapes', 'Basic shapes collision detection functions', 'Check collision between circle and rectangle'),
    'CheckCollisionCircleLine': ('shapes', 'Basic shapes collision detection functions', 'Check if circle collides with a line created betweeen two points [p1] and [p2]'),
    'CheckCollisionPointRec': ('shapes', 'Basic shapes collision detection functions', 'Check if point is inside rectangle'),
    'CheckCollisionPointCircle': ('shapes', 'Basic shapes collision detection functions', 'Check if point is inside circle'),
    'CheckCollisionPointTriangle': ('shapes', 'Basic shapes collision detection functions', 'Check if point is inside a triangle'),
    'CheckCollisionPointLine': ('shapes', 'Basic shapes collision detection functions', 'Check if point belongs to line created between two points [p1] and [p2] with defined margin in pixels [threshold]'),
    'CheckCollisionPointPoly': ('shapes', 'Basic shapes collision detection functions', 'Check if point is within a polygon described by array of vertices'),
    'CheckCollisionLines': ('shapes', 'Basic shapes collision detection functions', 'Check the collision between two lines defined by two points each, returns collision point by reference'),
    'GetCollisionRec': ('shapes', 'Basic shapes collision detection functions', 'Get collision rectangle for two rectangles collision'),
    'LoadImage': ('textures', 'Image loading functions', 'Load image from file into CPU memory (RAM)'),
    'LoadImageRaw': ('textures', 'Image loading functions', 'Load image from RAW file data'),
    'LoadImageAnim': ('textures', 'Image loading functions', 'Load image sequence from file (frames appended to image.data)'),
    'LoadImageAnimFromMemory': ('textures', 'Image loading functions', 'Load image sequence from memory buffer'),
    'LoadImageFromMemory': ('textures', 'Image loading functions', "Load image from memory buffer, fileType refers to extension: i.e. '.png'"),
    'LoadImageFromTexture': ('textures', 'Image loading functions', 'Load image from GPU texture data'),
    'LoadImageFromScreen': ('textures', 'Image loading functions', 'Load image from screen buffer and (screenshot)'),
    'IsImageValid': ('textures', 'Image loading functions', 'Check if an image is valid (data and parameters)'),
    'UnloadImage': ('textures', 'Image loading functions', 'Unload image from CPU memory (RAM)'),
    'ExportImage': ('textures', 'Image loading functions', 'Export image data to file, returns true on success'),
    'ExportImageToMemory': ('textures', 'Image loading functions', 'Export image to memory buffer'),
    'ExportImageAsCode': ('textures', 'Image loading functions', 'Export image as code file defining an array of bytes, returns true on success'),
    'GenImageColor': ('textures', 'Image generation functions', 'Generate image: plain color'),
    'GenImageGradientLinear': ('textures', 'Image generation functions', 'Generate image: linear gradient, direction in degrees [0..360], 0=Vertical gradient'),
    'GenImageGradientRadial': ('textures', 'Image generation functions', 'Generate image: radial gradient'),
    'GenImageGradientSquare': ('textures', 'Image generation functions', 'Generate image: square gradient'),
    'GenImageChecked': ('textures', 'Image generation functions', 'Generate image: checked'),
    'GenImageWhiteNoise': ('textures', 'Image generation functions', 'Generate image: white noise'),
    'GenImagePerlinNoise': ('textures', 'Image generation functions', 'Generate image: perlin noise'),
    'GenImageCellular': ('textures', 'Image generation functions', 'Generate image: cellular algorithm, bigger tileSize means bigger cells'),
    'GenImageText': ('textures', 'Image generation functions', 'Generate image: grayscale image from text data'),
    'ImageCopy': ('textures', 'Image manipulation functions', 'Create an image duplicate (useful for transformations)'),
    'ImageFromImage': ('textures', 'Image manipulation functions', 'Create an image from another image piece'),
    'ImageFromChannel': ('textures', 'Image manipulation functions', 'Create an image from a selected channel of another image (GRAYSCALE)'),
    'ImageText': ('textures', 'Image manipulation functions', 'Create an image from text (default font)'),
    'ImageTextEx': ('textures', 'Image manipulation functions', 'Create an image from text (custom sprite font)'),
    'ImageFormat': ('textures', 'Image manipulation functions', 'Convert image data to desired format'),
    'ImageToPOT': ('textures', 'Image manipulation functions', 'Convert image to POT (power-of-two)'),
    'ImageCrop': ('textures', 'Image manipulation functions', 'Crop an image to a defined rectangle'),
    'ImageAlphaCrop': ('textures', 'Image manipulation functions', 'Crop image depending on alpha value'),
    'ImageAlphaClear': ('textures', 'Image manipulation functions', 'Clear alpha channel to desired color'),
    'ImageAlphaMask': ('textures', 'Image manipulation functions', 'Apply alpha mask to image'),
    'ImageAlphaPremultiply': ('textures', 'Image manipulation functions', 'Premultiply alpha channel'),
    'ImageBlurGaussian': ('textures', 'Image manipulation functions', 'Apply Gaussian blur using a box blur approximation'),
    'ImageKernelConvolution': ('textures', 'Image manipulation functions', 'Apply custom square convolution kernel to image'),
    'ImageResize': ('textures', 'Image manipulation functions', 'Resize image (Bicubic scaling algorithm)'),
    'ImageResizeNN': ('textures', 'Image manipulation functions', 'Resize image (Nearest-Neighbor scaling algorithm)'),
    'ImageResizeCanvas': ('textures', 'Image manipulation functions', 'Resize canvas and fill with color'),
    'ImageMipmaps': ('textures', 'Image manipulation functions', 'Compute all mipmap levels for a provided image'),
    'ImageDither': ('textures', 'Image manipulation functions', 'Dither image data to 16bpp or lower (Floyd-Steinberg dithering)'),
    'ImageFlipVertical': ('textures', 'Image manipulation functions', 'Flip image vertically'),
    'ImageFlipHorizontal': ('textures', 'Image manipulation functions', 'Flip image horizontally'),
    'ImageRotate': ('textures', 'Image manipulation functions', 'Rotate image by input angle in degrees (-359 to 359)'),
    'ImageRotateCW': ('textures', 'Image manipulation functions', 'Rotate image clockwise 90deg'),
    'ImageRotateCCW': ('textures', 'Image manipulation functions', 'Rotate image counter-clockwise 90deg'),
    'ImageColorTint': ('textures', 'Image manipulation functions', 'Modify image color: tint'),
    'ImageColorInvert': ('textures', 'Image manipulation functions', 'Modify image color: invert'),
    'ImageColorGrayscale': ('textures', 'Image manipulation functions', 'Modify image color: grayscale'),
    'ImageColorContrast': ('textures', 'Image manipulation functions', 'Modify image color: contrast (-100 to 100)'),
    'ImageColorBrightness': ('textures', 'Image manipulation functions', 'Modify image color: brightness (-255 to 255)'),
    'ImageColorReplace': ('textures', 'Image manipulation functions', 'Modify image color: replace color'),
    'LoadImageColors': ('textures', 'Image manipulation functions', 'Load color data from image as a Color array (RGBA - 32bit)'),
    'LoadImagePalette': ('textures', 'Image manipulation functions', 'Load colors palette from image as a Color array (RGBA - 32bit)'),
    'UnloadImageColors': ('textures', 'Image manipulation functions', 'Unload color data loaded with LoadImageColors()'),
    'UnloadImagePalette': ('textures', 'Image manipulation functions', 'Unload colors palette loaded with LoadImagePalette()'),
    'GetImageAlphaBorder': ('textures', 'Image manipulation functions', 'Get image alpha border rectangle'),
    'GetImageColor': ('textures', 'Image manipulation functions', 'Get image pixel color at (x, y) position'),
    'ImageClearBackground': ('textures', 'Image drawing functions', 'Clear image background with given color'),
    'ImageDrawPixel': ('textures', 'Image drawing functions', 'Draw pixel within an image'),
    'ImageDrawPixelV': ('textures', 'Image drawing functions', 'Draw pixel within an image (Vector version)'),
    'ImageDrawLine': ('textures', 'Image drawing functions', 'Draw line within an image'),
    'ImageDrawLineV': ('textures', 'Image drawing functions', 'Draw line within an image (Vector version)'),
    'ImageDrawLineEx': ('textures', 'Image drawing functions', 'Draw a line defining thickness within an image'),
    'ImageDrawCircle': ('textures', 'Image drawing functions', 'Draw a filled circle within an image'),
    'ImageDrawCircleV': ('textures', 'Image drawing functions', 'Draw a filled circle within an image (Vector version)'),
    'ImageDrawCircleLines': ('textures', 'Image drawing functions', 'Draw circle outline within an image'),
    'ImageDrawCircleLinesV': ('textures', 'Image drawing functions', 'Draw circle outline within an image (Vector version)'),
    'ImageDrawRectangle': ('textures', 'Image drawing functions', 'Draw rectangle within an image'),
    'ImageDrawRectangleV': ('textures', 'Image drawing functions', 'Draw rectangle within an image (Vector version)'),
    'ImageDrawRectangleRec': ('textures', 'Image drawing functions', 'Draw rectangle within an image'),
    'ImageDrawRectangleLines': ('textures', 'Image drawing functions', 'Draw rectangle lines within an image'),
    'ImageDrawTriangle': ('textures', 'Image drawing functions', 'Draw triangle within an image'),
    'ImageDrawTriangleEx': ('textures', 'Image drawing functions', 'Draw triangle with interpolated colors within an image'),
    'ImageDrawTriangleLines': ('textures', 'Image drawing functions', 'Draw triangle outline within an image'),
    'ImageDrawTriangleFan': ('textures', 'Image drawing functions', 'Draw a triangle fan defined by points within an image (first vertex is the center)'),
    'ImageDrawTriangleStrip': ('textures', 'Image drawing functions', 'Draw a triangle strip defined by points within an image'),
    'ImageDraw': ('textures', 'Image drawing functions', 'Draw a source image within a destination image (tint applied to source)'),
    'ImageDrawText': ('textures', 'Image drawing functions', 'Draw text (using default font) within an image (destination)'),
    'ImageDrawTextEx': ('textures', 'Image drawing functions', 'Draw text (custom sprite font) within an image (destination)'),
    'LoadTexture': ('textures', 'Texture loading functions', 'Load texture from file into GPU memory (VRAM)'),
    'LoadTextureFromImage': ('textures', 'Texture loading functions', 'Load texture from image data'),
    'LoadTextureCubemap': ('textures', 'Texture loading functions', 'Load cubemap from image, multiple image cubemap layouts supported'),
    'LoadRenderTexture': ('textures', 'Texture loading functions', 'Load texture for rendering (framebuffer)'),
    'IsTextureValid': ('textures', 'Texture loading functions', 'Check if a texture is valid (loaded in GPU)'),
    'UnloadTexture': ('textures', 'Texture loading functions', 'Unload texture from GPU memory (VRAM)'),
    'IsRenderTextureValid': ('textures', 'Texture loading functions', 'Check if a render texture is valid (loaded in GPU)'),
    'UnloadRenderTexture': ('textures', 'Texture loading functions', 'Unload render texture from GPU memory (VRAM)'),
    'UpdateTexture': ('textures', 'Texture loading functions', 'Update GPU texture with new data'),
    'UpdateTextureRec': ('textures', 'Texture loading functions', 'Update GPU texture rectangle with new data'),
    'GenTextureMipmaps': ('textures', 'Texture configuration functions', 'Generate GPU mipmaps for a texture'),
    'SetTextureFilter': ('textures', 'Texture configuration functions', 'Set texture scaling filter mode'),
    'SetTextureWrap': ('textures', 'Texture configuration functions', 'Set texture wrapping mode'),
    'DrawTexture': ('textures', 'Texture drawing functions', 'Draw a Texture2D'),
    'DrawTextureV': ('textures', 'Texture drawing functions', 'Draw a Texture2D with position defined as Vector2'),
    'DrawTextureEx': ('textures', 'Texture drawing functions', 'Draw a Texture2D with extended parameters'),
    'DrawTextureRec': ('textures', 'Texture drawing functions', 'Draw a part of a texture defined by a rectangle'),
    'DrawTexturePro': ('textures', 'Texture drawing functions', "Draw a part of a texture defined by a rectangle with 'pro' parameters"),
    'DrawTextureNPatch': ('textures', 'Texture drawing functions', 'Draws a texture (or part of it) that stretches or shrinks nicely'),
    'ColorIsEqual': ('textures', 'Color/pixel related functions', 'Check if two colors are equal'),
    'Fade': ('textures', 'Color/pixel related functions', 'Get color with alpha applied, alpha goes from 0.0f to 1.0f'),
    'ColorToInt': ('textures', 'Color/pixel related functions', 'Get hexadecimal value for a Color (0xRRGGBBAA)'),
    'ColorNormalize': ('textures', 'Color/pixel related functions', 'Get Color normalized as float [0..1]'),
    'ColorFromNormalized': ('textures', 'Color/pixel related functions', 'Get Color from normalized values [0..1]'),
    'ColorToHSV': ('textures', 'Color/pixel related functions', 'Get HSV values for a Color, hue [0..360], saturation/value [0..1]'),
    'ColorFromHSV': ('textures', 'Color/pixel related functions', 'Get a Color from HSV values, hue [0..360], saturation/value [0..1]'),
    'ColorTint': ('textures', 'Color/pixel related functions', 'Get color multiplied with another color'),
    'ColorBrightness': ('textures', 'Color/pixel related functions', 'Get color with brightness correction, brightness factor goes from -1.0f to 1.0f'),
    'ColorContrast': ('textures', 'Color/pixel related functions', 'Get color with contrast correction, contrast values between -1.0f and 1.0f'),
    'ColorAlpha': ('textures', 'Color/pixel related functions', 'Get color with alpha applied, alpha goes from 0.0f to 1.0f'),
    'ColorAlphaBlend': ('textures', 'Color/pixel related functions', 'Get src alpha-blended into dst color with tint'),
    'ColorLerp': ('textures', 'Color/pixel related functions', 'Get color lerp interpolation between two colors, factor [0.0f..1.0f]'),
    'GetColor': ('textures', 'Color/pixel related functions', 'Get Color structure from hexadecimal value'),
    'GetPixelColor': ('textures', 'Color/pixel related functions', 'Get Color from a source pixel pointer of certain format'),
    'SetPixelColor': ('textures', 'Color/pixel related functions', 'Set color formatted into destination pixel pointer'),
    'GetPixelDataSize': ('textures', 'Color/pixel related functions', 'Get pixel data size in bytes for certain format'),
    'GetFontDefault': ('text', 'Font loading/unloading functions', 'Get the default Font'),
    'LoadFont': ('text', 'Font loading/unloading functions', 'Load font from file into GPU memory (VRAM)'),
    'LoadFontEx': ('text', 'Font loading/unloading functions', 'Load font from file with extended parameters, use NULL for codepoints and 0 for codepointCount to load the default character set, font size is provided in pixels height'),
    'LoadFontFromImage': ('text', 'Font loading/unloading functions', 'Load font from Image (XNA style)'),
    'LoadFontFromMemory': ('text', 'Font loading/unloading functions', "Load font from memory buffer, fileType refers to extension: i.e. '.ttf'"),
    'IsFontValid': ('text', 'Font loading/unloading functions', 'Check if a font is valid (font data loaded, WARNING: GPU texture not checked)'),
    'LoadFontData': ('text', 'Font loading/unloading functions', 'Load font data for further use'),
    'GenImageFontAtlas': ('text', 'Font loading/unloading functions', 'Generate image font atlas using chars info'),
    'UnloadFontData': ('text', 'Font loading/unloading functions', 'Unload font chars info data (RAM)'),
    'UnloadFont': ('text', 'Font loading/unloading functions', 'Unload font from GPU memory (VRAM)'),
    'ExportFontAsCode': ('text', 'Font loading/unloading functions', 'Export font as code file, returns true on success'),
    'DrawFPS': ('text', 'Text drawing functions', 'Draw current FPS'),
    'DrawText': ('text', 'Text drawing functions', 'Draw text (using default font)'),
    'DrawTextEx': ('text', 'Text drawing functions', 'Draw text using font and additional parameters'),
    'DrawTextPro': ('text', 'Text drawing functions', 'Draw text using Font and pro parameters (rotation)'),
    'DrawTextCodepoint': ('text', 'Text drawing functions', 'Draw one character (codepoint)'),
    'DrawTextCodepoints': ('text', 'Text drawing functions', 'Draw multiple character (codepoint)'),
    'SetTextLineSpacing': ('text', 'Text font info functions', 'Set vertical line spacing when drawing with line-breaks'),
    'MeasureText': ('text', 'Text font info functions', 'Measure string width for default font'),
    'MeasureTextEx': ('text', 'Text font info functions', 'Measure string size for Font'),
    'GetGlyphIndex': ('text', 'Text font info functions', "Get glyph index position in font for a codepoint (unicode character), fallback to '?' if not found"),
    'GetGlyphInfo': ('text', 'Text font info functions', "Get glyph font info data for a codepoint (unicode character), fallback to '?' if not found"),
    'GetGlyphAtlasRec': ('text', 'Text font info functions', "Get glyph rectangle in font atlas for a codepoint (unicode character), fallback to '?' if not found"),
    'LoadUTF8': ('text', 'Text codepoints management functions (unicode characters)', 'Load UTF-8 text encoded from codepoints array'),
    'UnloadUTF8': ('text', 'Text codepoints management functions (unicode characters)', 'Unload UTF-8 text encoded from codepoints array'),
    'LoadCodepoints': ('text', 'Text codepoints management functions (unicode characters)', 'Load all codepoints from a UTF-8 text string, codepoints count returned by parameter'),
    'UnloadCodepoints': ('text', 'Text codepoints management functions (unicode characters)', 'Unload codepoints data from memory'),
    'GetCodepointCount': ('text', 'Text codepoints management functions (unicode characters)', 'Get total number of codepoints in a UTF-8 encoded string'),
    'GetCodepoint': ('text', 'Text codepoints management functions (unicode characters)', "Get next codepoint in a UTF-8 encoded string, 0x3f('?') is returned on failure"),
    'GetCodepointNext': ('text', 'Text codepoints management functions (unicode characters)', "Get next codepoint in a UTF-8 encoded string, 0x3f('?') is returned on failure"),
    'GetCodepointPrevious': ('text', 'Text codepoints management functions (unicode characters)', "Get previous codepoint in a UTF-8 encoded string, 0x3f('?') is returned on failure"),
    'CodepointToUTF8': ('text', 'Text codepoints management functions (unicode characters)', 'Encode one codepoint into UTF-8 byte array (array length returned as parameter)'),
    'TextCopy': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Copy one string to another, returns bytes copied'),
    'TextIsEqual': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Check if two text string are equal'),
    'TextLength': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', "Get text length, checks for '\\0' ending"),
    'TextFormat': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Text formatting with variables (sprintf() style)'),
    'TextSubtext': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Get a piece of a text string'),
    'TextReplace': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Replace text string (WARNING: memory must be freed!)'),
    'TextInsert': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Insert text in a position (WARNING: memory must be freed!)'),
    'TextJoin': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Join text strings with delimiter'),
    'TextSplit': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Split text into multiple strings'),
    'TextAppend': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Append text at specific position and move cursor!'),
    'TextFindIndex': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Find first text occurrence within a string'),
    'TextToUpper': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Get upper case version of provided string'),
    'TextToLower': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Get lower case version of provided string'),
    'TextToPascal': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Get Pascal case notation version of provided string'),
    'TextToSnake': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Get Snake case notation version of provided string'),
    'TextToCamel': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Get Camel case notation version of provided string'),
    'TextToInteger': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Get integer value from text (negative values not supported)'),
    'TextToFloat': ('text', 'Text strings management functions (no UTF-8 strings, only byte chars)', 'Get float value from text (negative values not supported)'),
    'DrawLine3D': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a line in 3D world space'),
    'DrawPoint3D': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a point in 3D space, actually a small line'),
    'DrawCircle3D': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a circle in 3D world space'),
    'DrawTriangle3D': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a color-filled triangle (vertex in counter-clockwise order!)'),
    'DrawTriangleStrip3D': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a triangle strip defined by points'),
    'DrawCube': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw cube'),
    'DrawCubeV': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw cube (Vector version)'),
    'DrawCubeWires': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw cube wires'),
    'DrawCubeWiresV': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw cube wires (Vector version)'),
    'DrawSphere': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw sphere'),
    'DrawSphereEx': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw sphere with extended parameters'),
    'DrawSphereWires': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw sphere wires'),
    'DrawCylinder': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a cylinder/cone'),
    'DrawCylinderEx': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a cylinder with base at startPos and top at endPos'),
    'DrawCylinderWires': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a cylinder/cone wires'),
    'DrawCylinderWiresEx': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a cylinder wires with base at startPos and top at endPos'),
    'DrawCapsule': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a capsule with the center of its sphere caps at startPos and endPos'),
    'DrawCapsuleWires': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw capsule wireframe with the center of its sphere caps at startPos and endPos'),
    'DrawPlane': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a plane XZ'),
    'DrawRay': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a ray line'),
    'DrawGrid': ('models', 'Basic geometric 3D shapes drawing functions', 'Draw a grid (centered at (0, 0, 0))'),
    'LoadModel': ('models', 'Model management functions', 'Load model from files (meshes and materials)'),
    'LoadModelFromMesh': ('models', 'Model management functions', 'Load model from generated mesh (default material)'),
    'IsModelValid': ('models', 'Model management functions', 'Check if a model is valid (loaded in GPU, VAO/VBOs)'),
    'UnloadModel': ('models', 'Model management functions', 'Unload model (including meshes) from memory (RAM and/or VRAM)'),
    'GetModelBoundingBox': ('models', 'Model management functions', 'Compute model bounding box limits (considers all meshes)'),
    'DrawModel': ('models', 'Model drawing functions', 'Draw a model (with texture if set)'),
    'DrawModelEx': ('models', 'Model drawing functions', 'Draw a model with extended parameters'),
    'DrawModelWires': ('models', 'Model drawing functions', 'Draw a model wires (with texture if set)'),
    'DrawModelWiresEx': ('models', 'Model drawing functions', 'Draw a model wires (with texture if set) with extended parameters'),
    'DrawModelPoints': ('models', 'Model drawing functions', 'Draw a model as points'),
    'DrawModelPointsEx': ('models', 'Model drawing functions', 'Draw a model as points with extended parameters'),
    'DrawBoundingBox': ('models', 'Model drawing functions', 'Draw bounding box (wires)'),
    'DrawBillboard': ('models', 'Model drawing functions', 'Draw a billboard texture'),
    'DrawBillboardRec': ('models', 'Model drawing functions', 'Draw a billboard texture defined by source'),
    'DrawBillboardPro': ('models', 'Model drawing functions', 'Draw a billboard texture defined by source and rotation'),
    'UploadMesh': ('models', 'Mesh management functions', 'Upload mesh vertex data in GPU and provide VAO/VBO ids'),
    'UpdateMeshBuffer': ('models', 'Mesh management functions', 'Update mesh vertex data in GPU for a specific buffer index'),
    'UnloadMesh': ('models', 'Mesh management functions', 'Unload mesh data from CPU and GPU'),
    'DrawMesh': ('models', 'Mesh management functions', 'Draw a 3d mesh with material and transform'),
    'DrawMeshInstanced': ('models', 'Mesh management functions', 'Draw multiple mesh instances with material and different transforms'),
    'GetMeshBoundingBox': ('models', 'Mesh management functions', 'Compute mesh bounding box limits'),
    'GenMeshTangents': ('models', 'Mesh management functions', 'Compute mesh tangents'),
    'ExportMesh': ('models', 'Mesh management functions', 'Export mesh data to file, returns true on success'),
    'ExportMeshAsCode': ('models', 'Mesh management functions', 'Export mesh as code file (.h) defining multiple arrays of vertex attributes'),
    'GenMeshPoly': ('models', 'Mesh generation functions', 'Generate polygonal mesh'),
    'GenMeshPlane': ('models', 'Mesh generation functions', 'Generate plane mesh (with subdivisions)'),
    'GenMeshCube': ('models', 'Mesh generation functions', 'Generate cuboid mesh'),
    'GenMeshSphere': ('models', 'Mesh generation functions', 'Generate sphere mesh (standard sphere)'),
    'GenMeshHemiSphere': ('models', 'Mesh generation functions', 'Generate half-sphere mesh (no bottom cap)'),
    'GenMeshCylinder': ('models', 'Mesh generation functions', 'Generate cylinder mesh'),
    'GenMeshCone': ('models', 'Mesh generation functions', 'Generate cone/pyramid mesh'),
    'GenMeshTorus': ('models', 'Mesh generation functions', 'Generate torus mesh'),
    'GenMeshKnot': ('models', 'Mesh generation functions', 'Generate trefoil knot mesh'),
    'GenMeshHeightmap': ('models', 'Mesh generation functions', 'Generate heightmap mesh from image data'),
    'GenMeshCubicmap': ('models', 'Mesh generation functions', 'Generate cubes-based map mesh from image data'),
    'LoadMaterials': ('models', 'Material loading/unloading functions', 'Load materials from model file'),
    'LoadMaterialDefault': ('models', 'Material loading/unloading functions', 'Load default material (Supports: DIFFUSE, SPECULAR, NORMAL maps)'),
    'IsMaterialValid': ('models', 'Material loading/unloading functions', 'Check if a material is valid (shader assigned, map textures loaded in GPU)'),
    'UnloadMaterial': ('models', 'Material loading/unloading functions', 'Unload material from GPU memory (VRAM)'),
    'SetMaterialTexture': ('models', 'Material loading/unloading functions', 'Set texture for a material map type (MATERIAL_MAP_DIFFUSE, MATERIAL_MAP_SPECULAR...)'),
    'SetModelMeshMaterial': ('models', 'Material loading/unloading functions', 'Set material for a mesh'),
    'LoadModelAnimations': ('models', 'Model animations loading/unloading functions', 'Load model animations from file'),
    'UpdateModelAnimation': ('models', 'Model animations loading/unloading functions', 'Update model animation pose (CPU)'),
    'UpdateModelAnimationBones': ('models', 'Model animations loading/unloading functions', 'Update model animation mesh bone matrices (GPU skinning)'),
    'UnloadModelAnimation': ('models', 'Model animations loading/unloading functions', 'Unload animation data'),
    'UnloadModelAnimations': ('models', 'Model animations loading/unloading functions', 'Unload animation array data'),
    'IsModelAnimationValid': ('models', 'Model animations loading/unloading functions', 'Check model animation skeleton match'),
    'CheckCollisionSpheres': ('models', 'Collision detection functions', 'Check collision between two spheres'),
    'CheckCollisionBoxes': ('models', 'Collision detection functions', 'Check collision between two bounding boxes'),
    'CheckCollisionBoxSphere': ('models', 'Collision detection functions', 'Check collision between box and sphere'),
    'GetRayCollisionSphere': ('models', 'Collision detection functions', 'Get collision info between ray and sphere'),
    'GetRayCollisionBox': ('models', 'Collision detection functions', 'Get collision info between ray and box'),
    'GetRayCollisionMesh': ('models', 'Collision detection functions', 'Get collision info between ray and mesh'),
    'GetRayCollisionTriangle': ('models', 'Collision detection functions', 'Get collision info between ray and triangle'),
    'GetRayCollisionQuad': ('models', 'Collision detection functions', 'Get collision info between ray and quad'),
    'InitAudioDevice': ('audio', 'Audio device management functions', 'Initialize audio device and context'),
    'CloseAudioDevice': ('audio', 'Audio device management functions', 'Close the audio device and context'),
    'IsAudioDeviceReady': ('audio', 'Audio device management functions', 'Check if audio device has been initialized successfully'),
    'SetMasterVolume': ('audio', 'Audio device management functions', 'Set master volume (listener)'),
    'GetMasterVolume': ('audio', 'Audio device management functions', 'Get master volume (listener)'),
    'LoadWave': ('audio', 'Wave/Sound loading/unloading functions', 'Load wave data from file'),
    'LoadWaveFromMemory': ('audio', 'Wave/Sound loading/unloading functions', "Load wave from memory buffer, fileType refers to extension: i.e. '.wav'"),
    'IsWaveValid': ('audio', 'Wave/Sound loading/unloading functions', 'Checks if wave data is valid (data loaded and parameters)'),
    'LoadSound': ('audio', 'Wave/Sound loading/unloading functions', 'Load sound from file'),
    'LoadSoundFromWave': ('audio', 'Wave/Sound loading/unloading functions', 'Load sound from wave data'),
    'LoadSoundAlias': ('audio', 'Wave/Sound loading/unloading functions', 'Create a new sound that shares the same sample data as the source sound, does not own the sound data'),
    'IsSoundValid': ('audio', 'Wave/Sound loading/unloading functions', 'Checks if a sound is valid (data loaded and buffers initialized)'),
    'UpdateSound': ('audio', 'Wave/Sound loading/unloading functions', 'Update sound buffer with new data'),
    'UnloadWave': ('audio', 'Wave/Sound loading/unloading functions', 'Unload wave data'),
    'UnloadSound': ('audio', 'Wave/Sound loading/unloading functions', 'Unload sound'),
    'UnloadSoundAlias': ('audio', 'Wave/Sound loading/unloading functions', 'Unload a sound alias (does not deallocate sample data)'),
    'ExportWave': ('audio', 'Wave/Sound loading/unloading functions', 'Export wave data to file, returns true on success'),
    'ExportWaveAsCode': ('audio', 'Wave/Sound loading/unloading functions', 'Export wave sample data to code (.h), returns true on success'),
    'PlaySound': ('audio', 'Wave/Sound management functions', 'Play a sound'),
    'StopSound': ('audio', 'Wave/Sound management functions', 'Stop playing a sound'),
    'PauseSound': ('audio', 'Wave/Sound management functions', 'Pause a sound'),
    'ResumeSound': ('audio', 'Wave/Sound management functions', 'Resume a paused sound'),
    'IsSoundPlaying': ('audio', 'Wave/Sound management functions', 'Check if a sound is currently playing'),
    'SetSoundVolume': ('audio', 'Wave/Sound management functions', 'Set volume for a sound (1.0 is max level)'),
    'SetSoundPitch': ('audio', 'Wave/Sound management functions', 'Set pitch for a sound (1.0 is base level)'),
    'SetSoundPan': ('audio', 'Wave/Sound management functions', 'Set pan for a sound (0.5 is center)'),
    'WaveCopy': ('audio', 'Wave/Sound management functions', 'Copy a wave to a new wave'),
    'WaveCrop': ('audio', 'Wave/Sound management functions', 'Crop a wave to defined frames range'),
    'WaveFormat': ('audio', 'Wave/Sound management functions', 'Convert wave data to desired format'),
    'LoadWaveSamples': ('audio', 'Wave/Sound management functions', 'Load samples data from wave as a 32bit float data array'),
    'UnloadWaveSamples': ('audio', 'Wave/Sound management functions', 'Unload samples data loaded with LoadWaveSamples()'),
    'LoadMusicStream': ('audio', 'Music management functions', 'Load music stream from file'),
    'LoadMusicStreamFromMemory': ('audio', 'Music management functions', 'Load music stream from data'),
    'IsMusicValid': ('audio', 'Music management functions', 'Checks if a music stream is valid (context and buffers initialized)'),
    'UnloadMusicStream': ('audio', 'Music management functions', 'Unload music stream'),
    'PlayMusicStream': ('audio', 'Music management functions', 'Start music playing'),
    'IsMusicStreamPlaying': ('audio', 'Music management functions', 'Check if music is playing'),
    'UpdateMusicStream': ('audio', 'Music management functions', 'Updates buffers for music streaming'),
    'StopMusicStream': ('audio', 'Music management functions', 'Stop music playing'),
    'PauseMusicStream': ('audio', 'Music management functions', 'Pause music playing'),
    'ResumeMusicStream': ('audio', 'Music management functions', 'Resume playing paused music'),
    'SeekMusicStream': ('audio', 'Music management functions', 'Seek music to a position (in seconds)'),
    'SetMusicVolume': ('audio', 'Music management functions', 'Set volume for music (1.0 is max level)'),
    'SetMusicPitch': ('audio', 'Music management functions', 'Set pitch for a music (1.0 is base level)'),
    'SetMusicPan': ('audio', 'Music management functions', 'Set pan for a music (0.5 is center)'),
    'GetMusicTimeLength': ('audio', 'Music management functions', 'Get music time length (in seconds)'),
    'GetMusicTimePlayed': ('audio', 'Music management functions', 'Get current music time played (in seconds)'),
    'LoadAudioStream': ('audio', 'AudioStream management functions', 'Load audio stream (to stream raw audio pcm data)'),
    'IsAudioStreamValid': ('audio', 'AudioStream management functions', 'Checks if an audio stream is valid (buffers initialized)'),
    'UnloadAudioStream': ('audio', 'AudioStream management functions', 'Unload audio stream and free memory'),
    'UpdateAudioStream': ('audio', 'AudioStream management functions', 'Update audio stream buffers with data'),
    'IsAudioStreamProcessed': ('audio', 'AudioStream management functions', 'Check if any audio stream buffers requires refill'),
    'PlayAudioStream': ('audio', 'AudioStream management functions', 'Play audio stream'),
    'PauseAudioStream': ('audio', 'AudioStream management functions', 'Pause audio stream'),
    'ResumeAudioStream': ('audio', 'AudioStream management functions', 'Resume audio stream'),
    'IsAudioStreamPlaying': ('audio', 'AudioStream management functions', 'Check if audio stream is playing'),
    'StopAudioStream': ('audio', 'AudioStream management functions', 'Stop audio stream'),
    'SetAudioStreamVolume': ('audio', 'AudioStream management functions', 'Set volume for audio stream (1.0 is max level)'),
    'SetAudioStreamPitch': ('audio', 'AudioStream management functions', 'Set pitch for audio stream (1.0 is base level)'),
    'SetAudioStreamPan': ('audio', 'AudioStream management functions', 'Set pan for audio stream (0.5 is centered)'),
    'SetAudioStreamBufferSizeDefault': ('audio', 'AudioStream management functions', 'Default size for new audio streams'),
    'SetAudioStreamCallback': ('audio', 'AudioStream management functions', 'Audio thread callback to request new data'),
    'AttachAudioStreamProcessor': ('audio', 'AudioStream management functions', "Attach audio stream processor to stream, receives the samples as 'float'"),
    'DetachAudioStreamProcessor': ('audio', 'AudioStream management functions', 'Detach audio stream processor from stream'),
    'AttachAudioMixedProcessor': ('audio', 'AudioStream management functions', "Attach audio stream processor to the entire audio pipeline, receives the samples as 'float'"),
    'DetachAudioMixedProcessor': ('audio', 'AudioStream management functions', 'Detach audio stream processor from the entire audio pipeline'),
    'rlMatrixMode': ('rlgl', 'Matrix operations', 'Choose the current matrix to be transformed'),
    'rlPushMatrix': ('rlgl', 'Matrix operations', 'Push the current matrix to stack'),
    'rlPopMatrix': ('rlgl', 'Matrix operations', 'Pop latest inserted matrix from stack'),
    'rlLoadIdentity': ('rlgl', 'Matrix operations', 'Reset current matrix to identity matrix'),
    'rlTranslatef': ('rlgl', 'Matrix operations', 'Multiply the current matrix by a translation matrix'),
    'rlRotatef': ('rlgl', 'Matrix operations', 'Multiply the current matrix by a rotation matrix'),
    'rlScalef': ('rlgl', 'Matrix operations', 'Multiply the current matrix by a scaling matrix'),
    'rlMultMatrixf': ('rlgl', 'Matrix operations', 'Multiply the current matrix by another matrix'),
    'rlFrustum': ('rlgl', 'Matrix operations', ''),
    'rlOrtho': ('rlgl', 'Matrix operations', ''),
    'rlViewport': ('rlgl', 'Matrix operations', 'Set the viewport area'),
    'rlSetClipPlanes': ('rlgl', 'Matrix operations', 'Set clip planes distances'),
    'rlGetCullDistanceNear': ('rlgl', 'Matrix operations', 'Get cull plane distance near'),
    'rlGetCullDistanceFar': ('rlgl', 'Matrix operations', 'Get cull plane distance far'),
    'rlBegin': ('rlgl', 'Vertex level operations', 'Initialize drawing mode (how to organize vertex)'),
    'rlEnd': ('rlgl', 'Vertex level operations', 'Finish vertex providing'),
    'rlVertex2i': ('rlgl', 'Vertex level operations', 'Define one vertex (position) - 2 int'),
    'rlVertex2f': ('rlgl', 'Vertex level operations', 'Define one vertex (position) - 2 float'),
    'rlVertex3f': ('rlgl', 'Vertex level operations', 'Define one vertex (position) - 3 float'),
    'rlTexCoord2f': ('rlgl', 'Vertex level operations', 'Define one vertex (texture coordinate) - 2 float'),
    'rlNormal3f': ('rlgl', 'Vertex level operations', 'Define one vertex (normal) - 3 float'),
    'rlColor4ub': ('rlgl', 'Vertex level operations', 'Define one vertex (color) - 4 byte'),
    'rlColor3f': ('rlgl', 'Vertex level operations', 'Define one vertex (color) - 3 float'),
    'rlColor4f': ('rlgl', 'Vertex level operations', 'Define one vertex (color) - 4 float'),
    'rlEnableVertexArray': ('rlgl', 'Vertex buffers state', 'Enable vertex array (VAO, if supported)'),
    'rlDisableVertexArray': ('rlgl', 'Vertex buffers state', 'Disable vertex array (VAO, if supported)'),
    'rlEnableVertexBuffer': ('rlgl', 'Vertex buffers state', 'Enable vertex buffer (VBO)'),
    'rlDisableVertexBuffer': ('rlgl', 'Vertex buffers state', 'Disable vertex buffer (VBO)'),
    'rlEnableVertexBufferElement': ('rlgl', 'Vertex buffers state', 'Enable vertex buffer element (VBO element)'),
    'rlDisableVertexBufferElement': ('rlgl', 'Vertex buffers state', 'Disable vertex buffer element (VBO element)'),
    'rlEnableVertexAttribute': ('rlgl', 'Vertex buffers state', 'Enable vertex attribute index'),
    'rlDisableVertexAttribute': ('rlgl', 'Vertex buffers state', 'Disable vertex attribute index'),
    'rlEnableStatePointer': ('rlgl', 'Vertex buffers state', 'Enable attribute state pointer'),
    'rlDisableStatePointer': ('rlgl', 'Vertex buffers state', 'Disable attribute state pointer'),
    'rlActiveTextureSlot': ('rlgl', 'Textures state', 'Select and active a texture slot'),
    'rlEnableTexture': ('rlgl', 'Textures state', 'Enable texture'),
    'rlDisableTexture': ('rlgl', 'Textures state', 'Disable texture'),
    'rlEnableTextureCubemap': ('rlgl', 'Textures state', 'Enable texture cubemap'),
    'rlDisableTextureCubemap': ('rlgl', 'Textures state', 'Disable texture cubemap'),
    'rlTextureParameters': ('rlgl', 'Textures state', 'Set texture parameters (filter, wrap)'),
    'rlCubemapParameters': ('rlgl', 'Textures state', 'Set cubemap parameters (filter, wrap)'),
    'rlEnableShader': ('rlgl', 'Shader state', 'Enable shader program'),
    'rlDisableShader': ('rlgl', 'Shader state', 'Disable shader program'),
    'rlEnableFramebuffer': ('rlgl', 'Framebuffer state', 'Enable render texture (fbo)'),
    'rlDisableFramebuffer': ('rlgl', 'Framebuffer state', 'Disable render texture (fbo), return to default framebuffer'),
    'rlGetActiveFramebuffer': ('rlgl', 'Framebuffer state', 'Get the currently active render texture (fbo), 0 for default framebuffer'),
    'rlActiveDrawBuffers': ('rlgl', 'Framebuffer state', 'Activate multiple draw color buffers'),
    'rlBlitFramebuffer': ('rlgl', 'Framebuffer state', 'Blit active framebuffer to main framebuffer'),
    'rlBindFramebuffer': ('rlgl', 'Framebuffer state', 'Bind framebuffer (FBO)'),
    'rlEnableColorBlend': ('rlgl', 'General render state', 'Enable color blending'),
    'rlDisableColorBlend': ('rlgl', 'General render state', 'Disable color blending'),
    'rlEnableDepthTest': ('rlgl', 'General render state', 'Enable depth test'),
    'rlDisableDepthTest': ('rlgl', 'General render state', 'Disable depth test'),
    'rlEnableDepthMask': ('rlgl', 'General render state', 'Enable depth write'),
    'rlDisableDepthMask': ('rlgl', 'General render state', 'Disable depth write'),
    'rlEnableBackfaceCulling': ('rlgl', 'General render state', 'Enable backface culling'),
    'rlDisableBackfaceCulling': ('rlgl', 'General render state', 'Disable backface culling'),
    'rlColorMask': ('rlgl', 'General render state', 'Color mask control'),
    'rlSetCullFace': ('rlgl', 'General render state', 'Set face culling mode'),
    'rlEnableScissorTest': ('rlgl', 'General render state', 'Enable scissor test'),
    'rlDisableScissorTest': ('rlgl', 'General render state', 'Disable scissor test'),
    'rlScissor': ('rlgl', 'General render state', 'Scissor test'),
    'rlEnableWireMode': ('rlgl', 'General render state', 'Enable wire mode'),
    'rlEnablePointMode': ('rlgl', 'General render state', 'Enable point mode'),
    'rlDisableWireMode': ('rlgl', 'General render state', 'Disable wire (and point) mode'),
    'rlSetLineWidth': ('rlgl', 'General render state', 'Set the line drawing width'),
    'rlGetLineWidth': ('rlgl', 'General render state', 'Get the line drawing width'),
    'rlEnableSmoothLines': ('rlgl', 'General render state', 'Enable line aliasing'),
    'rlDisableSmoothLines': ('rlgl', 'General render state', 'Disable line aliasing'),
    'rlEnableStereoRender': ('rlgl', 'General render state', 'Enable stereo rendering'),
    'rlDisableStereoRender': ('rlgl', 'General render state', 'Disable stereo rendering'),
    'rlIsStereoRenderEnabled': ('rlgl', 'General render state', 'Check if stereo render is enabled'),
    'rlClearColor': ('rlgl', 'General render state', 'Clear color buffer with color'),
    'rlClearScreenBuffers': ('rlgl', 'General render state', 'Clear used screen buffers (color and depth)'),
    'rlCheckErrors': ('rlgl', 'General render state', 'Check and log OpenGL error codes'),
    'rlSetBlendMode': ('rlgl', 'General render state', 'Set blending mode'),
    'rlSetBlendFactors': ('rlgl', 'General render state', 'Set blending mode factor and equation (using OpenGL factors)'),
    'rlSetBlendFactorsSeparate': ('rlgl', 'General render state', 'Set blending mode factors and equations separately (using OpenGL factors)'),
    'rlglInit': ('rlgl', 'rlgl functionality', 'Initialize rlgl (buffers, shaders, textures, states)'),
    'rlglClose': ('rlgl', 'rlgl functionality', 'De-initialize rlgl (buffers, shaders, textures)'),
    'rlLoadExtensions': ('rlgl', 'rlgl functionality', 'Load OpenGL extensions (loader function required)'),
    'rlGetVersion': ('rlgl', 'rlgl functionality', 'Get current OpenGL version'),
    'rlSetFramebufferWidth': ('rlgl', 'rlgl functionality', 'Set current framebuffer width'),
    'rlGetFramebufferWidth': ('rlgl', 'rlgl functionality', 'Get default framebuffer width'),
    'rlSetFramebufferHeight': ('rlgl', 'rlgl functionality', 'Set current framebuffer height'),
    'rlGetFramebufferHeight': ('rlgl', 'rlgl functionality', 'Get default framebuffer height'),
    'rlGetTextureIdDefault': ('rlgl', 'rlgl functionality', 'Get default texture id'),
    'rlGetShaderIdDefault': ('rlgl', 'rlgl functionality', 'Get default shader id'),
    'rlGetShaderLocsDefault': ('rlgl', 'rlgl functionality', 'Get default shader locations'),
    'rlLoadRenderBatch': ('rlgl', 'Render batch management', 'Load a render batch system'),
    'rlUnloadRenderBatch': ('rlgl', 'Render batch management', 'Unload render batch system'),
    'rlDrawRenderBatch': ('rlgl', 'Render batch management', 'Draw render batch data (Update->Draw->Reset)'),
    'rlSetRenderBatchActive': ('rlgl', 'Render batch management', 'Set the active render batch for rlgl (NULL for default internal)'),
    'rlDrawRenderBatchActive': ('rlgl', 'Render batch management', 'Update and draw internal render batch'),
    'rlCheckRenderBatchLimit': ('rlgl', 'Render batch management', 'Check internal buffer overflow for a given number of vertex'),
    'rlSetTexture': ('rlgl', 'Render batch management', 'Set current texture for render batch and check buffers limits'),
    'rlLoadVertexArray': ('rlgl', 'Vertex buffers management', 'Load vertex array (vao) if supported'),
    'rlLoadVertexBuffer': ('rlgl', 'Vertex buffers management', 'Load a vertex buffer object'),
    'rlLoadVertexBufferElement': ('rlgl', 'Vertex buffers management', 'Load vertex buffer elements object'),
    'rlUpdateVertexBuffer': ('rlgl', 'Vertex buffers management', 'Update vertex buffer object data on GPU buffer'),
    'rlUpdateVertexBufferElements': ('rlgl', 'Vertex buffers management', 'Update vertex buffer elements data on GPU buffer'),
    'rlUnloadVertexArray': ('rlgl', 'Vertex buffers management', 'Unload vertex array (vao)'),
    'rlUnloadVertexBuffer': ('rlgl', 'Vertex buffers management', 'Unload vertex buffer object'),
    'rlSetVertexAttribute': ('rlgl', 'Vertex buffers management', 'Set vertex attribute data configuration'),
    'rlSetVertexAttributeDivisor': ('rlgl', 'Vertex buffers management', 'Set vertex attribute data divisor'),
    'rlSetVertexAttributeDefault': ('rlgl', 'Vertex buffers management', 'Set vertex attribute default value, when attribute to provided'),
    'rlDrawVertexArray': ('rlgl', 'Vertex buffers management', 'Draw vertex array (currently active vao)'),
    'rlDrawVertexArrayElements': ('rlgl', 'Vertex buffers management', 'Draw vertex array elements'),
    'rlDrawVertexArrayInstanced': ('rlgl', 'Vertex buffers management', 'Draw vertex array (currently active vao) with instancing'),
    'rlDrawVertexArrayElementsInstanced': ('rlgl', 'Vertex buffers management', 'Draw vertex array elements with instancing'),
    'rlLoadTexture': ('rlgl', 'Textures management', 'Load texture data'),
    'rlLoadTextureDepth': ('rlgl', 'Textures management', 'Load depth texture/renderbuffer (to be attached to fbo)'),
    'rlLoadTextureCubemap': ('rlgl', 'Textures management', 'Load texture cubemap data'),
    'rlUpdateTexture': ('rlgl', 'Textures management', 'Update texture with new data on GPU'),
    'rlGetGlTextureFormats': ('rlgl', 'Textures management', 'Get OpenGL internal formats'),
    'rlGetPixelFormatName': ('rlgl', 'Textures management', 'Get name string for pixel format'),
    'rlUnloadTexture': ('rlgl', 'Textures management', 'Unload texture from GPU memory'),
    'rlGenTextureMipmaps': ('rlgl', 'Textures management', 'Generate mipmap data for selected texture'),
    'rlReadTexturePixels': ('rlgl', 'Textures management', 'Read texture pixel data'),
    'rlReadScreenPixels': ('rlgl', 'Textures management', 'Read screen pixel data (color buffer)'),
    'rlLoadFramebuffer': ('rlgl', 'Textures management', 'Load an empty framebuffer'),
    'rlFramebufferAttach': ('rlgl', 'Textures management', 'Attach texture/renderbuffer to a framebuffer'),
    'rlFramebufferComplete': ('rlgl', 'Textures management', 'Verify framebuffer is complete'),
    'rlUnloadFramebuffer': ('rlgl', 'Textures management', 'Delete framebuffer from GPU'),
    'rlLoadShaderCode': ('rlgl', 'Shaders management', 'Load shader from code strings'),
    'rlCompileShader': ('rlgl', 'Shaders management', 'Compile custom shader and return shader id (type: RL_VERTEX_SHADER, RL_FRAGMENT_SHADER, RL_COMPUTE_SHADER)'),
    'rlLoadShaderProgram': ('rlgl', 'Shaders management', 'Load custom shader program'),
    'rlUnloadShaderProgram': ('rlgl', 'Shaders management', 'Unload shader program'),
    'rlGetLocationUniform': ('rlgl', 'Shaders management', 'Get shader location uniform'),
    'rlGetLocationAttrib': ('rlgl', 'Shaders management', 'Get shader location attribute'),
    'rlSetUniform': ('rlgl', 'Shaders management', 'Set shader value uniform'),
    'rlSetUniformMatrix': ('rlgl', 'Shaders management', 'Set shader value matrix'),
    'rlSetUniformMatrices': ('rlgl', 'Shaders management', 'Set shader value matrices'),
    'rlSetUniformSampler': ('rlgl', 'Shaders management', 'Set shader value sampler'),
    'rlSetShader': ('rlgl', 'Shaders management', 'Set shader currently active (id and locations)'),
    'rlLoadComputeShaderProgram': ('rlgl', 'Compute shader management', 'Load compute shader program'),
    'rlComputeShaderDispatch': ('rlgl', 'Compute shader management', 'Dispatch compute shader (equivalent to *draw* for graphics pipeline)'),
    'rlLoadShaderBuffer': ('rlgl', 'Compute shader management', 'Load shader storage buffer object (SSBO)'),
    'rlUnloadShaderBuffer': ('rlgl', 'Compute shader management', 'Unload shader storage buffer object (SSBO)'),
    'rlUpdateShaderBuffer': ('rlgl', 'Compute shader management', 'Update SSBO buffer data'),
    'rlBindShaderBuffer': ('rlgl', 'Compute shader management', 'Bind SSBO buffer'),
    'rlReadShaderBuffer': ('rlgl', 'Compute shader management', 'Read SSBO buffer data (GPU->CPU)'),
    'rlCopyShaderBuffer': ('rlgl', 'Compute shader management', 'Copy SSBO data between buffers'),
    'rlGetShaderBufferSize': ('rlgl', 'Compute shader management', 'Get SSBO buffer size'),
    'rlBindImageTexture': ('rlgl', 'Buffer management', 'Bind image texture'),
    'rlGetMatrixModelview': ('rlgl', 'Matrix state management', 'Get internal modelview matrix'),
    'rlGetMatrixProjection': ('rlgl', 'Matrix state management', 'Get internal projection matrix'),
    'rlGetMatrixTransform': ('rlgl', 'Matrix state management', 'Get internal accumulated transform matrix'),
    'rlGetMatrixProjectionStereo': ('rlgl', 'Matrix state management', 'Get internal projection matrix for stereo render (selected eye)'),
    'rlGetMatrixViewOffsetStereo': ('rlgl', 'Matrix state management', 'Get internal view offset matrix for stereo render (selected eye)'),
    'rlSetMatrixProjection': ('rlgl', 'Matrix state management', 'Set a custom projection matrix (replaces internal projection matrix)'),
    'rlSetMatrixModelview': ('rlgl', 'Matrix state management', 'Set a custom modelview matrix (replaces internal modelview matrix)'),
    'rlSetMatrixProjectionStereo': ('rlgl', 'Matrix state management', 'Set eyes projection matrices for stereo rendering'),
    'rlSetMatrixViewOffsetStereo': ('rlgl', 'Matrix state management', 'Set eyes view offsets matrices for stereo rendering'),
    'rlLoadDrawCube': ('rlgl', 'Quick and dirty cube/quad buffers load->draw->unload', 'Load and draw a cube'),
    'rlLoadDrawQuad': ('rlgl', 'Quick and dirty cube/quad buffers load->draw->unload', 'Load and draw a quad'),
    'Clamp': ('raymath', 'Utils math', 'Clamp float value'),
    'Lerp': ('raymath', 'Utils math', 'Calculate linear interpolation between two floats'),
    'Normalize': ('raymath', 'Utils math', 'Normalize input value within input range'),
    'Remap': ('raymath', 'Utils math', 'Remap input value within input range to output range'),
    'Wrap': ('raymath', 'Utils math', 'Wrap input value from min to max'),
    'FloatEquals': ('raymath', 'Utils math', 'Check whether two given floats are almost equal'),
    'Vector2Zero': ('raymath', 'Vector2 math', 'Vector with components value 0.0f'),
    'Vector2One': ('raymath', 'Vector2 math', 'Vector with components value 1.0f'),
    'Vector2Add': ('raymath', 'Vector2 math', 'Add two vectors (v1 + v2)'),
    'Vector2AddValue': ('raymath', 'Vector2 math', 'Add vector and float value'),
    'Vector2Subtract': ('raymath', 'Vector2 math', 'Subtract two vectors (v1 - v2)'),
    'Vector2SubtractValue': ('raymath', 'Vector2 math', 'Subtract vector by float value'),
    'Vector2Length': ('raymath', 'Vector2 math', 'Calculate vector length'),
    'Vector2LengthSqr': ('raymath', 'Vector2 math', 'Calculate vector square length'),
    'Vector2DotProduct': ('raymath', 'Vector2 math', 'Calculate two vectors dot product'),
    'Vector2Distance': ('raymath', 'Vector2 math', 'Calculate distance between two vectors'),
    'Vector2DistanceSqr': ('raymath', 'Vector2 math', 'Calculate square distance between two vectors'),
    'Vector2Angle': ('raymath', 'Vector2 math', 'Calculate angle between two vectors'),
    'Vector2LineAngle': ('raymath', 'Vector2 math', 'Calculate angle defined by a two vectors line Current implementation should be aligned with glm::angle'),
    'Vector2Scale': ('raymath', 'Vector2 math', 'Scale vector (multiply by value)'),
    'Vector2Multiply': ('raymath', 'Vector2 math', 'Multiply vector by vector'),
    'Vector2Negate': ('raymath', 'Vector2 math', 'Negate vector'),
    'Vector2Divide': ('raymath', 'Vector2 math', 'Divide vector by vector'),
    'Vector2Normalize': ('raymath', 'Vector2 math', 'Normalize provided vector'),
    'Vector2Transform': ('raymath', 'Vector2 math', 'Transforms a Vector2 by a given Matrix'),
    'Vector2Lerp': ('raymath', 'Vector2 math', 'Calculate linear interpolation between two vectors'),
    'Vector2Reflect': ('raymath', 'Vector2 math', 'Calculate reflected vector to normal'),
    'Vector2Min': ('raymath', 'Vector2 math', 'Get min value for each pair of components'),
    'Vector2Max': ('raymath', 'Vector2 math', 'Get max value for each pair of components'),
    'Vector2Rotate': ('raymath', 'Vector2 math', 'Rotate vector by angle'),
    'Vector2MoveTowards': ('raymath', 'Vector2 math', 'Move Vector towards target'),
    'Vector2Invert': ('raymath', 'Vector2 math', 'Invert the given vector'),
    'Vector2Clamp': ('raymath', 'Vector2 math', 'Clamp the components of the vector between min and max values specified by the given vectors'),
    'Vector2ClampValue': ('raymath', 'Vector2 math', 'Clamp the magnitude of the vector between two min and max values'),
    'Vector2Equals': ('raymath', 'Vector2 math', 'Check whether two given vectors are almost equal'),
    'Vector2Refract': ('raymath', 'Vector2 math', 'Compute the direction of a refracted ray v: normalized direction of the incoming ray n: normalized normal vector of the interface of two optical media r: ratio of the refractive index of the medium from where the ray comes to the refractive index of the medium on the other side of the surface'),
    'Vector3Zero': ('raymath', 'Vector3 math', 'Vector with components value 0.0f'),
    'Vector3One': ('raymath', 'Vector3 math', 'Vector with components value 1.0f'),
    'Vector3Add': ('raymath', 'Vector3 math', 'Add two vectors'),
    'Vector3AddValue': ('raymath', 'Vector3 math', 'Add vector and float value'),
    'Vector3Subtract': ('raymath', 'Vector3 math', 'Subtract two vectors'),
    'Vector3SubtractValue': ('raymath', 'Vector3 math', 'Subtract vector by float value'),
    'Vector3Scale': ('raymath', 'Vector3 math', 'Multiply vector by scalar'),
    'Vector3Multiply': ('raymath', 'Vector3 math', 'Multiply vector by vector'),
    'Vector3CrossProduct': ('raymath', 'Vector3 math', 'Calculate two vectors cross product'),
    'Vector3Perpendicular': ('raymath', 'Vector3 math', 'Calculate one vector perpendicular vector'),
    'Vector3Length': ('raymath', 'Vector3 math', 'Calculate vector length'),
    'Vector3LengthSqr': ('raymath', 'Vector3 math', 'Calculate vector square length'),
    'Vector3DotProduct': ('raymath', 'Vector3 math', 'Calculate two vectors dot product'),
    'Vector3Distance': ('raymath', 'Vector3 math', 'Calculate distance between two vectors'),
    'Vector3DistanceSqr': ('raymath', 'Vector3 math', 'Calculate square distance between two vectors'),
    'Vector3Angle': ('raymath', 'Vector3 math', 'Calculate angle between two vectors'),
    'Vector3Negate': ('raymath', 'Vector3 math', 'Negate provided vector (invert direction)'),
    'Vector3Divide': ('raymath', 'Vector3 math', 'Divide vector by vector'),
    'Vector3Normalize': ('raymath', 'Vector3 math', 'Normalize provided vector'),
    'Vector3Project': ('raymath', 'Vector3 math', ''),
    'Vector3Reject': ('raymath', 'Vector3 math', ''),
    'Vector3OrthoNormalize': ('raymath', 'Vector3 math', 'Orthonormalize provided vectors Makes vectors normalized and orthogonal to each other Gram-Schmidt function implementation'),
    'Vector3Transform': ('raymath', 'Vector3 math', 'Transforms a Vector3 by a given Matrix'),
    'Vector3RotateByQuaternion': ('raymath', 'Vector3 math', 'Transform a vector by quaternion rotation'),
    'Vector3RotateByAxisAngle': ('raymath', 'Vector3 math', 'Rotates a vector around an axis'),
    'Vector3MoveTowards': ('raymath', 'Vector3 math', 'Move Vector towards target'),
    'Vector3Lerp': ('raymath', 'Vector3 math', 'Calculate linear interpolation between two vectors'),
    'Vector3CubicHermite': ('raymath', 'Vector3 math', 'Calculate cubic hermite interpolation between two vectors and their tangents as described in the GLTF 2.0 specification: https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#interpolation-cubic'),
    'Vector3Reflect': ('raymath', 'Vector3 math', 'Calculate reflected vector to normal'),
    'Vector3Min': ('raymath', 'Vector3 math', 'Get min value for each pair of components'),
    'Vector3Max': ('raymath', 'Vector3 math', 'Get max value for each pair of components'),
    'Vector3Barycenter': ('raymath', 'Vector3 math', 'Compute barycenter coordinates (u, v, w) for point p with respect to triangle (a, b, c)'),
    'Vector3Unproject': ('raymath', 'Vector3 math', 'Projects a Vector3 from screen space into object space'),
    'Vector3ToFloatV': ('raymath', 'Vector3 math', 'Get Vector3 as float array'),
    'Vector3Invert': ('raymath', 'Vector3 math', 'Invert the given vector'),
    'Vector3Clamp': ('raymath', 'Vector3 math', 'Clamp the components of the vector between min and max values specified by the given vectors'),
    'Vector3ClampValue': ('raymath', 'Vector3 math', 'Clamp the magnitude of the vector between two values'),
    'Vector3Equals': ('raymath', 'Vector3 math', 'Check whether two given vectors are almost equal'),
    'Vector3Refract': ('raymath', 'Vector3 math', 'Compute the direction of a refracted ray v: normalized direction of the incoming ray n: normalized normal vector of the interface of two optical media r: ratio of the refractive index of the medium from where the ray comes to the refractive index of the medium on the other side of the surface'),
    'Vector4Zero': ('raymath', 'Vector4 math', ''),
    'Vector4One': ('raymath', 'Vector4 math', ''),
    'Vector4Add': ('raymath', 'Vector4 math', ''),
    'Vector4AddValue': ('raymath', 'Vector4 math', ''),
    'Vector4Subtract': ('raymath', 'Vector4 math', ''),
    'Vector4SubtractValue': ('raymath', 'Vector4 math', ''),
    'Vector4Length': ('raymath', 'Vector4 math', ''),
    'Vector4LengthSqr': ('raymath', 'Vector4 math', ''),
    'Vector4DotProduct': ('raymath', 'Vector4 math', ''),
    'Vector4Distance': ('raymath', 'Vector4 math', 'Calculate distance between two vectors'),
    'Vector4DistanceSqr': ('raymath', 'Vector4 math', 'Calculate square distance between two vectors'),
    'Vector4Scale': ('raymath', 'Vector4 math', ''),
    'Vector4Multiply': ('raymath', 'Vector4 math', 'Multiply vector by vector'),
    'Vector4Negate': ('raymath', 'Vector4 math', 'Negate vector'),
    'Vector4Divide': ('raymath', 'Vector4 math', 'Divide vector by vector'),
    'Vector4Normalize': ('raymath', 'Vector4 math', 'Normalize provided vector'),
    'Vector4Min': ('raymath', 'Vector4 math', 'Get min value for each pair of components'),
    'Vector4Max': ('raymath', 'Vector4 math', 'Get max value for each pair of components'),
    'Vector4Lerp': ('raymath', 'Vector4 math', 'Calculate linear interpolation between two vectors'),
    'Vector4MoveTowards': ('raymath', 'Vector4 math', 'Move Vector towards target'),
    'Vector4Invert': ('raymath', 'Vector4 math', 'Invert the given vector'),
    'Vector4Equals': ('raymath', 'Vector4 math', 'Check whether two given vectors are almost equal'),
    'MatrixDeterminant': ('raymath', 'Matrix math', 'Compute matrix determinant'),
    'MatrixTrace': ('raymath', 'Matrix math', 'Get the trace of the matrix (sum of the values along the diagonal)'),
    'MatrixTranspose': ('raymath', 'Matrix math', 'Transposes provided matrix'),
    'MatrixInvert': ('raymath', 'Matrix math', 'Invert provided matrix'),
    'MatrixIdentity': ('raymath', 'Matrix math', 'Get identity matrix'),
    'MatrixAdd': ('raymath', 'Matrix math', 'Add two matrices'),
    'MatrixSubtract': ('raymath', 'Matrix math', 'Subtract two matrices (left - right)'),
    'MatrixMultiply': ('raymath', 'Matrix math', 'Get two matrix multiplication'),
    'MatrixTranslate': ('raymath', 'Matrix math', 'Get translation matrix'),
    'MatrixRotate': ('raymath', 'Matrix math', 'Create rotation matrix from axis and angle'),
    'MatrixRotateX': ('raymath', 'Matrix math', 'Get x-rotation matrix'),
    'MatrixRotateY': ('raymath', 'Matrix math', 'Get y-rotation matrix'),
    'MatrixRotateZ': ('raymath', 'Matrix math', 'Get z-rotation matrix'),
    'MatrixRotateXYZ': ('raymath', 'Matrix math', 'Get xyz-rotation matrix'),
    'MatrixRotateZYX': ('raymath', 'Matrix math', 'Get zyx-rotation matrix'),
    'MatrixScale': ('raymath', 'Matrix math', 'Get scaling matrix'),
    'MatrixFrustum': ('raymath', 'Matrix math', 'Get perspective projection matrix'),
    'MatrixPerspective': ('raymath', 'Matrix math', 'Get perspective projection matrix'),
    'MatrixOrtho': ('raymath', 'Matrix math', 'Get orthographic projection matrix'),
    'MatrixLookAt': ('raymath', 'Matrix math', 'Get camera look-at matrix (view matrix)'),
    'MatrixToFloatV': ('raymath', 'Matrix math', 'Get float array of matrix data'),
    'QuaternionAdd': ('raymath', 'Quaternion math', 'Add two quaternions'),
    'QuaternionAddValue': ('raymath', 'Quaternion math', 'Add quaternion and float value'),
    'QuaternionSubtract': ('raymath', 'Quaternion math', 'Subtract two quaternions'),
    'QuaternionSubtractValue': ('raymath', 'Quaternion math', 'Subtract quaternion and float value'),
    'QuaternionIdentity': ('raymath', 'Quaternion math', 'Get identity quaternion'),
    'QuaternionLength': ('raymath', 'Quaternion math', 'Computes the length of a quaternion'),
    'QuaternionNormalize': ('raymath', 'Quaternion math', 'Normalize provided quaternion'),
    'QuaternionInvert': ('raymath', 'Quaternion math', 'Invert provided quaternion'),
    'QuaternionMultiply': ('raymath', 'Quaternion math', 'Calculate two quaternion multiplication'),
    'QuaternionScale': ('raymath', 'Quaternion math', 'Scale quaternion by float value'),
    'QuaternionDivide': ('raymath', 'Quaternion math', 'Divide two quaternions'),
    'QuaternionLerp': ('raymath', 'Quaternion math', 'Calculate linear interpolation between two quaternions'),
    'QuaternionNlerp': ('raymath', 'Quaternion math', 'Calculate slerp-optimized interpolation between two quaternions'),
    'QuaternionSlerp': ('raymath', 'Quaternion math', 'Calculates spherical linear interpolation between two quaternions'),
    'QuaternionCubicHermiteSpline': ('raymath', 'Quaternion math', 'Calculate quaternion cubic spline interpolation using Cubic Hermite Spline algorithm as described in the GLTF 2.0 specification: https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#interpolation-cubic'),
    'QuaternionFromVector3ToVector3': ('raymath', 'Quaternion math', 'Calculate quaternion based on the rotation from one vector to another'),
    'QuaternionFromMatrix': ('raymath', 'Quaternion math', 'Get a quaternion for a given rotation matrix'),
    'QuaternionToMatrix': ('raymath', 'Quaternion math', 'Get a matrix for a given quaternion'),
    'QuaternionFromAxisAngle': ('raymath', 'Quaternion math', 'Get rotation quaternion for an angle and axis'),
    'QuaternionToAxisAngle': ('raymath', 'Quaternion math', 'Get the rotation angle and axis for a given quaternion'),
    'QuaternionFromEuler': ('raymath', 'Quaternion math', 'Get the quaternion equivalent to Euler angles'),
    'QuaternionToEuler': ('raymath', 'Quaternion math', 'Get the Euler angles equivalent to quaternion (roll, pitch, yaw)'),
    'QuaternionTransform': ('raymath', 'Quaternion math', 'Transform a quaternion given a transformation matrix'),
    'QuaternionEquals': ('raymath', 'Quaternion math', 'Check whether two given quaternions are almost equal'),
    'MatrixDecompose': ('raymath', 'Quaternion math', 'Decompose a transformation matrix into its rotational, translational and scaling components'),
}

SECTION_TITLES = [
    ("core", "Core"),
    ("shapes", "Shapes"),
    ("textures", "Textures"),
    ("text", "Text"),
    ("models", "Models"),
    ("audio", "Audio"),
    ("rlgl", "rlgl"),
    ("raymath", "raymath"),
]
# Subcategory display names where the header banner is not a title.
SUBCAT_RENAME = {
    "rgestures": "Gestures and touch handling",
    "rcamera": "Camera system",
    "shapes": "Shapes texture",
    "rlgl functionality": "Initialization and defaults",
    "Spline segment point evaluation functions, for a given t [0.0f .. 1.0f]":
        "Spline segment point evaluation",
    "Text strings management functions (no UTF-8 strings, only byte chars)":
        "Text strings management functions",
    "Text codepoints management functions (unicode characters)":
        "Text codepoints management functions",
}
MODULE_SECTIONS = [
    ("raygui", "raygui (immediate-mode GUI)"),
    ("reasings", "reasings (easing functions)"),
    ("mobile", "mobile (rayndl extension)"),
    ("lights", "lights (rayndl extension)"),
    ("debugoverlay", "debugoverlay (rayndl extension)"),
    ("aseprite", "aseprite (rayndl extension)"),
    ("tilemap", "tilemap (rayndl extension)"),
]
# Exported names that are rayndl additions, not raylib API and not
# part of an extra module. Everything else exported but unknown to
# raylib and the extra modules is an internal cross-module helper.
EXTENSIONS = {
    "ComputeSHA256", "GetGPUDriverName", "GetScreenshotImage",
    "ImageDrawRectangleLinesEx", "IsAutomationEventRecording",
    "IsFontReady", "IsImageReady", "IsMusicPlaying",
    "IsRenderTextureReady", "IsTextureReady", "MatrixToFloat",
    "Vector3ToFloat", "rayndlMain",
    "vec2", "vec3", "vec4", "rect", "color",
    "length", "normalize", "cross", "dot",
    # culling extensions (frustum / 2D / opaque no-blend)
    "rlEnableFrustumCulling", "rlDisableFrustumCulling",
    "rlIsFrustumCullingEnabled", "rlSetFrustumCullingMargin",
    "rlGetFrustumCullingMargin", "rlEnableOpaqueNoBlend",
    "rlDisableOpaqueNoBlend", "rlIsOpaqueNoBlendEnabled",
    "rlEnable2DCulling", "rlDisable2DCulling",
    "rlIs2DCullingEnabled", "rlSet2DCullingMargin",
    "rlGet2DCullingMargin", "Get2DDrawnCount",
    "Get2DCulledCount", "reset2DCullingStats",
}
# Marked inline as rayndl extensions inside their module section.
INLINE_EXTENSIONS = set()

DECL = re.compile(
    r"^(proc|func|template|macro|iterator|converter)\s+`?([A-Za-z_]\w*)`?\s*\*")


def exported_modules():
    """Module files reachable through `import rayndl`, in export order."""
    order, seen = [], set()

    def visit(path):
        for line in path.read_text(errors="ignore").splitlines():
            m = re.match(r"export\s+([\w,\s]+)$", line)
            if not m:
                continue
            for name in m.group(1).split(","):
                name = name.strip()
                if not name or name in seen:
                    continue
                seen.add(name)
                sub = SRC / "rayndl" / f"{name}.nim"
                if sub.exists():
                    order.append((name, sub))
                    visit(sub)  # e.g. input re-exports gestures

    visit(SRC / "rayndl.nim")
    return order


def strip_strings(s):
    # Blank out string contents, preserving length/indices.
    return re.sub(r'"(?:\\.|[^"\\])*"',
                  lambda m: '"' + " " * (len(m.group(0)) - 2) + '"', s)


def balance(s):
    s = strip_strings(s)
    return s.count("(") - s.count(")") + s.count("[") - s.count("]")


def has_top_level_eq(s):
    depth = 0
    for ch in strip_strings(s):
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        elif ch == "=" and depth == 0:
            return True
    return False


def clean_signature(raw):
    # Cut the body: everything from the first top-level '=' on
    # (defaults live inside parentheses and survive).
    depth = 0
    for i, ch in enumerate(strip_strings(raw)):
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        elif ch == "=" and depth == 0:
            raw = raw[:i]
            break
    sig = " ".join(part.strip() for part in raw.splitlines())
    sig = re.sub(r"\{\..*?\.\}", "", sig)          # pragmas
    sig = re.sub(r"\s+", " ", sig).strip()
    sig = re.sub(r"\(\s+", "(", sig)
    sig = re.sub(r"\s+\)", ")", sig)
    sig = re.sub(r"\s+,", ",", sig)
    # `proc Name*(...)` -> `Name(...)`: the export marker and the
    # declaration keyword are noise in a cheatsheet.
    sig = re.sub(r"^(?:proc|func|template|macro|iterator|converter)\s+"
                 r"`?([A-Za-z_]\w*)`?\s*\*", r"\1", sig)
    return sig


def parse_functions(path):
    """[(name, signature, doc)] for exported declarations in a file."""
    lines = path.read_text(errors="ignore").splitlines()
    out = []
    i = 0
    while i < len(lines):
        m = DECL.match(lines[i])
        if not m:
            i += 1
            continue
        name = m.group(2)
        raw = lines[i]
        j = i
        # Accumulate continuation lines until the signature is
        # balanced and terminated by a top-level '=' or the next
        # line dedents (forward declaration without a body).
        while True:
            done = balance(raw) <= 0 and (
                has_top_level_eq(raw)
                or j + 1 >= len(lines)
                or (lines[j + 1] and not lines[j + 1][0].isspace()))
            if done:
                break
            j += 1
            raw += "\n" + lines[j]
        # Doc comment: trailing ## on the declaration, else the
        # indented ## block that opens the body.
        doc = ""
        dm = re.search(r"##\s*(.+)$", raw, re.M)
        if dm:
            doc = dm.group(1).strip()
            raw = raw[:dm.start()]
        else:
            parts = []
            k = j + 1
            while k < len(lines) and re.match(r"\s+##", lines[k]):
                parts.append(re.sub(r"^\s+##\s?", "", lines[k]).strip())
                k += 1
            if parts:
                doc = " ".join(p for p in parts if p)
        # Forward declarations (no body) duplicate the real
        # definition later in the file; list only the definition.
        if not re.search(r"#\s*forward\b", raw):
            out.append((name, clean_signature(raw), doc))
        i = j + 1
    return out


TYPE_HEAD = re.compile(r"^(\s*)(?:type\s+)?([A-Za-z_]\w*)\*\s*=\s*(.*)$")
CONST_HEAD = re.compile(r"^(\s*)(?:const\s+)?([A-Za-z_]\w*)\*\s*(?::\s*([^=]+?))?\s*=\s*(.*)$")


def parse_types_and_consts(path):
    """(types, enums, consts): exported types with fields/values."""
    lines = path.read_text(errors="ignore").splitlines()
    types, enums, consts = [], [], []
    i = 0
    while i < len(lines):
        line = lines[i]
        # Single-line `type Name* = ...` or a `type` block entry.
        m = TYPE_HEAD.match(line)
        in_type_block = bool(re.match(r"^type\s*$", line))
        if in_type_block or (m and line.startswith("type ")):
            entries = []
            if in_type_block:
                j = i + 1
                while j < len(lines) and (not lines[j].strip()
                                          or lines[j][0].isspace()):
                    entries.append(j)
                    j += 1
                i = j
            else:
                entries = [i]
                j = i + 1
                while j < len(lines) and lines[j].strip() \
                        and lines[j][0].isspace():
                    entries.append(j)
                    j += 1
                i = j
            # Split entries into declarations (indent <= 2 for block
            # entries, 0 for the single-line form) and their bodies.
            decls = []
            for idx in entries:
                mm = TYPE_HEAD.match(lines[idx])
                indent = len(lines[idx]) - len(lines[idx].lstrip())
                if mm and (indent <= 2 if in_type_block else indent == 0):
                    decls.append([mm.group(2), mm.group(3).strip(), []])
                elif decls and lines[idx].strip():
                    decls[-1][2].append(lines[idx].strip())
            for name, rhs, body in decls:
                rhs = re.sub(r"##.*$", "", rhs).strip()
                if rhs.startswith("enum"):
                    values = []
                    for b in body:
                        b = re.sub(r"##.*$", "", b).strip().rstrip(",")
                        if b and not b.startswith(("proc ", "type ")):
                            values.append(b)
                    enums.append((name, values))
                else:
                    fields = []
                    for b in body:
                        b = re.sub(r"\s*##.*$", "", b).strip()
                        if b and not b.startswith("##"):
                            fields.append(b)
                    types.append((name, rhs, fields))
            continue
        # Constants: `const Name* = value` or a `const` block.
        if re.match(r"^const\s*$", line):
            j = i + 1
            while j < len(lines) and (not lines[j].strip()
                                      or lines[j][0].isspace()):
                mm = CONST_HEAD.match(lines[j])
                if mm and len(lines[j]) - len(lines[j].lstrip()) <= 2:
                    consts.append((mm.group(2),
                                   (mm.group(3) or "").strip(),
                                   mm.group(4).strip()))
                j += 1
            i = j
            continue
        m = CONST_HEAD.match(line)
        if m and line.startswith("const "):
            consts.append((m.group(2), (m.group(3) or "").strip(),
                           m.group(4).strip()))
        i += 1
    return types, enums, consts


def short_doc(doc):
    """First sentence of a doc comment, markdown-safe."""
    doc = " ".join(doc.split())
    doc = doc.replace("\\|", "\\&#124;").replace("|", "&#124;")
    for m in re.finditer(r"[.!?](?=\s+[A-Z(]|$)", doc):
        head = doc[:m.end()]
        # Skip abbreviations like "e.g." / "i.e.".
        if re.search(r"\b\w\.\w\.$", head):
            continue
        if len(head) >= 12:
            doc = head
        break
    if len(doc) > 160:
        doc = doc[:157].rstrip() + "..."
    return doc


def anchor(title):
    return re.sub(r"[^a-z0-9 -]", "", title.lower()).replace(" ", "-")


def main():
    modules = exported_modules()
    files = [("rayndl", SRC / "rayndl.nim")] + modules

    # name -> {"sigs": [...], "doc": str, "module": str}
    functions = {}
    types, enums, consts = [], [], []
    seen_types, seen_enums, seen_consts = set(), set(), set()
    for module, path in files:
        for name, sig, doc in parse_functions(path):
            entry = functions.setdefault(
                name, {"sigs": [], "doc": "", "module": module})
            if sig not in entry["sigs"]:
                entry["sigs"].append(sig)
            if doc and not entry["doc"]:
                entry["doc"] = doc
        t, e, c = parse_types_and_consts(path)
        for item in t:
            if item[0] not in seen_types:
                seen_types.add(item[0])
                types.append(item + (module,))
        for item in e:
            if item[0] not in seen_enums:
                seen_enums.add(item[0])
                enums.append(item + (module,))
        for item in c:
            if item[0] not in seen_consts:
                seen_consts.add(item[0])
                consts.append(item + (module,))

    # ---- classify every function name into a section
    module_of = {name: e["module"] for name, e in functions.items()}
    sections = {}   # (section, subcat) -> [names in display order]
    counts = {}

    def put(section, subcat, name):
        sections.setdefault((section, subcat), []).append(name)
        counts[section] = counts.get(section, 0) + 1

    for name, (section, subcat, _desc) in RAYLIB_MAP.items():
        if name in functions:
            if section in ("rgestures", "rcamera"):
                section = "core"  # raylib modules, core in the cheatsheet
            put(section, SUBCAT_RENAME.get(subcat, subcat), name)
    extra_module_names = {m for m, _ in MODULE_SECTIONS}
    for name in sorted(functions):
        if name in RAYLIB_MAP:
            continue
        module = module_of[name]
        if module in extra_module_names:
            put(module, "", name)
        elif name in EXTENSIONS:
            put("extensions", "", name)
        else:
            put("internal", "", name)

    missing = [n for n in RAYLIB_MAP if n not in functions]
    if missing:
        print(f"WARNING: {len(missing)} raylib functions not found "
              f"in sources: {missing}", file=sys.stderr)

    total = len(functions)
    raylib_total = sum(counts.get(s, 0) for s, _ in SECTION_TITLES)
    overloads = sum(len(e["sigs"]) - 1 for e in functions.values())

    def desc_for(name):
        doc = functions[name]["doc"]
        if not doc and name in RAYLIB_MAP:
            doc = RAYLIB_MAP[name][2]
        return short_doc(doc)

    def render_names(names):
        rows = []
        for name in names:
            desc = desc_for(name)
            if name in INLINE_EXTENSIONS and "extension" not in desc:
                desc = (desc + " *(rayndl extension)*").strip()
            for k, sig in enumerate(functions[name]["sigs"]):
                d = desc if k == 0 else ""
                rows.append(f"| `{sig}` | {d} |")
        return rows

    out = []
    out.append("# rayndl cheatsheet")
    out.append("")
    out.append(
        f"Complete list of the **{total} functions** exported by "
        "`import rayndl` (plus types, enums and constants below), "
        "grouped like the [raylib cheatsheet]"
        "(https://www.raylib.com/cheatsheet/cheatsheet.html). "
        "Signatures are Nim: parameter types, defaults and return "
        "types exactly as declared in `src/rayndl/*.nim`; overloads "
        "are listed under their function.")
    out.append("")
    out.append(
        "> Generated by `tools/generate_cheatsheet.py` from the "
        "exported signatures in the sources — do not edit by hand. "
        "Rerun the script after any API change.")
    out.append("")
    out.append(
        "The raylib/rlgl/raymath API (880 functions) mirrors "
        "[raylib](https://github.com/raysan5/raylib) 5.5 by "
        "raysan5. Extra modules: **raygui** and **reasings** by "
        "raysan5. The **mobile** "
        "module and the functions marked *(rayndl extension)* are "
        "rayndl additions, not raylib API.")
    out.append("")

    # ---- index
    index = []
    for section, title in SECTION_TITLES:
        index.append((f"{title} ({counts.get(section, 0)})", title))
    for module, title in MODULE_SECTIONS:
        index.append((f"{title} ({counts.get(module, 0)})", title))
    index.append((f"rayndl extensions ({counts.get('extensions', 0)})",
                  "rayndl extensions"))
    index.append((f"Internal helpers ({counts.get('internal', 0)})",
                  "Internal helpers"))
    index.append((f"Types ({len(types)})", "Types"))
    index.append((f"Enums ({len(enums)})", "Enums"))
    index.append((f"Constants ({len(consts)})", "Constants"))
    out.append("## Index")
    out.append("")
    for label, title in index:
        out.append(f"- [{label}](#{anchor(title)})")
    out.append("")

    # ---- raylib sections
    for section, title in SECTION_TITLES:
        out.append(f"## {title}")
        out.append("")
        subcats = [sub for (sec, sub) in sections if sec == section]
        for sub in subcats:
            names = sections[(section, sub)]
            out.append(f"### {sub} ({len(names)})")
            out.append("")
            out.append("| Function | Description |")
            out.append("| --- | --- |")
            out.extend(render_names(names))
            out.append("")

    # ---- extra modules
    module_notes = {
        "raygui": "Immediate-mode GUI by raysan5 (zlib/libpng), "
                  "complete raygui v4.5 API.",
        "reasings": "Easing functions by Robert Penner / "
                    "Jesus Santamaria (reasings). All take "
                    "`(t, b, c, d)`: time, beginning value, change "
                    "in value, duration.",
        "lights": "rayndl extension (not raylib API): a "
                  "simplified light and shadow implementation - "
                  "ambient plus one unified Light type (point / "
                  "spot / directional) in a dynamic SSBO, up to "
                  "4 shadow-casting lights in a 2x2 atlas "
                  "(InitLights() takes no count). "
                  "See LIGHTS.md.",
        "debugoverlay": "rayndl extension (not raylib API): "
                  "one-call performance debug panel - "
                  "DrawDebugOverlay() shows measured frame "
                  "time with a 120-frame history graph, CPU "
                  "record/submit time, draw calls, triangles, "
                  "uploads and live GPU resources. No true GPU "
                  "time: SDL_GPU has no portable timestamp "
                  "query. See the debug overlay section of "
                  "the README.",
        "aseprite": "rayndl extension (not raylib API): "
                  "complete Aseprite sprites and animation - "
                  "binary .aseprite and JSON+PNG packed into "
                  "one model, all 19 blend modes, tags with "
                  "repeat and four directions, slices, "
                  "tilemaps, trimmed shelf-packed atlas. "
                  "See ASEPRITE.md.",
        "tilemap": "rayndl extension (not raylib API): "
                  "complete Tiled and LDtk tilemaps in one "
                  "model - TMX/TMJ/TSX/templates/world, "
                  "LDtk multi-worlds/IntGrid/AutoLayer/"
                  "entities, collision queries, culled "
                  "parallax drawing. See TILEMAP.md.",
        "mobile": "rayndl extension (not raylib API): on-screen "
                  "keyboard, accelerometer/gyroscope, orientation, "
                  "battery, safe area, keep-screen-awake and "
                  "vibration, over SDL3. On desktop these report "
                  "unavailable honestly.",
    }
    for module, title in MODULE_SECTIONS:
        names = sections.get((module, ""), [])
        out.append(f"## {title}")
        out.append("")
        out.append(module_notes[module])
        out.append("")
        out.append("| Function | Description |")
        out.append("| --- | --- |")
        out.extend(render_names(names))
        out.append("")

    # ---- extensions and internal helpers
    out.append("## rayndl extensions")
    out.append("")
    out.append("Functions rayndl adds on top of the raylib API "
               "(backend info, `Is*Ready` checks, small value "
               "constructors, the cross-platform `rayndlMain` "
               "entry-point template).")
    out.append("")
    out.append("| Function | Description |")
    out.append("| --- | --- |")
    out.extend(render_names(sections.get(("extensions", ""), [])))
    out.append("")

    out.append("## Internal helpers")
    out.append("")
    out.append("Exported only so rayndl's own modules can share "
               "them (and so tests can drive automation/gestures). "
               "Not stable API — do not use in applications.")
    out.append("")
    out.append("| Function | Description |")
    out.append("| --- | --- |")
    out.extend(render_names(sections.get(("internal", ""), [])))
    out.append("")

    # ---- types
    out.append("## Types")
    out.append("")
    out.append("Fields prefixed with `internal` in the sources are "
               "implementation details and are omitted here.")
    out.append("")
    for name, rhs, fields, _module in types:
        fields = [f for f in fields
                  if not re.match(r"internal\w*\*", f)]
        if fields:
            out.append(f"### `{name}`")
            out.append("")
            out.append("```nim")
            out.append(f"{name} = {rhs}")
            for f in fields:
                out.append(f"  {f}")
            out.append("```")
            out.append("")
        else:
            out.append(f"- `{name} = {rhs}`")
    out.append("")

    # ---- enums
    out.append("## Enums")
    out.append("")
    for name, values, _module in enums:
        out.append(f"### `{name}` ({len(values)})")
        out.append("")
        out.append(", ".join(f"`{v}`" for v in values))
        out.append("")

    # ---- constants
    out.append("## Constants")
    out.append("")
    out.append("Includes the predefined raylib colors "
               "(`LIGHTGRAY`, `RAYWHITE`, ...).")
    out.append("")
    out.append("| Constant | Value |")
    out.append("| --- | --- |")
    for name, typ, value, _module in consts:
        value = " ".join(value.split())
        if len(value) > 72:
            value = value[:69] + "..."
        label = f"`{name}: {typ}`" if typ else f"`{name}`"
        out.append(f"| {label} | `{value}` |")
    out.append("")

    OUT.write_text("\n".join(out))
    print(f"wrote {OUT} ({OUT.stat().st_size} bytes)")
    for section, title in SECTION_TITLES:
        print(f"  {title}: {counts.get(section, 0)}")
    print(f"  raylib+rlgl+raymath: {raylib_total}")
    for module, title in MODULE_SECTIONS:
        print(f"  {title}: {counts.get(module, 0)}")
    print(f"  extensions: {counts.get('extensions', 0)}")
    print(f"  internal helpers: {counts.get('internal', 0)}")
    print(f"  total functions: {total} (+{overloads} overloads)")
    print(f"  types: {len(types)}, enums: {len(enums)} "
          f"({sum(len(v) for _, v, _ in enums)} values), "
          f"constants: {len(consts)}")
    nodoc = [n for n in functions if not desc_for(n)]
    print(f"  functions without description: {len(nodoc)}")
    if nodoc:
        print("   ", ", ".join(sorted(nodoc)))


if __name__ == "__main__":
    main()
