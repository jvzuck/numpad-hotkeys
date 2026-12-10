; =============================================================================
;  Numpad Hotkeys  -  per-application numeric keypad remapper
;  PureBasic 6.x  -  Windows and macOS from one code base
;
;  This file holds everything that is the same on both systems: the window,
;  config editing, JSON load/save, hotkey parsing and app matching.
;  The OS-specific parts live in:
;     platform_windows.pbi   (keyboard hook, SendInput, .exe detection)
;     platform_macos.pbi     (CGEventTap, CGEventPost, bundle-ID detection)
;  The right one is included automatically when you compile.
;
;  "send" syntax for a mapping:
;     Cmd+Shift+A            single chord
;     Mod+Z                  Mod = Ctrl on Windows, Cmd on macOS (portable)
;     Ctrl+K, Ctrl+C         sequence of chords (comma separated)
;     text:Hello world\n     types literal text (\n = Enter/Return)
;     run:notepad.exe        Windows: launch a program, file or URL
;     run:Zoom.us            macOS: open an app by name, a file or a URL
;
;  Modifier names: Ctrl/Control, Shift, Alt/Option/Opt, Win/Cmd/Command, Mod
;    On Windows, Cmd is treated as Ctrl and Option as Alt.
;    On macOS,   Win is treated as Cmd, Alt as Option, Ctrl is the real Control key.
;
;  Command line:  /tray   start hidden in the tray / menu bar
; =============================================================================

EnableExplicit

#APP_NAME      = "Numpad Hotkeys"
#INJECT_MARKER = $4E504844          ; tags our own injected keystrokes ("NPHD")
#KEY_COUNT     = 18

; ---- windows / gadgets / events ---------------------------------------------

Enumeration Windows
  #WinMain
  #WinConfig
  #WinMapping
EndEnumeration

Enumeration Gadgets
  #G_Status
  #G_Enabled
  #G_LblConfigs
  #G_ConfigList
  #G_CfgNew
  #G_CfgEdit
  #G_CfgDelete
  #G_LblMaps
  #G_MapList
  #G_MapAdd
  #G_MapEdit
  #G_MapRemove
  #G_Save
  #G_Reload
  #G_OpenFolder
  #G_Hint
  ; config dialog
  #G_CNameL
  #G_CName
  #G_CProcL
  #G_CProc
  #G_CProcHelp
  #G_CUseLast
  #G_CBlock
  #G_COk
  #G_CCancel
  ; mapping dialog
  #G_MKeyL
  #G_MKey
  #G_MDetect
  #G_MSendL
  #G_MSend
  #G_MSendHelp
  #G_MDescL
  #G_MDesc
  #G_MOk
  #G_MCancel
EndEnumeration

Enumeration MenuItems
  #MI_Show
  #MI_Toggle
  #MI_Quit
EndEnumeration

Enumeration #PB_Event_FirstCustomValue
  #Event_DoSend
  #Event_KeyLearned
EndEnumeration

#Menu_Tray    = 0
#SysTray      = 0
#Img_Tray     = 0
#Timer_Status = 1

; ---- shared structures (also used by the platform files) ----------------------

Structure ChordKey
  code.i          ; Windows virtual-key code or macOS key code
  ext.i           ; Windows "extended key" flag (unused on macOS)
  isMod.i         ; #True for Ctrl/Shift/Alt/Cmd
EndStructure

Structure ForegroundInfo
  IsSelf.i        ; our own window is in front
  IsShellUi.i     ; taskbar, Dock, Alt-Tab... (not remembered as "last app")
  PrimaryId.s     ; what "Add last active app" inserts (exe name / bundle ID)
  FriendlyName.s  ; suggested config name
  Display.s       ; shown in the status line
  List Ids.s()    ; every lowercase identifier a config may match on
EndStructure

Structure KeyMapping
  Key.s
  Send.s
  Description.s
  Order.i         ; runtime only (sort order), not saved
EndStructure

Structure AppConfig
  Name.s
  FileName.s
  BlockUnmapped.i
  List Processes.s()
  List Mappings.KeyMapping()
EndStructure

; Called by the platform key monitor for every physical keypad press/release.
; Returns #True if the key should be swallowed.
Declare.i OnNumpadKey(key.s, isDown.i)

CompilerSelect #PB_Compiler_OS
  CompilerCase #PB_OS_Windows
    XIncludeFile "platform_windows.pbi"
  CompilerCase #PB_OS_MacOS
    XIncludeFile "platform_macos.pbi"
  CompilerDefault
    CompilerError "Numpad Hotkeys supports Windows and macOS only."
CompilerEndSelect

; ---- globals ------------------------------------------------------------------

