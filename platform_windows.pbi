; =============================================================================
;  platform_windows.pbi  -  Windows half of Numpad Hotkeys
;  Low-level keyboard hook, SendInput, foreground .exe detection.
;  Included by NumpadHotkeys.pb - do not compile on its own.
; =============================================================================

#MOD_NAME    = "Ctrl"
#TRAY_NAME   = "system tray"
#RUN_EXAMPLE = "notepad.exe"
#PROC_HELP   = "Comma-separated .exe names, e.g. photoshop.exe. Use * to match every app that has no config of its own."

CompilerIf Not Defined(WH_KEYBOARD_LL, #PB_Constant)
  #WH_KEYBOARD_LL = 13
CompilerEndIf
CompilerIf Not Defined(HC_ACTION, #PB_Constant)
  #HC_ACTION = 0
CompilerEndIf

#LLKHF_EXTENDED_        = $01
#KEYEVENTF_EXTENDEDKEY_ = $0001
#KEYEVENTF_KEYUP_       = $0002
#KEYEVENTF_UNICODE_     = $0004
#INPUT_KEYBOARD_        = 1
#PROCESS_QUERY_LIMITED_ = $1000

Structure KBHOOK                 ; KBDLLHOOKSTRUCT
  vkCode.l
  scanCode.l
  flags.l
  time.l
  dwExtraInfo.i
EndStructure

; INPUT (keyboard variant), laid out explicitly: 40 bytes on x64, 28 on x86.
Structure INPUT_
  type.l
  CompilerIf #PB_Compiler_Processor = #PB_Processor_x64
    _pad0.l
  CompilerEndIf
  wVk.u
  wScan.u
  dwFlags.l
  time.l
  CompilerIf #PB_Compiler_Processor = #PB_Processor_x64
    _pad1.l
  CompilerEndIf
  dwExtraInfo.i
  _pad2.q                        ; MOUSEINPUT is the largest union member
EndStructure

Prototype.i ProtoQFPIN(hProcess, dwFlags.l, *lpExeName, *lpdwSize)
Global WinQueryFullProcessImageName.ProtoQFPIN
Global WinHook.i
Global WinOwnPid.l

; ---- keypad detection -------------------------------------------------------

Procedure.s WinNumpadKeyFromEvent(vk.l, flags.l)
  Protected ext = Bool(flags & #LLKHF_EXTENDED_)
  Select vk
    Case $60 To $69 : ProcedureReturn "Num" + Str(vk - $60)
    Case $6E        : ProcedureReturn "NumDecimal"
    Case $6B        : ProcedureReturn "NumAdd"
    Case $6D        : ProcedureReturn "NumSubtract"
    Case $6A        : ProcedureReturn "NumMultiply"
    Case $6F        : ProcedureReturn "NumDivide"
    Case $0D
      If ext : ProcedureReturn "NumEnter" : EndIf
  EndSelect
  ; With NumLock off the keypad sends navigation keys WITHOUT the extended flag
  If Not ext
    Select vk
      Case $2D : ProcedureReturn "Num0"
      Case $23 : ProcedureReturn "Num1"
      Case $28 : ProcedureReturn "Num2"
      Case $22 : ProcedureReturn "Num3"
      Case $25 : ProcedureReturn "Num4"
      Case $0C : ProcedureReturn "Num5"
      Case $27 : ProcedureReturn "Num6"
      Case $24 : ProcedureReturn "Num7"
      Case $26 : ProcedureReturn "Num8"
      Case $21 : ProcedureReturn "Num9"
      Case $2E : ProcedureReturn "NumDecimal"
    EndSelect
  EndIf
  ProcedureReturn ""
EndProcedure

Procedure.i WinKeyboardHook(nCode.i, wParam.i, lParam.i)
  Protected *kb.KBHOOK = lParam, key.s, isDown
  If nCode = #HC_ACTION And *kb\dwExtraInfo <> #INJECT_MARKER
    key = WinNumpadKeyFromEvent(*kb\vkCode, *kb\flags)
    If key <> ""
      isDown = Bool(wParam = #WM_KEYDOWN Or wParam = #WM_SYSKEYDOWN)
      If OnNumpadKey(key, isDown)
        ProcedureReturn 1
      EndIf
    EndIf
  EndIf
  ProcedureReturn CallNextHookEx_(WinHook, nCode, wParam, lParam)
EndProcedure

; ---- lifecycle --------------------------------------------------------------

Procedure Platform_Init()
  Protected lib = OpenLibrary(#PB_Any, "kernel32.dll")
  If lib
    WinQueryFullProcessImageName = GetFunction(lib, "QueryFullProcessImageNameW")
  EndIf
  WinOwnPid = GetCurrentProcessId_()
EndProcedure

Procedure.s Platform_ConfigDir()
  ProcedureReturn GetEnvironmentVariable("APPDATA") + "\NumpadHotkeys\"
EndProcedure

Procedure.i Platform_AcquireSingleInstance()
  CreateMutex_(0, #False, "NumpadHotkeys_SingleInstance_Mutex")
  ProcedureReturn Bool(GetLastError_() <> 183)     ; ERROR_ALREADY_EXISTS
EndProcedure

Procedure.i Platform_StartKeyMonitor()
  WinHook = SetWindowsHookEx_(#WH_KEYBOARD_LL, @WinKeyboardHook(), GetModuleHandle_(0), 0)
  If WinHook = 0
    MessageRequester(#APP_NAME, "Could not install the keyboard hook.", #PB_MessageRequester_Error)
    ProcedureReturn #False
  EndIf
  ProcedureReturn #True
EndProcedure

Procedure Platform_StopKeyMonitor()
  If WinHook : UnhookWindowsHookEx_(WinHook) : WinHook = 0 : EndIf
EndProcedure

; ---- foreground app ---------------------------------------------------------

Procedure.i Platform_ForegroundId()
  ProcedureReturn GetForegroundWindow_()
EndProcedure

Procedure.s WinExeNameFromPid(pid.l)
  Protected result.s, hProc, size.l = 1024
  Protected *buf = AllocateMemory((size + 1) * 2)
  If *buf
    If WinQueryFullProcessImageName
      hProc = OpenProcess_(#PROCESS_QUERY_LIMITED_, #False, pid)
      If hProc
        If WinQueryFullProcessImageName(hProc, 0, *buf, @size)
          result = LCase(GetFilePart(PeekS(*buf, size)))
        EndIf
        CloseHandle_(hProc)
      EndIf
    EndIf
    FreeMemory(*buf)
  EndIf
  ProcedureReturn result
EndProcedure

Procedure.s WinWindowClass(hwnd)
  Protected cls.s = Space(256)
  GetClassName_(hwnd, @cls, 256)
  ProcedureReturn PeekS(@cls)
EndProcedure

Procedure Platform_ForegroundInfo(hwnd.i, *fi.ForegroundInfo)
  Protected pid.l, exe.s
  *fi\IsSelf = #False : *fi\IsShellUi = #False
  *fi\PrimaryId = "" : *fi\FriendlyName = "" : *fi\Display = ""
  ClearList(*fi\Ids())
  If hwnd = 0 : ProcedureReturn : EndIf

  GetWindowThreadProcessId_(hwnd, @pid)
  If pid = WinOwnPid
    *fi\IsSelf = #True
    ProcedureReturn
  EndIf

  exe = WinExeNameFromPid(pid)
  *fi\PrimaryId    = exe
  *fi\FriendlyName = GetFilePart(exe, #PB_FileSystem_NoExtension)
  *fi\Display      = exe
  If exe <> ""
    AddElement(*fi\Ids()) : *fi\Ids() = exe
  EndIf

  Select WinWindowClass(hwnd)
    Case "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "TaskSwitcherWnd",
         "MultitaskingViewFrame", "XamlExplorerHostIslandWindow",
         "ForegroundStaging", "Progman", "WorkerW"
      *fi\IsShellUi = #True
  EndSelect
EndProcedure

; ---- key names -> virtual keys ----------------------------------------------

Procedure.i Platform_ModifierCode(name.s, *ext.Integer)
  Select name
    Case "ctrl", "control", "cmd", "command", "mod" : ProcedureReturn $11
    Case "shift"                                    : ProcedureReturn $10
    Case "alt", "option", "opt"                     : ProcedureReturn $12
    Case "win", "windows", "super"
      *ext\i = #True
      ProcedureReturn $5B
  EndSelect
  ProcedureReturn -1
EndProcedure

Procedure.i Platform_KeyCode(n.s, *ext.Integer)
  Protected vk = -1, num
  *ext\i = #False

  If Len(n) = 1
    Select Asc(n)
      Case 'a' To 'z' : ProcedureReturn Asc(UCase(n))
      Case '0' To '9' : ProcedureReturn Asc(n)
      Default
        vk = VkKeyScan_(Asc(n)) & $FF          ; punctuation: [ ] ; ' / \ ` etc.
        If vk = $FF : vk = -1 : EndIf
        ProcedureReturn vk
    EndSelect
  EndIf

  If Left(n, 1) = "f" And Len(n) <= 3
    num = Val(Mid(n, 2))
    If num >= 1 And num <= 24 And Str(num) = Mid(n, 2)
      ProcedureReturn $6F + num
    EndIf
  EndIf

  Select n
    Case "enter", "return"           : vk = $0D
    Case "tab"                       : vk = $09
    Case "esc", "escape"             : vk = $1B
    Case "space"                     : vk = $20
    Case "backspace", "bksp"         : vk = $08
    Case "pause"                     : vk = $13
    Case "capslock"                  : vk = $14
    Case "plus", "equals"            : vk = $BB
    Case "minus"                     : vk = $BD
    Case "comma"                     : vk = $BC
    Case "period", "dot"             : vk = $BE
    Case "delete", "del"             : vk = $2E : *ext\i = #True
    Case "insert", "ins"             : vk = $2D : *ext\i = #True
    Case "home"                      : vk = $24 : *ext\i = #True
    Case "end"                       : vk = $23 : *ext\i = #True
    Case "pgup", "pageup"            : vk = $21 : *ext\i = #True
    Case "pgdn", "pagedown"          : vk = $22 : *ext\i = #True
    Case "up"                        : vk = $26 : *ext\i = #True
    Case "down"                      : vk = $28 : *ext\i = #True
    Case "left"                      : vk = $25 : *ext\i = #True
    Case "right"                     : vk = $27 : *ext\i = #True
    Case "printscreen", "prtsc"      : vk = $2C : *ext\i = #True
    Case "apps", "menu"              : vk = $5D : *ext\i = #True
    Case "volumeup"                  : vk = $AF : *ext\i = #True
    Case "volumedown"                : vk = $AE : *ext\i = #True
    Case "mute"                      : vk = $AD : *ext\i = #True
    Case "playpause"                 : vk = $B3 : *ext\i = #True
    Case "nexttrack"                 : vk = $B0 : *ext\i = #True
    Case "prevtrack"                 : vk = $B1 : *ext\i = #True
  EndSelect
  ProcedureReturn vk
EndProcedure

; ---- sending ----------------------------------------------------------------

Procedure WinFillKeyInput(*in.INPUT_, vk, ext, up)
  *in\type        = #INPUT_KEYBOARD_
  *in\wVk         = vk
  *in\wScan       = MapVirtualKey_(vk, 0) & $FF
  *in\dwFlags     = 0
  If ext : *in\dwFlags = *in\dwFlags | #KEYEVENTF_EXTENDEDKEY_ : EndIf
  If up  : *in\dwFlags = *in\dwFlags | #KEYEVENTF_KEYUP_       : EndIf
  *in\time        = 0
  *in\dwExtraInfo = #INJECT_MARKER
EndProcedure

Procedure WinFillUnicodeInput(*in.INPUT_, c, up)
  *in\type        = #INPUT_KEYBOARD_
  *in\wVk         = 0
  *in\wScan       = c
  *in\dwFlags     = #KEYEVENTF_UNICODE_
  If up : *in\dwFlags = *in\dwFlags | #KEYEVENTF_KEYUP_ : EndIf
  *in\time        = 0
  *in\dwExtraInfo = #INJECT_MARKER
EndProcedure

Procedure.i Platform_SendChord(List keys.ChordKey())
  Protected n = ListSize(keys()), k = 0
  If n = 0 : ProcedureReturn #False : EndIf
  Protected Dim inp.INPUT_(n * 2)

  ForEach keys()                            ; press in order
    WinFillKeyInput(@inp(k), keys()\code, keys()\ext, #False) : k = k + 1
  Next
  LastElement(keys())                       ; release in reverse
  Repeat
    WinFillKeyInput(@inp(k), keys()\code, keys()\ext, #True) : k = k + 1
  Until PreviousElement(keys()) = 0

  ProcedureReturn Bool(SendInput_(k, @inp(0), SizeOf(INPUT_)) = k)
EndProcedure

Procedure Platform_TypeText(text.s)
  Protected i, n, c, k = 0
  text = RemoveString(text, Chr(13))
  n = Len(text)
  If n = 0 : ProcedureReturn : EndIf
  Protected Dim inp.INPUT_(n * 2)
  For i = 1 To n
    c = Asc(Mid(text, i, 1))
    If c = 10
      WinFillKeyInput(@inp(k), $0D, #False, #False) : k = k + 1
      WinFillKeyInput(@inp(k), $0D, #False, #True)  : k = k + 1
    Else
      WinFillUnicodeInput(@inp(k), c, #False) : k = k + 1
      WinFillUnicodeInput(@inp(k), c, #True)  : k = k + 1
    EndIf
  Next
  SendInput_(k, @inp(0), SizeOf(INPUT_))
EndProcedure

Procedure Platform_Run(target.s)
  RunProgram(target)
EndProcedure

Procedure Platform_OpenFolder(path.s)
  RunProgram("explorer.exe", #DQUOTE$ + path + #DQUOTE$, "")
EndProcedure
