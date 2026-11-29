#Requires AutoHotkey v2.0
#SingleInstance Force
; ─────────────────────────────────────────────────────────────────────────────
; 非终端窗口里：Win + a/c/t/v/w/x  →  Ctrl + a/c/t/v/w/x
; 终端窗口里不映射，Win 组合键保持系统原本的行为。
;
; 条件写在 #HotIf 里，而不是在每个热键内部判断：条件不成立时 AHK 根本不拦截
; 按键，事件原样交给系统，所以终端里 Win+T（任务栏）、Win+V（剪贴板历史）、
; Win+X（快捷链接菜单）等仍然照常工作。
;
; 要让某个终端被认出来，用 AutoHotkey 自带的 Window Spy 看该窗口的「类名」
; (Class) 或「进程名」(Process)，以小写形式加进下面两个名单。
; ─────────────────────────────────────────────────────────────────────────────

; 窗口类名，全部小写。终端窗口的类名是固定的，和标签页里跑的是什么程序无关，
; 所以类比进程名更可靠。
TerminalClasses := [
    "cascadia_hosting_window_class", ; Windows Terminal（含里面的 WSL 标签页）
    "consolewindowclass",            ; conhost 的经典控制台窗口：cmd / powershell / wsl
    "pseudoconsolewindow",           ; conhost 为隐藏控制台的程序建的窗口
    "virtualconsole",                ; ConEmu / Cmder
    "mintty",                        ; Git Bash / Cygwin / MSYS2
    "org.wezfurlong.wezterm",        ; WezTerm
    "zed::window",                   ; herdr-app（Zed 派生，窗口类名还是 Zed 的；Zed 本体同名）
]

; 进程名，全部小写，带 .exe。类名没覆盖到的终端靠它。
; cmd.exe / powershell.exe / pwsh.exe / wsl.exe 不用写：它们的窗口归 conhost，
; 已经由 consolewindowclass 盖住了；写进来反而会误伤「用 powershell.exe 起的 GUI
; 程序」这类情况。
TerminalProcesses := [
    "windowsterminal.exe",
    "windowsterminalpreview.exe",
    "openconsole.exe",
    "conhost.exe",
    "conemu.exe",
    "conemu64.exe",
    "mintty.exe",
    "herdr-app.exe",
    "herdr-core.exe", ; herdr 的后端，窗口不归它，但它是同一个终端程序的一部分
    "wezterm-gui.exe",
    "wezterm.exe",
    "alacritty.exe",
    "kitty.exe",   ; kitty / KiTTY
    "putty.exe",
    "tabby.exe",
    "hyper.exe",
    "termius.exe",
    "xshell.exe",
    "securecrt.exe",
]

#HotIf !IsTerminalWindow()

#a::SendCtrl("a")
#c::SendCtrl("c")
#t::SendCtrl("t")
#v::SendCtrl("v")
#w::SendCtrl("w")
#x::SendCtrl("x")

#HotIf

SendCtrl(key) {
    ; Send 默认不是 Blind 模式：它会先把「当前热键用到的 Win」逻辑松开，送完
    ; Ctrl+<key> 之后再按回去。所以不会变成 Win+Ctrl+<key>，也不会留下卡住的
    ; Win；{Blind} 会保留按着的 Win，这里不能用。
    SendInput "^" key
}

; 窗口 hwnd 是不是终端。不传 hwnd 就是当前活动窗口；带参数是为了能用一段
; 诊断脚本把所有窗口跑一遍验证名单（真实使用时都是不带参数）。
IsTerminalWindow(hwnd := 0) {
    if !hwnd
        hwnd := WinExist("A")
    if !hwnd
        return false

    try
        cls := WinGetClass(hwnd)
    catch
        return false
    if InList(TerminalClasses, StrLower(cls))
        return true

    try
        proc := WinGetProcessName(hwnd)
    catch
        return false
    return InList(TerminalProcesses, StrLower(proc))
}

InList(list, value) {
    for item in list
        if (item = value)
            return true
    return false
}
