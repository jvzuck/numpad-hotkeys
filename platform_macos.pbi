; =============================================================================
;  platform_macos.pbi  -  macOS half of Numpad Hotkeys
;  CGEventTap for the keypad, CGEventPost for hotkeys, NSWorkspace for the
;  frontmost app. Included by NumpadHotkeys.pb - do not compile on its own.
;
;  macOS needs permission before any app can watch or send keystrokes:
;    System Settings > Privacy & Security > Accessibility      (required)
;    System Settings > Privacy & Security > Input Monitoring   (if asked)
;  Grant it to the compiled NumpadHotkeys.app, then quit and reopen the app.
; =============================================================================

#MOD_NAME    = "Cmd"
#TRAY_NAME   = "menu bar"
#RUN_EXAMPLE = "Zoom.us"
#PROC_HELP   = "Comma-separated bundle IDs or app names, e.g. us.zoom.xos or zoom.us. Use * to match every app that has no config of its own."

; CoreGraphics / HIServices / CoreFoundation
ImportC "-framework ApplicationServices"
  CGEventTapCreate(tap.l, place.l, options.l, eventsOfInterest.q, *callback, *userInfo)
  CGEventTapEnable(tap, enable.b)
  CGEventGetIntegerValueField.q(event, field.l)
  CGEventSetIntegerValueField(event, field.l, value.q)
  CGEventSetFlags(event, flags.q)
  CGEventCreateKeyboardEvent(source, virtualKey.u, keyDown.b)
  CGEventKeyboardSetUnicodeString(event, stringLength.i, *unicodeString)
  CGEventPost(tap.l, event)
  CGEventSourceCreate(stateID.l)
  AXIsProcessTrustedWithOptions.b(options)
  CFMachPortCreateRunLoopSource(allocator, port, order.i)
  CFRunLoopGetMain()
  CFRunLoopAddSource(rl, source, mode)
  CFRunLoopRemoveSource(rl, source, mode)
  CFRelease(cf)
EndImport

ImportC ""
  dlsym(handle, symbol.p-utf8)
EndImport

#kCGHIDEventTap            = 0
#kCGSessionEventTap        = 1
#kCGHeadInsertEventTap     = 0
#kCGEventTapOptionDefault  = 0
#kCGEventKeyDown           = 10
#kCGEventKeyUp             = 11
#kCGEventTapDisabledByTimeout   = -2   ; $FFFFFFFE as a signed long
#kCGEventTapDisabledByUserInput = -1   ; $FFFFFFFF
#kCGKeyboardEventKeycode   = 9
#kCGEventSourceUserData    = 42
#kCGEventSourceStateCombinedSessionState = 0

#kFlagShift   = $20000
#kFlagControl = $40000
#kFlagOption  = $80000
#kFlagCommand = $100000

; modifier key codes
#kVK_Command = $37
#kVK_Shift   = $38
#kVK_Option  = $3A
#kVK_Control = $3B

Global MacTap.i, MacTapSource.i, MacRunLoopMode.i, MacEventSource.i
Global MacOwnPid.i
Global NewMap MacKeys.i()

; ---- small Cocoa helpers ----------------------------------------------------

