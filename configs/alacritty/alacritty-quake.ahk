#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook true
; =============================================================================
;  Alacritty quake mode - Win+` drops a terminal down from the top of the screen
;  Managed via: github.com/rustamgk/dotfiles (configs/alacritty/)
;
;  Behaves like Windows Terminal's quake window:
;    Win+`            show (and focus) / hide the drop-down terminal
;                     first press starts it: alacritty.exe --config-file quake.toml
;    full width, top edge, HEIGHT_PCT of the monitor the mouse is on
;    no title bar, no taskbar button, not in Alt+Tab; the shell keeps running
;    while hidden (tmux session included)
;
;  Win+` is Windows Terminal's quake key too: while WT runs, this script wins
;  (keyboard hook). To silence WT's binding add to its settings.json actions:
;    { "command": "unbound", "keys": "win+sc(41)" }
;
;  Installed to %APPDATA%\alacritty by scripts/install.sh, with a shortcut in
;  shell:startup so it runs at login.
; =============================================================================

; ---------- Settings ----------------------------------------------------------
global HEIGHT_PCT        := 0.50      ; WT quake = half the screen; kitty on the Mac ~65%
global HIDE_ON_FOCUS_LOSS := false    ; true = hide when you click elsewhere (kitty-style)
global ALWAYS_ON_TOP     := false
global TITLE             := "alacritty-quake"   ; must match window.title in quake.toml
global CONFIG            := A_ScriptDir "\quake.toml"
global ALACRITTY         := FindAlacritty()

; ---------- Hotkeys -----------------------------------------------------------
#SC029::ToggleQuake()          ; Win + key left of 1 (` / ~), any keyboard layout
^!+F11::Reload                 ; Ctrl+Alt+Shift+F11: reload after editing settings

if HIDE_ON_FOCUS_LOSS
    SetTimer HideIfUnfocused, 250

; ---------- Implementation ----------------------------------------------------
QuakeWindow() {
    DetectHiddenWindows true
    return WinExist(TITLE " ahk_exe alacritty.exe")
}

ToggleQuake() {
    hwnd := QuakeWindow()
    if !hwnd {
        Launch()
        return
    }
    DetectHiddenWindows true
    visible := WinGetStyle(hwnd) & 0x10000000          ; WS_VISIBLE
    if visible && WinActive(hwnd) {
        WinHide hwnd
        return
    }
    ShowQuake(hwnd)
}

Launch() {
    if !FileExist(ALACRITTY) {
        MsgBox "alacritty.exe not found.`nInstall it: winget install Alacritty.Alacritty", "alacritty-quake", "Icon!"
        return
    }
    Run '"' ALACRITTY '" --config-file "' CONFIG '"', , "Hide"
    DetectHiddenWindows true
    hwnd := WinWait(TITLE " ahk_exe alacritty.exe", , 10)
    if !hwnd {
        MsgBox "The quake window did not appear. Check " CONFIG, "alacritty-quake", "Icon!"
        return
    }
    ; Tool window = no taskbar button, not in Alt+Tab (must be set while hidden)
    WinHide hwnd
    WinSetExStyle "+0x80", hwnd                        ; WS_EX_TOOLWINDOW
    WinSetExStyle "-0x40000", hwnd                     ; WS_EX_APPWINDOW
    ShowQuake(hwnd)
}

ShowQuake(hwnd) {
    x := 0, y := 0, w := 0, h := 0
    WorkAreaUnderMouse(&x, &y, &w, &h)
    DetectHiddenWindows true
    WinMove x, y, w, Round(h * HEIGHT_PCT), hwnd
    WinSetAlwaysOnTop ALWAYS_ON_TOP, hwnd
    WinShow hwnd
    WinActivate hwnd
}

HideIfUnfocused() {
    hwnd := QuakeWindow()
    if hwnd && (WinGetStyle(hwnd) & 0x10000000) && !WinActive(hwnd)
        WinHide hwnd
}

; Work area (screen minus taskbar) of the monitor the mouse pointer is on.
WorkAreaUnderMouse(&x, &y, &w, &h) {
    CoordMode "Mouse", "Screen"
    MouseGetPos &mx, &my
    Loop MonitorGetCount() {
        MonitorGet A_Index, &l, &t, &r, &b
        if (mx >= l && mx < r && my >= t && my < b) {
            MonitorGetWorkArea A_Index, &l, &t, &r, &b
            x := l, y := t, w := r - l, h := b - t
            return
        }
    }
    MonitorGetWorkArea MonitorGetPrimary(), &l, &t, &r, &b
    x := l, y := t, w := r - l, h := b - t
}

FindAlacritty() {
    for p in [A_ProgramFiles "\Alacritty\alacritty.exe"
            , EnvGet("LOCALAPPDATA") "\Microsoft\WinGet\Links\alacritty.exe"
            , EnvGet("USERPROFILE") "\scoop\shims\alacritty.exe"] {
        if FileExist(p)
            return p
    }
    return "alacritty.exe"
}