Global NewList Configs.AppConfig()
Global NewList PendingSends.s()
Global NewMap Swallowed.i()
Global Dim KeyNames.s(#KEY_COUNT - 1)

Global ConfigDir.s
Global FirstRun.i
Global Enabled.i = #True
Global LearnMode.i = #False
Global LearnedKey.s
Global Dirty.i

Global CachedId.i = -1
Global CachedFg.ForegroundInfo
Global *CachedConfig.AppConfig
Global LastForeign.ForegroundInfo

; =============================================================================
;  Helpers
; =============================================================================

Procedure InitKeyNames()
  Protected i
  Restore KeyNameData
  For i = 0 To #KEY_COUNT - 1
    Read.s KeyNames(i)
  Next
EndProcedure

Procedure.i KeyIndex(key.s)
  Protected i
  For i = 0 To #KEY_COUNT - 1
    If LCase(KeyNames(i)) = LCase(Trim(key))
      ProcedureReturn i
    EndIf
  Next
  ProcedureReturn -1
EndProcedure

Procedure.s NormalizeKeyName(key.s)
  Protected i = KeyIndex(key)
  If i >= 0
    ProcedureReturn KeyNames(i)
  EndIf
  ProcedureReturn ""
EndProcedure

Procedure.s JoinProcesses(*cfg.AppConfig)
  Protected s.s
  ForEach *cfg\Processes()
    If s <> "" : s = s + ", " : EndIf
    s = s + *cfg\Processes()
  Next
  ProcedureReturn s
EndProcedure

Procedure SetProcessesFromText(*cfg.AppConfig, text.s)
  Protected i, p.s
  text = ReplaceString(text, ";", ",")
  ClearList(*cfg\Processes())
  For i = 1 To CountString(text, ",") + 1
    p = LCase(Trim(StringField(text, i, ",")))
    If p <> ""
      AddElement(*cfg\Processes())
      *cfg\Processes() = p
    EndIf
  Next
EndProcedure

Procedure SortMappings(*cfg.AppConfig)
  ForEach *cfg\Mappings()
    *cfg\Mappings()\Order = KeyIndex(*cfg\Mappings()\Key)
  Next
  SortStructuredList(*cfg\Mappings(), #PB_Sort_Ascending, OffsetOf(KeyMapping\Order), #PB_Integer)
EndProcedure

Procedure AssignMapping(*dst.KeyMapping, *src.KeyMapping)
  *dst\Key         = *src\Key
  *dst\Send        = *src\Send
  *dst\Description = *src\Description
EndProcedure

Procedure CopyForeground(*src.ForegroundInfo, *dst.ForegroundInfo)
  *dst\IsSelf       = *src\IsSelf
  *dst\IsShellUi    = *src\IsShellUi
  *dst\PrimaryId    = *src\PrimaryId
  *dst\FriendlyName = *src\FriendlyName
  *dst\Display      = *src\Display
  ClearList(*dst\Ids())
  ForEach *src\Ids()
    AddElement(*dst\Ids())
    *dst\Ids() = *src\Ids()
  Next
EndProcedure

Procedure InvalidateCache()
  CachedId      = -1
  *CachedConfig = 0
EndProcedure

; =============================================================================
;  Config lookup
; =============================================================================

Procedure FindConfigForIds(List ids.s())
  Protected *match.AppConfig = 0, *fallback.AppConfig = 0
  PushListPosition(Configs())
  ForEach Configs()
    ForEach Configs()\Processes()
      If Configs()\Processes() = "*"
        If *fallback = 0 : *fallback = @Configs() : EndIf
      Else
        ForEach ids()
          If ids() <> "" And Configs()\Processes() = ids()
            *match = @Configs()
            Break 3
          EndIf
        Next
      EndIf
    Next
  Next
  PopListPosition(Configs())
  If *match
    ProcedureReturn *match
  EndIf
  ProcedureReturn *fallback
EndProcedure

Procedure ResolveForeground()
  Protected id = Platform_ForegroundId()
  If id = CachedId : ProcedureReturn : EndIf
  CachedId      = id
  *CachedConfig = 0
  Platform_ForegroundInfo(id, @CachedFg)
  If Not CachedFg\IsSelf
    *CachedConfig = FindConfigForIds(CachedFg\Ids())
    If CachedFg\PrimaryId <> "" And Not CachedFg\IsShellUi
      CopyForeground(@CachedFg, @LastForeign)
    EndIf
  EndIf
EndProcedure

; =============================================================================
;  Keypad handling (called from the platform hook / event tap)
; =============================================================================

Procedure.i OnNumpadKey(key.s, isDown.i)
  Protected *cfg.AppConfig, send.s, found

  If Not isDown
    ; swallow the release of anything whose press we swallowed
    If FindMapElement(Swallowed(), key)
      DeleteMapElement(Swallowed(), key)
      ProcedureReturn #True
    EndIf
    ProcedureReturn #False
  EndIf

  If LearnMode
    LearnedKey = key
    LearnMode  = #False
    Swallowed(key) = 1
    PostEvent(#Event_KeyLearned)
    ProcedureReturn #True
  EndIf

  If Not Enabled : ProcedureReturn #False : EndIf

  ResolveForeground()
  *cfg = *CachedConfig
  If *cfg = 0 : ProcedureReturn #False : EndIf

  found = #False
  PushListPosition(*cfg\Mappings())
  ForEach *cfg\Mappings()
    If *cfg\Mappings()\Key = key
      send  = *cfg\Mappings()\Send
      found = #True
      Break
    EndIf
  Next
  PopListPosition(*cfg\Mappings())

  If found Or *cfg\BlockUnmapped
    Swallowed(key) = 1
    If found And send <> ""
      ; the actual sending happens in the main loop (hooks must return fast)
      LastElement(PendingSends())
      AddElement(PendingSends())
      PendingSends() = send
      PostEvent(#Event_DoSend)
    EndIf
    ProcedureReturn #True
  EndIf
  ProcedureReturn #False
EndProcedure

; =============================================================================
;  Hotkey parsing & sending
; =============================================================================

; Parses "Cmd+Shift+S" into a list of keys: modifiers first, main key last.
Procedure.i ParseChord(chord.s, List keys.ChordKey())
  Protected i, tok.s, code, ext.Integer, mainCode = -1, mainExt = 0
  ClearList(keys())
  For i = 1 To CountString(chord, "+") + 1
    tok = LCase(Trim(StringField(chord, i, "+")))
    If tok = "" : Continue : EndIf
    ext\i = 0
    code = Platform_ModifierCode(tok, @ext)
    If code >= 0
      AddElement(keys())
      keys()\code  = code
      keys()\ext   = ext\i
      keys()\isMod = #True
    Else
      If mainCode >= 0 : ProcedureReturn #False : EndIf   ; one non-modifier key per chord
      ext\i = 0
      code  = Platform_KeyCode(tok, @ext)
      If code < 0 : ProcedureReturn #False : EndIf
      mainCode = code
      mainExt  = ext\i
    EndIf
  Next
  If mainCode >= 0
    LastElement(keys())
    AddElement(keys())
    keys()\code  = mainCode
    keys()\ext   = mainExt
    keys()\isMod = #False
  EndIf
  ProcedureReturn Bool(ListSize(keys()) > 0)
EndProcedure

Procedure.i ValidateSend(send.s)
  Protected i, chord.s, lower.s = LCase(Trim(send))
  Protected NewList keys.ChordKey()
  If Left(lower, 5) = "text:" Or Left(lower, 4) = "run:"
    ProcedureReturn #True
  EndIf
  For i = 1 To CountString(send, ",") + 1
    chord = Trim(StringField(send, i, ","))
    If chord <> "" And Not ParseChord(chord, keys())
      ProcedureReturn #False
    EndIf
  Next
  ProcedureReturn #True
EndProcedure

Procedure ExecuteSend(send.s)
  Protected lower.s = LCase(Trim(send)), i, chord.s, first = #True
  Protected NewList keys.ChordKey()
  If Left(lower, 5) = "text:"
    Platform_TypeText(ReplaceString(Mid(Trim(send), 6), "\n", Chr(10)))
    ProcedureReturn
  EndIf
  If Left(lower, 4) = "run:"
    Platform_Run(Trim(Mid(Trim(send), 5)))
    ProcedureReturn
  EndIf
  For i = 1 To CountString(send, ",") + 1
    chord = Trim(StringField(send, i, ","))
    If chord <> "" And ParseChord(chord, keys())
      If Not first : Delay(40) : EndIf
      Platform_SendChord(keys())
      first = #False
    EndIf
  Next
EndProcedure

Procedure ProcessPendingSends()
  Protected s.s
  While FirstElement(PendingSends())
    s = PendingSends()
    DeleteElement(PendingSends())
    ExecuteSend(s)
  Wend
EndProcedure

; =============================================================================
;  JSON load / save
; =============================================================================

Procedure.s JsonStr(obj, member.s, def.s = "")
  Protected v = GetJSONMember(obj, member)
  If v And JSONType(v) = #PB_JSON_String
    ProcedureReturn GetJSONString(v)
  EndIf
  ProcedureReturn def
EndProcedure

Procedure.i LoadConfigFile(file.s)
  Protected json, root, v, e, i, s.s, key.s, *c.AppConfig

  json = LoadJSON(#PB_Any, ConfigDir + file, #PB_JSON_NoCase)
  If json = 0
    Debug "JSON error in " + file + ": " + JSONErrorMessage() + " (line " + JSONErrorLine() + ")"
    ProcedureReturn #False
  EndIf
  root = JSONValue(json)
  If JSONType(root) <> #PB_JSON_Object
    FreeJSON(json)
    ProcedureReturn #False
  EndIf

  LastElement(Configs())
  *c = AddElement(Configs())
  *c\FileName = file
  *c\Name     = JsonStr(root, "name", GetFilePart(file, #PB_FileSystem_NoExtension))

  v = GetJSONMember(root, "processes")
  If v
    Select JSONType(v)
      Case #PB_JSON_Array
        For i = 0 To JSONArraySize(v) - 1
          e = GetJSONElement(v, i)
          If JSONType(e) = #PB_JSON_String
            s = LCase(Trim(GetJSONString(e)))
            If s <> "" : AddElement(*c\Processes()) : *c\Processes() = s : EndIf
          EndIf
        Next
      Case #PB_JSON_String
        SetProcessesFromText(*c, GetJSONString(v))
    EndSelect
  EndIf

  v = GetJSONMember(root, "blockUnmapped")
  If v And JSONType(v) = #PB_JSON_Boolean
    *c\BlockUnmapped = GetJSONBoolean(v)
  EndIf

  v = GetJSONMember(root, "mappings")
  If v And JSONType(v) = #PB_JSON_Array
    For i = 0 To JSONArraySize(v) - 1
      e = GetJSONElement(v, i)
      If JSONType(e) = #PB_JSON_Object
        key = NormalizeKeyName(JsonStr(e, "key"))
        If key <> ""
          AddElement(*c\Mappings())
          *c\Mappings()\Key         = key
          *c\Mappings()\Send        = JsonStr(e, "send")
          *c\Mappings()\Description = JsonStr(e, "description")
        Else
          Debug "Unknown key '" + JsonStr(e, "key") + "' in " + file
        EndIf
      EndIf
    Next
  EndIf
  SortMappings(*c)

  FreeJSON(json)
  ProcedureReturn #True
EndProcedure

Procedure.i SaveConfig(*cfg.AppConfig)
  Protected json, root, arr, item, ok
  json = CreateJSON(#PB_Any)
  If json = 0 : ProcedureReturn #False : EndIf
  root = SetJSONObject(JSONValue(json))

  SetJSONString(AddJSONMember(root, "name"), *cfg\Name)
  arr = SetJSONArray(AddJSONMember(root, "processes"))
  ForEach *cfg\Processes()
    SetJSONString(AddJSONElement(arr), *cfg\Processes())
  Next
  SetJSONBoolean(AddJSONMember(root, "blockUnmapped"), *cfg\BlockUnmapped)

  arr = SetJSONArray(AddJSONMember(root, "mappings"))
  ForEach *cfg\Mappings()
    item = SetJSONObject(AddJSONElement(arr))
    SetJSONString(AddJSONMember(item, "key"),         *cfg\Mappings()\Key)
    SetJSONString(AddJSONMember(item, "send"),        *cfg\Mappings()\Send)
    SetJSONString(AddJSONMember(item, "description"), *cfg\Mappings()\Description)
  Next

  ok = SaveJSON(json, ConfigDir + *cfg\FileName, #PB_JSON_PrettyPrint)
  FreeJSON(json)
  ProcedureReturn ok
EndProcedure

Procedure.i NewExampleConfig(name.s, file.s, processes.s)
  Protected *c.AppConfig
  LastElement(Configs())
  *c = AddElement(Configs())
  *c\Name     = name
  *c\FileName = file
  SetProcessesFromText(*c, processes)
  ProcedureReturn *c
EndProcedure

Procedure AddExampleMapping(*cfg.AppConfig, key.s, send.s, desc.s)
  LastElement(*cfg\Mappings())
  AddElement(*cfg\Mappings())
  *cfg\Mappings()\Key         = key
  *cfg\Mappings()\Send        = send
  *cfg\Mappings()\Description = desc
EndProcedure

Procedure CreateExampleConfigs()
  Protected *c.AppConfig
  ClearList(Configs())

  *c = NewExampleConfig("Default (all other apps)", "default.json", "*")
  SaveConfig(*c)

  CompilerIf #PB_Compiler_OS = #PB_OS_MacOS

    ; ---- Zoom (Mac default shortcuts) ----
    *c = NewExampleConfig("Zoom", "zoom.json", "us.zoom.xos, zoom.us")
    AddExampleMapping(*c, "Num1",        "Cmd+Shift+A", "Mute / unmute")
    AddExampleMapping(*c, "Num2",        "Cmd+Shift+V", "Start / stop video")
    AddExampleMapping(*c, "Num3",        "Cmd+Shift+S", "Share screen")
    AddExampleMapping(*c, "Num4",        "Cmd+Shift+H", "Show / hide chat")
    AddExampleMapping(*c, "Num5",        "Cmd+U",       "Show / hide participants")
    AddExampleMapping(*c, "Num6",        "Cmd+Shift+W", "Speaker / gallery view")
    AddExampleMapping(*c, "Num7",        "Option+Y",    "Raise / lower hand")
    AddExampleMapping(*c, "Num8",        "Cmd+Shift+R", "Start local recording")
    AddExampleMapping(*c, "Num9",        "Cmd+Shift+P", "Pause / resume recording")
    AddExampleMapping(*c, "Num0",        "Cmd+Shift+F", "Enter / exit full screen")
    AddExampleMapping(*c, "NumDecimal",  "Cmd+Shift+T", "Pause / resume screen share")
    AddExampleMapping(*c, "NumMultiply", "Cmd+Shift+N", "Switch camera")
    AddExampleMapping(*c, "NumEnter",    "Cmd+W",       "End / leave meeting (Zoom asks to confirm)")
    SaveConfig(*c)

    ; ---- Ecamm Live (now just "Ecamm") ----
    *c = NewExampleConfig("Ecamm Live", "ecamm.json", "com.ecamm.ecammlive, ecamm live, ecamm")
    AddExampleMapping(*c, "Num1",        "Cmd+1",      "Scene 1")
    AddExampleMapping(*c, "Num2",        "Cmd+2",      "Scene 2")
    AddExampleMapping(*c, "Num3",        "Cmd+3",      "Scene 3")
    AddExampleMapping(*c, "Num4",        "Cmd+4",      "Scene 4")
    AddExampleMapping(*c, "Num5",        "Cmd+5",      "Scene 5")
    AddExampleMapping(*c, "Num6",        "Cmd+6",      "Scene 6")
    AddExampleMapping(*c, "Num7",        "Cmd+7",      "Scene 7")
    AddExampleMapping(*c, "Num8",        "Cmd+8",      "Scene 8")
    AddExampleMapping(*c, "Num9",        "Cmd+9",      "Scene 9")
    AddExampleMapping(*c, "NumAdd",      "Cmd+Right",  "Next scene")
    AddExampleMapping(*c, "NumSubtract", "Cmd+Left",   "Previous scene")
    AddExampleMapping(*c, "Num0",        "Cmd+Return", "Enter / leave Preview mode")
    AddExampleMapping(*c, "NumDecimal",  "Cmd+P",      "Pause recording")
    AddExampleMapping(*c, "NumMultiply", "Cmd+G",      "Begin live session")
    AddExampleMapping(*c, "NumDivide",   "Cmd+E",      "End live session")
    SaveConfig(*c)

  CompilerElse

    ; ---- Zoom (Windows default shortcuts) ----
    *c = NewExampleConfig("Zoom", "zoom.json", "zoom.exe")
    AddExampleMapping(*c, "Num1",        "Alt+A",       "Mute / unmute")
    AddExampleMapping(*c, "Num2",        "Alt+V",       "Start / stop video")
    AddExampleMapping(*c, "Num3",        "Alt+Shift+S", "Share screen")
    AddExampleMapping(*c, "Num4",        "Alt+H",       "Show / hide chat")
    AddExampleMapping(*c, "Num5",        "Alt+U",       "Show / hide participants")
    AddExampleMapping(*c, "Num6",        "Alt+F1",      "Speaker view")
    AddExampleMapping(*c, "Num7",        "Alt+Y",       "Raise / lower hand")
    AddExampleMapping(*c, "Num8",        "Alt+R",       "Start / stop local recording")
    AddExampleMapping(*c, "Num9",        "Alt+P",       "Pause / resume recording")
    AddExampleMapping(*c, "Num0",        "Alt+F",       "Enter / exit full screen")
    AddExampleMapping(*c, "NumDecimal",  "Alt+T",       "Pause / resume screen share")
    AddExampleMapping(*c, "NumMultiply", "Alt+N",       "Switch camera")
    AddExampleMapping(*c, "NumDivide",   "Alt+F2",      "Gallery view")
    AddExampleMapping(*c, "NumEnter",    "Alt+Q",       "End / leave meeting (Zoom asks to confirm)")
    SaveConfig(*c)

    *c = NewExampleConfig("Notepad", "notepad.json", "notepad.exe")
    AddExampleMapping(*c, "Num0",        "Ctrl+S",     "Save")
    AddExampleMapping(*c, "Num1",        "Ctrl+Z",     "Undo")
    AddExampleMapping(*c, "Num2",        "Ctrl+Y",     "Redo")
    AddExampleMapping(*c, "NumAdd",      "Ctrl+Plus",  "Zoom in")
    AddExampleMapping(*c, "NumSubtract", "Ctrl+Minus", "Zoom out")
    AddExampleMapping(*c, "NumEnter",    "text:Hello from the numpad!\n", "Type a test line")
    SaveConfig(*c)

    *c = NewExampleConfig("Photoshop", "photoshop.json", "photoshop.exe")
    AddExampleMapping(*c, "Num7",        "B",            "Brush")
    AddExampleMapping(*c, "Num8",        "E",            "Eraser")
    AddExampleMapping(*c, "Num9",        "V",            "Move")
    AddExampleMapping(*c, "Num1",        "Ctrl+Z",       "Undo")
    AddExampleMapping(*c, "Num2",        "Ctrl+Shift+Z", "Redo")
    AddExampleMapping(*c, "Num3",        "Ctrl+0",       "Fit on screen")
    AddExampleMapping(*c, "NumDivide",   "[",            "Smaller brush")
    AddExampleMapping(*c, "NumMultiply", "]",            "Larger brush")
    AddExampleMapping(*c, "NumAdd",      "Ctrl+Plus",    "Zoom in")
    AddExampleMapping(*c, "NumSubtract", "Ctrl+Minus",   "Zoom out")
    AddExampleMapping(*c, "NumEnter",    "Ctrl+Shift+N", "New layer")
    SaveConfig(*c)

    *c = NewExampleConfig("Premiere Pro", "premiere.json", "adobe premiere pro.exe")
    AddExampleMapping(*c, "Num4",        "J",            "Play reverse")
    AddExampleMapping(*c, "Num5",        "K",            "Stop")
    AddExampleMapping(*c, "Num6",        "L",            "Play forward")
    AddExampleMapping(*c, "Num7",        "I",            "Mark in")
    AddExampleMapping(*c, "Num9",        "O",            "Mark out")
    AddExampleMapping(*c, "Num1",        "Ctrl+K",       "Add edit")
    AddExampleMapping(*c, "Num0",        "Ctrl+Z",       "Undo")
    AddExampleMapping(*c, "NumEnter",    "M",            "Add marker")
    SaveConfig(*c)

  CompilerEndIf

  ClearList(Configs())
EndProcedure

Procedure LoadAllConfigs()
  Protected dir
  InvalidateCache()
  ClearList(Configs())
  dir = ExamineDirectory(#PB_Any, ConfigDir, "*.json")
  If dir
    While NextDirectoryEntry(dir)
      If DirectoryEntryType(dir) = #PB_DirectoryEntry_File
        LoadConfigFile(DirectoryEntryName(dir))
      EndIf
    Wend
    FinishDirectory(dir)
  EndIf
  SortStructuredList(Configs(), #PB_Sort_Ascending | #PB_Sort_NoCase, OffsetOf(AppConfig\Name), #PB_String)
  InvalidateCache()
EndProcedure

Procedure.i FileNameInUse(file.s)
  Protected used = #False
  PushListPosition(Configs())
  ForEach Configs()
    If LCase(Configs()\FileName) = LCase(file)
      used = #True
      Break
    EndIf
  Next
  PopListPosition(Configs())
  ProcedureReturn used
EndProcedure

Procedure.s MakeFileName(name.s)
  Protected base.s, i, candidate.s, n = 2
  name = LCase(name)
  For i = 1 To Len(name)
    Select Asc(Mid(name, i, 1))
      Case 'a' To 'z', '0' To '9'
        base = base + Mid(name, i, 1)
      Default
        If Right(base, 1) <> "-" : base = base + "-" : EndIf
    EndSelect
  Next
  base = Trim(base, "-")
  If base = "" : base = "config" : EndIf
  candidate = base + ".json"
  While FileSize(ConfigDir + candidate) >= 0 Or FileNameInUse(candidate)
    candidate = base + "-" + Str(n) + ".json"
    n = n + 1
  Wend
  ProcedureReturn candidate
EndProcedure

; =============================================================================
;  GUI
; =============================================================================

Procedure SetDirty(state)
  Dirty = state
  If state
    SetWindowTitle(#WinMain, #APP_NAME + "  *unsaved*")
  Else
    SetWindowTitle(#WinMain, #APP_NAME)
  EndIf
EndProcedure

Procedure.i SaveAll()
  Protected ok = #True
  PushListPosition(Configs())
  ForEach Configs()
    If Not SaveConfig(@Configs()) : ok = #False : EndIf
  Next
  PopListPosition(Configs())
  If ok
    SetDirty(#False)
  Else
    MessageRequester(#APP_NAME, "One or more configurations could not be saved to:" + #LF$ + ConfigDir, #PB_MessageRequester_Error)
  EndIf
  ProcedureReturn ok
EndProcedure

Procedure SelectedConfig()
  Protected idx = GetGadgetState(#G_ConfigList)
  If idx >= 0 And idx < ListSize(Configs())
    ProcedureReturn SelectElement(Configs(), idx)
  EndIf
  ProcedureReturn 0
EndProcedure

Procedure RefreshMapList(selectIndex = -1)
  Protected *cfg.AppConfig = SelectedConfig()
  ClearGadgetItems(#G_MapList)
  If *cfg
    ForEach *cfg\Mappings()
      AddGadgetItem(#G_MapList, -1, *cfg\Mappings()\Key + #LF$ + *cfg\Mappings()\Send + #LF$ + *cfg\Mappings()\Description)
    Next
    If selectIndex >= CountGadgetItems(#G_MapList) : selectIndex = CountGadgetItems(#G_MapList) - 1 : EndIf
    SetGadgetState(#G_MapList, selectIndex)
    If *cfg\BlockUnmapped
      SetGadgetText(#G_LblMaps, "Key mappings for '" + *cfg\Name + "'  (unmapped keypad keys are blocked)")
    Else
      SetGadgetText(#G_LblMaps, "Key mappings for '" + *cfg\Name + "'")
    EndIf
  Else
    SetGadgetText(#G_LblMaps, "Key mappings")
  EndIf
  DisableGadget(#G_CfgEdit,   Bool(*cfg = 0))
  DisableGadget(#G_CfgDelete, Bool(*cfg = 0))
  DisableGadget(#G_MapAdd,    Bool(*cfg = 0))
  DisableGadget(#G_MapEdit,   Bool(*cfg = 0))
  DisableGadget(#G_MapRemove, Bool(*cfg = 0))
EndProcedure

Procedure RefreshConfigList(selectIndex = -1)
  ClearGadgetItems(#G_ConfigList)
  PushListPosition(Configs())
  ForEach Configs()
    AddGadgetItem(#G_ConfigList, -1, Configs()\Name + #LF$ + JoinProcesses(@Configs()))
  Next
  PopListPosition(Configs())
  If selectIndex >= ListSize(Configs()) : selectIndex = ListSize(Configs()) - 1 : EndIf
  SetGadgetState(#G_ConfigList, selectIndex)
  RefreshMapList()
EndProcedure

Procedure UpdateStatus()
  Protected text.s, app.s, *cfg.AppConfig
  ResolveForeground()
  If CachedFg\IsSelf
    app  = LastForeign\Display
    *cfg = FindConfigForIds(LastForeign\Ids())
    text = "Last app: "
  Else
    app  = CachedFg\Display
    *cfg = *CachedConfig
    text = "Active app: "
  EndIf
  If app = "" : app = "(none yet)" : EndIf
  text = text + app + "   ->   "
  If *cfg
    text = text + "config '" + *cfg\Name + "'"
  Else
    text = text + "no matching config (keys pass through)"
  EndIf
  If Not Enabled
    text = "[REMAPPING OFF]   " + text
  EndIf
  If GetGadgetText(#G_Status) <> text
    SetGadgetText(#G_Status, text)
  EndIf
EndProcedure

Procedure SetEnabled(state)
  Enabled = state
  SetGadgetState(#G_Enabled, state)
  If state
    SysTrayIconToolTip(#SysTray, #APP_NAME + " (on)")
  Else
    SysTrayIconToolTip(#SysTray, #APP_NAME + " (off)")
  EndIf
  UpdateStatus()
EndProcedure

Procedure.i HandleBackgroundEvent(ev)
  Select ev
    Case #Event_DoSend
      ProcessPendingSends()
      ProcedureReturn #True
    Case #PB_Event_Timer
      If EventTimer() = #Timer_Status
        UpdateStatus()
        ProcedureReturn #True
      EndIf
  EndSelect
  ProcedureReturn #False
EndProcedure

; ---- config dialog ------------------------------------------------------------

Procedure.i EditConfigDialog(*cfg.AppConfig, title.s)
  Protected result = #False, done = #False, ev, t.s, name.s, procs.s, id.s

  DisableWindow(#WinMain, #True)
  If Not OpenWindow(#WinConfig, 0, 0, 470, 225, title, #PB_Window_SystemMenu | #PB_Window_WindowCentered, WindowID(#WinMain))
    DisableWindow(#WinMain, #False)
    ProcedureReturn #False
  EndIf

  TextGadget(#G_CNameL, 10, 14, 95, 20, "Name:")
  StringGadget(#G_CName, 110, 10, 350, 22, *cfg\Name)
  TextGadget(#G_CProcL, 10, 46, 95, 20, "Applications:")
  StringGadget(#G_CProc, 110, 42, 350, 22, JoinProcesses(*cfg))
  TextGadget(#G_CProcHelp, 110, 68, 350, 36, #PROC_HELP)
  ButtonGadget(#G_CUseLast, 110, 108, 350, 24, "")
  id = LastForeign\PrimaryId
  If id = ""
    SetGadgetText(#G_CUseLast, "Add last active app (switch to an app first)")
    DisableGadget(#G_CUseLast, #True)
  Else
    SetGadgetText(#G_CUseLast, "Add last active app: " + id)
  EndIf
  CheckBoxGadget(#G_CBlock, 110, 142, 350, 22, "Block keypad keys that have no mapping in this app")
  SetGadgetState(#G_CBlock, *cfg\BlockUnmapped)
  ButtonGadget(#G_COk, 270, 186, 90, 28, "OK", #PB_Button_Default)
  ButtonGadget(#G_CCancel, 370, 186, 90, 28, "Cancel")
  SetActiveGadget(#G_CName)

  Repeat
    ev = WaitWindowEvent()
    If HandleBackgroundEvent(ev) : Continue : EndIf
    If EventWindow() <> #WinConfig : Continue : EndIf
    Select ev
      Case #PB_Event_CloseWindow
        done = #True
      Case #PB_Event_Gadget
        Select EventGadget()
          Case #G_CUseLast
            t = Trim(GetGadgetText(#G_CProc))
            If t = ""
              t = id
            ElseIf FindString(LCase(", " + t + ","), ", " + id + ",") = 0
              t = t + ", " + id
            EndIf
            SetGadgetText(#G_CProc, t)
            If Trim(GetGadgetText(#G_CName)) = ""
              SetGadgetText(#G_CName, LastForeign\FriendlyName)
            EndIf
          Case #G_COk
            name  = Trim(GetGadgetText(#G_CName))
            procs = Trim(GetGadgetText(#G_CProc))
            If name = ""
              MessageRequester(#APP_NAME, "Please enter a name.", #PB_MessageRequester_Warning)
            ElseIf procs = ""
              MessageRequester(#APP_NAME, "Please enter at least one application (or * for all apps).", #PB_MessageRequester_Warning)
            Else
              *cfg\Name          = name
              *cfg\BlockUnmapped = GetGadgetState(#G_CBlock)
              SetProcessesFromText(*cfg, procs)
              result = #True
              done   = #True
            EndIf
          Case #G_CCancel
            done = #True
        EndSelect
    EndSelect
  Until done

  CloseWindow(#WinConfig)
  DisableWindow(#WinMain, #False)
  SetActiveWindow(#WinMain)
  ProcedureReturn result
EndProcedure

; ---- mapping dialog -------------------------------------------------------------

Procedure.i EditMappingDialog(*m.KeyMapping, title.s)
  Protected result = #False, done = #False, ev, i, idx = 0, send.s

  DisableWindow(#WinMain, #True)
  If Not OpenWindow(#WinMapping, 0, 0, 480, 225, title, #PB_Window_SystemMenu | #PB_Window_WindowCentered, WindowID(#WinMain))
    DisableWindow(#WinMain, #False)
    ProcedureReturn #False
  EndIf

  TextGadget(#G_MKeyL, 10, 14, 95, 20, "Keypad key:")
  ComboBoxGadget(#G_MKey, 110, 10, 190, 26)
  For i = 0 To #KEY_COUNT - 1
    AddGadgetItem(#G_MKey, -1, KeyNames(i))
    If KeyNames(i) = *m\Key : idx = i : EndIf
  Next
  SetGadgetState(#G_MKey, idx)
  ButtonGadget(#G_MDetect, 310, 10, 160, 26, "Detect key...")

  TextGadget(#G_MSendL, 10, 52, 95, 20, "Sends:")
  StringGadget(#G_MSend, 110, 48, 360, 22, *m\Send)
  TextGadget(#G_MSendHelp, 110, 74, 360, 60,
             "Examples:  " + #MOD_NAME + "+Shift+A    Option+Y    F5    Mod+Z" + #LF$ +
             "Sequence:  Cmd+K, Cmd+C" + #LF$ +
             "Text:  text:Hello\n       Launch:  run:" + #RUN_EXAMPLE)

  TextGadget(#G_MDescL, 10, 146, 95, 20, "Description:")
  StringGadget(#G_MDesc, 110, 142, 360, 22, *m\Description)

  ButtonGadget(#G_MOk, 280, 186, 90, 28, "OK", #PB_Button_Default)
  ButtonGadget(#G_MCancel, 380, 186, 90, 28, "Cancel")
  SetActiveGadget(#G_MSend)

  Repeat
    ev = WaitWindowEvent()
    If HandleBackgroundEvent(ev) : Continue : EndIf

    If ev = #Event_KeyLearned
      i = KeyIndex(LearnedKey)
      If i >= 0 : SetGadgetState(#G_MKey, i) : EndIf
      SetGadgetText(#G_MDetect, "Detect key...")
      Continue
    EndIf

    If EventWindow() <> #WinMapping : Continue : EndIf
    Select ev
      Case #PB_Event_CloseWindow
        done = #True
      Case #PB_Event_Gadget
        Select EventGadget()
          Case #G_MDetect
            LearnMode = #True
            SetGadgetText(#G_MDetect, "Press a keypad key...")
          Case #G_MOk
            send = Trim(GetGadgetText(#G_MSend))
            If GetGadgetState(#G_MKey) < 0
              MessageRequester(#APP_NAME, "Please choose a keypad key.", #PB_MessageRequester_Warning)
            ElseIf send = ""
              MessageRequester(#APP_NAME, "Please enter what the key should send.", #PB_MessageRequester_Warning)
            ElseIf Not ValidateSend(send)
              MessageRequester(#APP_NAME, "Couldn't understand '" + send + "'." + #LF$ + #LF$ +
                                          "Use key names joined with + (e.g. " + #MOD_NAME + "+Shift+S), " +
                                          "separate a sequence with commas, or start with text: or run:.",
                               #PB_MessageRequester_Error)
            Else
              *m\Key         = KeyNames(GetGadgetState(#G_MKey))
              *m\Send        = send
              *m\Description = Trim(GetGadgetText(#G_MDesc))
              result = #True
              done   = #True
            EndIf
          Case #G_MCancel
            done = #True
        EndSelect
    EndSelect
  Until done

  LearnMode = #False
  CloseWindow(#WinMapping)
  DisableWindow(#WinMain, #False)
  SetActiveWindow(#WinMain)
  ProcedureReturn result
EndProcedure

; ---- actions --------------------------------------------------------------------

Procedure DoNewConfig()
  Protected *cfg.AppConfig
  InvalidateCache()
  LastElement(Configs())
  *cfg = AddElement(Configs())
  If EditConfigDialog(*cfg, "New configuration")
    *cfg\FileName = MakeFileName(*cfg\Name)
    SetDirty(#True)
    InvalidateCache()
    RefreshConfigList(ListSize(Configs()) - 1)
  Else
    ChangeCurrentElement(Configs(), *cfg)
    DeleteElement(Configs())
    InvalidateCache()
  EndIf
EndProcedure

Procedure DoEditConfig()
  Protected *cfg.AppConfig = SelectedConfig(), idx = GetGadgetState(#G_ConfigList)
  If *cfg And EditConfigDialog(*cfg, "Edit configuration")
    SetDirty(#True)
    InvalidateCache()
    RefreshConfigList(idx)
  EndIf
EndProcedure

Procedure DoDeleteConfig()
  Protected idx = GetGadgetState(#G_ConfigList)
  Protected *cfg.AppConfig = SelectedConfig()
  If *cfg = 0 : ProcedureReturn : EndIf
  If MessageRequester(#APP_NAME, "Delete the configuration '" + *cfg\Name + "'?" + #LF$ +
                                 "Its file (" + *cfg\FileName + ") will be removed from disk.",
                      #PB_MessageRequester_YesNo) = #PB_MessageRequester_Yes
    If *cfg\FileName <> "" And FileSize(ConfigDir + *cfg\FileName) >= 0
      DeleteFile(ConfigDir + *cfg\FileName)
    EndIf
    InvalidateCache()
    ChangeCurrentElement(Configs(), *cfg)
    DeleteElement(Configs())
    RefreshConfigList(idx)
  EndIf
EndProcedure

Procedure.i FindMappingByKey(*cfg.AppConfig, key.s, *skip = 0)
  ForEach *cfg\Mappings()
    If @*cfg\Mappings() <> *skip And *cfg\Mappings()\Key = key
      ProcedureReturn @*cfg\Mappings()
    EndIf
  Next
  ProcedureReturn 0
EndProcedure

Procedure.s FirstUnusedKey(*cfg.AppConfig)
  Protected i
  For i = 0 To #KEY_COUNT - 1
    If FindMappingByKey(*cfg, KeyNames(i)) = 0
      ProcedureReturn KeyNames(i)
    EndIf
  Next
  ProcedureReturn KeyNames(0)
EndProcedure

Procedure.i MappingIndex(*cfg.AppConfig, *m)
  Protected i = 0
  ForEach *cfg\Mappings()
    If @*cfg\Mappings() = *m : ProcedureReturn i : EndIf
    i = i + 1
  Next
  ProcedureReturn -1
EndProcedure

Procedure DoAddMapping()
  Protected *cfg.AppConfig = SelectedConfig(), *dst.KeyMapping, tmp.KeyMapping
  If *cfg = 0 : ProcedureReturn : EndIf
  tmp\Key = FirstUnusedKey(*cfg)
  If EditMappingDialog(@tmp, "Add mapping - " + *cfg\Name)
    *dst = FindMappingByKey(*cfg, tmp\Key)
    If *dst
      If MessageRequester(#APP_NAME, tmp\Key + " is already mapped in this configuration. Replace it?",
                          #PB_MessageRequester_YesNo) <> #PB_MessageRequester_Yes
        ProcedureReturn
      EndIf
    Else
      LastElement(*cfg\Mappings())
      *dst = AddElement(*cfg\Mappings())
    EndIf
    AssignMapping(*dst, @tmp)
    SortMappings(*cfg)
    SetDirty(#True)
    RefreshMapList(MappingIndex(*cfg, *dst))
  EndIf
EndProcedure

Procedure DoEditMapping()
  Protected *cfg.AppConfig = SelectedConfig(), idx = GetGadgetState(#G_MapList)
  Protected *m.KeyMapping, *dup.KeyMapping, tmp.KeyMapping
  If *cfg = 0 Or idx < 0 : ProcedureReturn : EndIf
  *m = SelectElement(*cfg\Mappings(), idx)
  If *m = 0 : ProcedureReturn : EndIf
  AssignMapping(@tmp, *m)
  If EditMappingDialog(@tmp, "Edit mapping - " + *cfg\Name)
    *dup = FindMappingByKey(*cfg, tmp\Key, *m)
    If *dup
      If MessageRequester(#APP_NAME, tmp\Key + " is already mapped in this configuration. Replace that mapping?",
                          #PB_MessageRequester_YesNo) <> #PB_MessageRequester_Yes
        ProcedureReturn
      EndIf
      ChangeCurrentElement(*cfg\Mappings(), *dup)
      DeleteElement(*cfg\Mappings())
    EndIf
    AssignMapping(*m, @tmp)
    SortMappings(*cfg)
    SetDirty(#True)
    RefreshMapList(MappingIndex(*cfg, *m))
  EndIf
EndProcedure

Procedure DoRemoveMapping()
  Protected *cfg.AppConfig = SelectedConfig(), idx = GetGadgetState(#G_MapList)
  If *cfg And idx >= 0
    If SelectElement(*cfg\Mappings(), idx)
      DeleteElement(*cfg\Mappings())
      SetDirty(#True)
      RefreshMapList(idx)
    EndIf
  EndIf
EndProcedure

Procedure.i ConfirmDiscard(question.s)
  If Not Dirty : ProcedureReturn #True : EndIf
  Select MessageRequester(#APP_NAME, question, #PB_MessageRequester_YesNoCancel)
    Case #PB_MessageRequester_Yes : ProcedureReturn SaveAll()
    Case #PB_MessageRequester_No  : ProcedureReturn #True
  EndSelect
  ProcedureReturn #False
EndProcedure

Procedure ShowMainWindow()
  HideWindow(#WinMain, #False)
  SetWindowState(#WinMain, #PB_Window_Normal)
  SetActiveWindow(#WinMain)
EndProcedure

Procedure CreateTrayIcon()
  Protected x, y
  If CreateImage(#Img_Tray, 16, 16, 32, #PB_Image_Transparent)
    If StartDrawing(ImageOutput(#Img_Tray))
      DrawingMode(#PB_2DDrawing_AllChannels)
      RoundBox(0, 0, 16, 16, 3, 3, RGBA(40, 110, 200, 255))
      For y = 0 To 2
        For x = 0 To 2
          Box(2 + x * 4, 2 + y * 4, 3, 3, RGBA(255, 255, 255, 255))
        Next
      Next
      StopDrawing()
    EndIf
    AddSysTrayIcon(#SysTray, WindowID(#WinMain), ImageID(#Img_Tray))
    SysTrayIconToolTip(#SysTray, #APP_NAME + " (on)")
  EndIf
  If CreatePopupMenu(#Menu_Tray)
    MenuItem(#MI_Show, "Show window")
    MenuItem(#MI_Toggle, "Enable / disable remapping")
    MenuBar()
    MenuItem(#MI_Quit, "Quit")
  EndIf
EndProcedure

; =============================================================================
;  Main
; =============================================================================

Define ev, quit = #False, startInTray = #False, i, flags

Platform_Init()
InitKeyNames()

If Not Platform_AcquireSingleInstance()
  MessageRequester(#APP_NAME, #APP_NAME + " is already running (check the " + #TRAY_NAME + ").")
  End
EndIf

For i = 1 To CountProgramParameters()
  If LCase(ProgramParameter(i - 1)) = "/tray" : startInTray = #True : EndIf
Next

ConfigDir = Platform_ConfigDir()
If FileSize(ConfigDir) <> -2
  CreateDirectory(ConfigDir)
  FirstRun = #True
EndIf
If FirstRun
  CreateExampleConfigs()
EndIf
LoadAllConfigs()

flags = #PB_Window_SystemMenu | #PB_Window_MinimizeGadget | #PB_Window_ScreenCentered
If startInTray : flags = flags | #PB_Window_Invisible : EndIf
If Not OpenWindow(#WinMain, 0, 0, 840, 550, #APP_NAME, flags)
  End
EndIf

TextGadget(#G_Status, 10, 13, 660, 20, "")
CheckBoxGadget(#G_Enabled, 680, 10, 150, 22, "Remapping enabled")
SetGadgetState(#G_Enabled, #True)

TextGadget(#G_LblConfigs, 10, 44, 300, 18, "Application configurations")
ListIconGadget(#G_ConfigList, 10, 64, 310, 380, "Name", 150, #PB_ListIcon_FullRowSelect | #PB_ListIcon_AlwaysShowSelection | #PB_ListIcon_GridLines)
AddGadgetColumn(#G_ConfigList, 1, "Applications", 150)
ButtonGadget(#G_CfgNew,    10,  452, 100, 28, "New...")
ButtonGadget(#G_CfgEdit,   115, 452, 100, 28, "Edit...")
ButtonGadget(#G_CfgDelete, 220, 452, 100, 28, "Delete")

TextGadget(#G_LblMaps, 335, 44, 495, 18, "Key mappings")
ListIconGadget(#G_MapList, 335, 64, 495, 380, "Keypad key", 100, #PB_ListIcon_FullRowSelect | #PB_ListIcon_AlwaysShowSelection | #PB_ListIcon_GridLines)
AddGadgetColumn(#G_MapList, 1, "Sends", 170)
AddGadgetColumn(#G_MapList, 2, "Description", 200)
ButtonGadget(#G_MapAdd,    335, 452, 100, 28, "Add...")
ButtonGadget(#G_MapEdit,   440, 452, 100, 28, "Edit...")
ButtonGadget(#G_MapRemove, 545, 452, 100, 28, "Remove")

ButtonGadget(#G_Save,       10,  504, 120, 30, "Save all")
ButtonGadget(#G_Reload,     140, 504, 140, 30, "Reload from disk")
ButtonGadget(#G_OpenFolder, 290, 504, 150, 30, "Open config folder")
TextGadget(#G_Hint, 455, 512, 375, 20, "Changes apply immediately. Minimise to hide in the " + #TRAY_NAME + ".")

CreateTrayIcon()

If Not Platform_StartKeyMonitor()
  End
EndIf

AddWindowTimer(#WinMain, #Timer_Status, 300)
RefreshConfigList(0)
UpdateStatus()

Repeat
  ev = WaitWindowEvent()
  If HandleBackgroundEvent(ev) : Continue : EndIf

  Select ev
    Case #PB_Event_CloseWindow
      If EventWindow() = #WinMain
        quit = ConfirmDiscard("Save changes before quitting?")
      EndIf

    Case #PB_Event_MinimizeWindow
      If EventWindow() = #WinMain
        HideWindow(#WinMain, #True)
      EndIf

    Case #PB_Event_SysTray
      Select EventType()
        Case #PB_EventType_LeftDoubleClick, #PB_EventType_LeftClick
          ShowMainWindow()
        Case #PB_EventType_RightClick
          DisplayPopupMenu(#Menu_Tray, WindowID(#WinMain))
      EndSelect

    Case #PB_Event_Menu
      Select EventMenu()
        Case #MI_Show   : ShowMainWindow()
        Case #MI_Toggle : SetEnabled(Bool(Not Enabled))
        Case #MI_Quit
          ShowMainWindow()
          quit = ConfirmDiscard("Save changes before quitting?")
        CompilerIf #PB_Compiler_OS = #PB_OS_MacOS
          Case #PB_Menu_Quit                       ; Cmd+Q / app menu Quit
            ShowMainWindow()
            quit = ConfirmDiscard("Save changes before quitting?")
        CompilerEndIf
      EndSelect

    Case #PB_Event_Gadget
      Select EventGadget()
        Case #G_Enabled
          SetEnabled(GetGadgetState(#G_Enabled))
        Case #G_ConfigList
          If EventType() = #PB_EventType_LeftDoubleClick
            DoEditConfig()
          Else
            RefreshMapList()
          EndIf
        Case #G_MapList
          If EventType() = #PB_EventType_LeftDoubleClick
            DoEditMapping()
          EndIf
        Case #G_CfgNew    : DoNewConfig()
        Case #G_CfgEdit   : DoEditConfig()
        Case #G_CfgDelete : DoDeleteConfig()
        Case #G_MapAdd    : DoAddMapping()
        Case #G_MapEdit   : DoEditMapping()
        Case #G_MapRemove : DoRemoveMapping()
        Case #G_Save      : SaveAll()
        Case #G_Reload
          If Not Dirty Or MessageRequester(#APP_NAME, "Discard unsaved changes and reload from disk?",
                                           #PB_MessageRequester_YesNo) = #PB_MessageRequester_Yes
            LoadAllConfigs()
            SetDirty(#False)
            RefreshConfigList(0)
          EndIf
        Case #G_OpenFolder
          Platform_OpenFolder(ConfigDir)
      EndSelect
  EndSelect
Until quit

Platform_StopKeyMonitor()
RemoveSysTrayIcon(#SysTray)
End

DataSection
  KeyNameData:
  Data.s "Num0", "Num1", "Num2", "Num3", "Num4", "Num5", "Num6", "Num7", "Num8", "Num9"
  Data.s "NumDecimal", "NumAdd", "NumSubtract", "NumMultiply", "NumDivide", "NumEnter"
  Data.s "NumClear", "NumEquals"      ; Mac keypad only
EndDataSection