Procedure.s MacNSStr(ns)
  Protected *utf8
  If ns
    *utf8 = CocoaMessage(0, ns, "UTF8String")
    If *utf8
      ProcedureReturn PeekS(*utf8, -1, #PB_UTF8)
    EndIf
  EndIf
  ProcedureReturn ""
EndProcedure

Procedure.i MacCommonModes()
  ; kCFRunLoopCommonModes is a global CFStringRef; fetch its value by symbol.
  Protected *p = dlsym(-2, "kCFRunLoopCommonModes")     ; -2 = RTLD_DEFAULT
  If *p
    ProcedureReturn PeekI(*p)
  EndIf
  ; fallback: CFRunLoop compares mode names by value, so an equal string works
  ProcedureReturn CocoaMessage(0, 0, "NSString stringWithString:$", @"kCFRunLoopCommonModes")
EndProcedure

; ---- keypad detection -------------------------------------------------------

Procedure.s MacNumpadKey(code)
  Select code
    Case $52 : ProcedureReturn "Num0"
    Case $53 : ProcedureReturn "Num1"
    Case $54 : ProcedureReturn "Num2"
    Case $55 : ProcedureReturn "Num3"
    Case $56 : ProcedureReturn "Num4"
    Case $57 : ProcedureReturn "Num5"
    Case $58 : ProcedureReturn "Num6"
    Case $59 : ProcedureReturn "Num7"
    Case $5B : ProcedureReturn "Num8"
    Case $5C : ProcedureReturn "Num9"
    Case $41 : ProcedureReturn "NumDecimal"
    Case $45 : ProcedureReturn "NumAdd"
    Case $4E : ProcedureReturn "NumSubtract"
    Case $43 : ProcedureReturn "NumMultiply"
    Case $4B : ProcedureReturn "NumDivide"
    Case $4C : ProcedureReturn "NumEnter"
    Case $47 : ProcedureReturn "NumClear"
    Case $51 : ProcedureReturn "NumEquals"
  EndSelect
  ProcedureReturn ""
EndProcedure

ProcedureC.i MacTapCallback(proxy.i, type.l, event.i, refcon.i)
  Protected key.s
  Select type
    Case #kCGEventTapDisabledByTimeout, #kCGEventTapDisabledByUserInput
      ; macOS switches a tap off if it is ever too slow; switch it back on
      If MacTap : CGEventTapEnable(MacTap, #True) : EndIf
    Case #kCGEventKeyDown, #kCGEventKeyUp
      If CGEventGetIntegerValueField(event, #kCGEventSourceUserData) <> #INJECT_MARKER
        key = MacNumpadKey(CGEventGetIntegerValueField(event, #kCGKeyboardEventKeycode))
        If key <> ""
          If OnNumpadKey(key, Bool(type = #kCGEventKeyDown))
            ProcedureReturn 0          ; NULL = swallow the event
          EndIf
        EndIf
      EndIf
  EndSelect
  ProcedureReturn event
EndProcedure

; ---- key-name table (US layout key positions) -------------------------------

Procedure MacBuildKeyTable()
  Protected name.s, code.l
  Restore MacKeyData
  Repeat
    Read.s name
    If name = "" : Break : EndIf
    Read.l code
    MacKeys(name) = code
  ForEver
EndProcedure

; ---- lifecycle --------------------------------------------------------------

Procedure Platform_Init()
  MacOwnPid      = CocoaMessage(0, CocoaMessage(0, 0, "NSProcessInfo processInfo"), "processIdentifier") & $FFFFFFFF
  MacEventSource = CGEventSourceCreate(#kCGEventSourceStateCombinedSessionState)
  MacBuildKeyTable()
EndProcedure

Procedure.s Platform_ConfigDir()
  ProcedureReturn GetHomeDirectory() + "Library/Application Support/NumpadHotkeys/"
EndProcedure

Procedure.i Platform_AcquireSingleInstance()
  Protected myPath.s, apps, count, i, app, url, pid
  myPath = MacNSStr(CocoaMessage(0, CocoaMessage(0, 0, "NSBundle mainBundle"), "executablePath"))
  If myPath = "" : ProcedureReturn #True : EndIf
  apps  = CocoaMessage(0, CocoaMessage(0, 0, "NSWorkspace sharedWorkspace"), "runningApplications")
  count = CocoaMessage(0, apps, "count")
  For i = 0 To count - 1
    app = CocoaMessage(0, apps, "objectAtIndex:", i)
    If app
      pid = CocoaMessage(0, app, "processIdentifier") & $FFFFFFFF
      If pid <> MacOwnPid
        url = CocoaMessage(0, app, "executableURL")
        If url And MacNSStr(CocoaMessage(0, url, "path")) = myPath
          ProcedureReturn #False
        EndIf
      EndIf
    EndIf
  Next
  ProcedureReturn #True
EndProcedure

Procedure.i Platform_StartKeyMonitor()
  Protected options, mask.q

  ; Ask macOS to show the Accessibility permission prompt if not yet granted
  options = CocoaMessage(0, 0, "NSDictionary dictionaryWithObject:", CocoaMessage(0, 0, "NSNumber numberWithBool:", #YES),
                         "forKey:$", @"AXTrustedCheckOptionPrompt")
  AXIsProcessTrustedWithOptions(options)

  mask = (1 << #kCGEventKeyDown) | (1 << #kCGEventKeyUp)
  MacTap = CGEventTapCreate(#kCGSessionEventTap, #kCGHeadInsertEventTap, #kCGEventTapOptionDefault,
                            mask, @MacTapCallback(), 0)
  If MacTap = 0
    MessageRequester(#APP_NAME,
                     "macOS hasn't given " + #APP_NAME + " permission to watch the keyboard yet." + #LF$ + #LF$ +
                     "Open System Settings > Privacy & Security > Accessibility, switch " + #APP_NAME +
                     " on (also under Input Monitoring if it's listed), then quit and reopen the app.",
                     #PB_MessageRequester_Warning)
    ProcedureReturn #False
  EndIf

  MacRunLoopMode = MacCommonModes()
  MacTapSource   = CFMachPortCreateRunLoopSource(0, MacTap, 0)
  CFRunLoopAddSource(CFRunLoopGetMain(), MacTapSource, MacRunLoopMode)
  CGEventTapEnable(MacTap, #True)
  ProcedureReturn #True
EndProcedure

Procedure Platform_StopKeyMonitor()
  If MacTap
    CGEventTapEnable(MacTap, #False)
    If MacTapSource
      CFRunLoopRemoveSource(CFRunLoopGetMain(), MacTapSource, MacRunLoopMode)
      CFRelease(MacTapSource)
      MacTapSource = 0
    EndIf
    CFRelease(MacTap)
    MacTap = 0
  EndIf
EndProcedure

; ---- foreground app ---------------------------------------------------------

Procedure.i Platform_ForegroundId()
  Protected app = CocoaMessage(0, CocoaMessage(0, 0, "NSWorkspace sharedWorkspace"), "frontmostApplication")
  If app
    ProcedureReturn CocoaMessage(0, app, "processIdentifier") & $FFFFFFFF
  EndIf
  ProcedureReturn 0
EndProcedure

Procedure MacAddId(*fi.ForegroundInfo, id.s)
  id = LCase(Trim(id))
  If id = "" : ProcedureReturn : EndIf
  ForEach *fi\Ids()
    If *fi\Ids() = id : ProcedureReturn : EndIf
  Next
  LastElement(*fi\Ids())
  AddElement(*fi\Ids())
  *fi\Ids() = id
EndProcedure

Procedure Platform_ForegroundInfo(pid.i, *fi.ForegroundInfo)
  Protected app, url, bundle.s, name.s, exe.s
  *fi\IsSelf = #False : *fi\IsShellUi = #False
  *fi\PrimaryId = "" : *fi\FriendlyName = "" : *fi\Display = ""
  ClearList(*fi\Ids())
  If pid = 0 : ProcedureReturn : EndIf
  If pid = MacOwnPid
    *fi\IsSelf = #True
    ProcedureReturn
  EndIf

  app = CocoaMessage(0, 0, "NSRunningApplication runningApplicationWithProcessIdentifier:", pid)
  If app = 0 : ProcedureReturn : EndIf

  bundle = LCase(MacNSStr(CocoaMessage(0, app, "bundleIdentifier")))
  name   = MacNSStr(CocoaMessage(0, app, "localizedName"))
  url    = CocoaMessage(0, app, "executableURL")
  If url
    exe = MacNSStr(CocoaMessage(0, url, "lastPathComponent"))
  EndIf

  MacAddId(*fi, bundle)          ; e.g. us.zoom.xos
  MacAddId(*fi, name)            ; e.g. zoom.us
  MacAddId(*fi, exe)

  If bundle <> ""
    *fi\PrimaryId = bundle
  Else
    *fi\PrimaryId = LCase(name)
  EndIf
  *fi\FriendlyName = name
  If bundle <> ""
    *fi\Display = name + " (" + bundle + ")"
  Else
    *fi\Display = name
  EndIf

  Select bundle
    Case "com.apple.dock", "com.apple.loginwindow", "com.apple.controlcenter",
         "com.apple.notificationcenterui", "com.apple.systemuiserver", "com.apple.spotlight"
      *fi\IsShellUi = #True
  EndSelect
EndProcedure

; ---- key names -> key codes -------------------------------------------------

Procedure.i Platform_ModifierCode(name.s, *ext.Integer)
  Select name
    Case "cmd", "command", "mod", "win", "windows", "super" : ProcedureReturn #kVK_Command
    Case "shift"                                            : ProcedureReturn #kVK_Shift
    Case "option", "opt", "alt"                             : ProcedureReturn #kVK_Option
    Case "ctrl", "control"                                  : ProcedureReturn #kVK_Control
  EndSelect
  ProcedureReturn -1
EndProcedure

Procedure.i Platform_KeyCode(n.s, *ext.Integer)
  *ext\i = #False
  If FindMapElement(MacKeys(), n)
    ProcedureReturn MacKeys()
  EndIf
  ProcedureReturn -1
EndProcedure

; ---- sending ----------------------------------------------------------------

Procedure.q MacFlagFor(code)
  Select code
    Case #kVK_Command : ProcedureReturn #kFlagCommand
    Case #kVK_Shift   : ProcedureReturn #kFlagShift
    Case #kVK_Option  : ProcedureReturn #kFlagOption
    Case #kVK_Control : ProcedureReturn #kFlagControl
  EndSelect
  ProcedureReturn 0
EndProcedure

Procedure MacPostKey(code, down, flags.q)
  Protected ev = CGEventCreateKeyboardEvent(MacEventSource, code, down)
  If ev
    CGEventSetFlags(ev, flags)
    CGEventSetIntegerValueField(ev, #kCGEventSourceUserData, #INJECT_MARKER)
    CGEventPost(#kCGHIDEventTap, ev)
    CFRelease(ev)
  EndIf
EndProcedure

Procedure.i Platform_SendChord(List keys.ChordKey())
  Protected flags.q = 0
  If ListSize(keys()) = 0 : ProcedureReturn #False : EndIf

  ; press modifiers (building up the flag mask), then tap the main key
  ForEach keys()
    If keys()\isMod
      flags = flags | MacFlagFor(keys()\code)
      MacPostKey(keys()\code, #True, flags)
    Else
      MacPostKey(keys()\code, #True, flags)
      MacPostKey(keys()\code, #False, flags)
    EndIf
  Next

  ; release modifiers in reverse order
  LastElement(keys())
  Repeat
    If keys()\isMod
      flags = flags & ~MacFlagFor(keys()\code)
      MacPostKey(keys()\code, #False, flags)
    EndIf
  Until PreviousElement(keys()) = 0
  ProcedureReturn #True
EndProcedure

Procedure Platform_TypeText(text.s)
  Protected i, ev, ch.u
  text = RemoveString(text, Chr(13))
  For i = 1 To Len(text)
    ch = Asc(Mid(text, i, 1))
    If ch = 10
      MacPostKey($24, #True, 0)                 ; Return
      MacPostKey($24, #False, 0)
    Else
      ev = CGEventCreateKeyboardEvent(MacEventSource, 0, #True)
      If ev
        CGEventSetFlags(ev, 0)
        CGEventKeyboardSetUnicodeString(ev, 1, @ch)
        CGEventSetIntegerValueField(ev, #kCGEventSourceUserData, #INJECT_MARKER)
        CGEventPost(#kCGHIDEventTap, ev)
        CFRelease(ev)
      EndIf
      ev = CGEventCreateKeyboardEvent(MacEventSource, 0, #False)
      If ev
        CGEventSetFlags(ev, 0)
        CGEventKeyboardSetUnicodeString(ev, 1, @ch)
        CGEventSetIntegerValueField(ev, #kCGEventSourceUserData, #INJECT_MARKER)
        CGEventPost(#kCGHIDEventTap, ev)
        CFRelease(ev)
      EndIf
    EndIf
  Next
EndProcedure

Procedure Platform_Run(target.s)
  ; URLs, paths and files go straight to "open"; a bare name opens that app
  If FindString(target, "://") Or Left(target, 1) = "/" Or Left(target, 1) = "~"
    RunProgram("open", #DQUOTE$ + target + #DQUOTE$, "")
  Else
    RunProgram("open", "-a " + #DQUOTE$ + target + #DQUOTE$, "")
  EndIf
EndProcedure

Procedure Platform_OpenFolder(path.s)
  RunProgram("open", #DQUOTE$ + path + #DQUOTE$, "")
EndProcedure

; ---- macOS virtual key codes (kVK_*), keyed by the names used in "send" -----

DataSection
  MacKeyData:
  Data.s "a" : Data.l $00
  Data.s "s" : Data.l $01
  Data.s "d" : Data.l $02
  Data.s "f" : Data.l $03
  Data.s "h" : Data.l $04
  Data.s "g" : Data.l $05
  Data.s "z" : Data.l $06
  Data.s "x" : Data.l $07
  Data.s "c" : Data.l $08
  Data.s "v" : Data.l $09
  Data.s "b" : Data.l $0B
  Data.s "q" : Data.l $0C
  Data.s "w" : Data.l $0D
  Data.s "e" : Data.l $0E
  Data.s "r" : Data.l $0F
  Data.s "y" : Data.l $10
  Data.s "t" : Data.l $11
  Data.s "o" : Data.l $1F
  Data.s "u" : Data.l $20
  Data.s "i" : Data.l $22
  Data.s "p" : Data.l $23
  Data.s "l" : Data.l $25
  Data.s "j" : Data.l $26
  Data.s "k" : Data.l $28
  Data.s "n" : Data.l $2D
  Data.s "m" : Data.l $2E
  Data.s "1" : Data.l $12
  Data.s "2" : Data.l $13
  Data.s "3" : Data.l $14
  Data.s "4" : Data.l $15
  Data.s "5" : Data.l $17
  Data.s "6" : Data.l $16
  Data.s "7" : Data.l $1A
  Data.s "8" : Data.l $1C
  Data.s "9" : Data.l $19
  Data.s "0" : Data.l $1D
  Data.s "=" : Data.l $18
  Data.s "equals" : Data.l $18
  Data.s "plus"   : Data.l $18
  Data.s "-" : Data.l $1B
  Data.s "minus"  : Data.l $1B
  Data.s "]" : Data.l $1E
  Data.s "rightbracket" : Data.l $1E
  Data.s "[" : Data.l $21
  Data.s "leftbracket"  : Data.l $21
  Data.s "'" : Data.l $27
  Data.s "quote"  : Data.l $27
  Data.s ";" : Data.l $29
  Data.s "semicolon" : Data.l $29
  Data.s "\" : Data.l $2A
  Data.s "backslash" : Data.l $2A
  Data.s "," : Data.l $2B
  Data.s "comma"  : Data.l $2B
  Data.s "/" : Data.l $2C
  Data.s "slash"  : Data.l $2C
  Data.s "." : Data.l $2F
  Data.s "period" : Data.l $2F
  Data.s "dot"    : Data.l $2F
  Data.s "`" : Data.l $32
  Data.s "grave"  : Data.l $32
  Data.s "return" : Data.l $24
  Data.s "enter"  : Data.l $24
  Data.s "tab"    : Data.l $30
  Data.s "space"  : Data.l $31
  Data.s "backspace" : Data.l $33
  Data.s "bksp"   : Data.l $33
  Data.s "esc"    : Data.l $35
  Data.s "escape" : Data.l $35
  Data.s "capslock" : Data.l $39
  Data.s "delete" : Data.l $75       ; forward delete (same meaning as Windows "Delete")
  Data.s "del"    : Data.l $75
  Data.s "help"   : Data.l $72
  Data.s "insert" : Data.l $72
  Data.s "home"   : Data.l $73
  Data.s "end"    : Data.l $77
  Data.s "pgup"   : Data.l $74
  Data.s "pageup" : Data.l $74
  Data.s "pgdn"   : Data.l $79
  Data.s "pagedown" : Data.l $79
  Data.s "left"   : Data.l $7B
  Data.s "right"  : Data.l $7C
  Data.s "down"   : Data.l $7D
  Data.s "up"     : Data.l $7E
  Data.s "f1"  : Data.l $7A
  Data.s "f2"  : Data.l $78
  Data.s "f3"  : Data.l $63
  Data.s "f4"  : Data.l $76
  Data.s "f5"  : Data.l $60
  Data.s "f6"  : Data.l $61
  Data.s "f7"  : Data.l $62
  Data.s "f8"  : Data.l $64
  Data.s "f9"  : Data.l $65
  Data.s "f10" : Data.l $6D
  Data.s "f11" : Data.l $67
  Data.s "f12" : Data.l $6F
  Data.s "f13" : Data.l $69
  Data.s "f14" : Data.l $6B
  Data.s "f15" : Data.l $71
  Data.s "f16" : Data.l $6A
  Data.s "f17" : Data.l $40
  Data.s "f18" : Data.l $4F
  Data.s "f19" : Data.l $50
  Data.s "f20" : Data.l $5A
  Data.s ""
EndDataSection
