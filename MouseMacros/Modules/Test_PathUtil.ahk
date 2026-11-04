#Requires AutoHotkey v2.0
#SingleInstance Force
; Проверка PathUtil. Положить рядом с ConfigCore.ahk (в папку скрипта) и запустить.
; Ничего не запускает; на время теста создаёт и удаляет файл __pt_probe.exe в папке скрипта.
#Include ConfigCore.ahk

class T {
    static Out := "", Fail := 0, N := 0
    static Eq(name, got, exp) {
        T.N++
        ok := (got = exp)
        if !ok
            T.Fail++
        T.Out .= (ok ? "OK    " : "FAIL  ") name "`n        получено:   " got . (ok ? "" : "`n        ожидалось:  " exp) "`n"
    }
}

sd := RTrim(A_ScriptDir, "\")
SplitPath(sd, , &parent)
drive := SubStr(sd, 1, 2)
sysRoot := EnvGet("SystemRoot")

T.Eq("Resolve: имя файла",                PathUtil.Resolve("filerun.exe"),               sd "\filerun.exe")
T.Eq("Resolve: scripts\filerun.exe",      PathUtil.Resolve("scripts\filerun.exe"),       sd "\scripts\filerun.exe")
T.Eq("Resolve: слэши /",                  PathUtil.Resolve("scripts/filerun.exe"),       sd "\scripts\filerun.exe")
T.Eq("Resolve: ..\tools\a.exe",           PathUtil.Resolve("..\tools\a.exe"),            parent "\tools\a.exe")
T.Eq("Resolve: \tools\a.exe (от корня диска)", PathUtil.Resolve("\tools\a.exe"),         drive "\tools\a.exe")
T.Eq("Resolve: абсолютный",               PathUtil.Resolve("C:\Windows\notepad.exe"),    "C:\Windows\notepad.exe")
T.Eq("Resolve: UNC",                      PathUtil.Resolve("\\srv\share\a.exe"),         "\\srv\share\a.exe")
T.Eq("Resolve: в кавычках, с пробелом",   PathUtil.Resolve('"scripts\x y.exe"'),         sd "\scripts\x y.exe")
T.Eq("Resolve: пусто = папка скрипта",    PathUtil.Resolve(""),                          sd)
T.Eq("Resolve: %SystemRoot%",             PathUtil.Resolve("%SystemRoot%\notepad.exe"),  sysRoot "\notepad.exe")
T.Eq("Resolve: scripts\..\a.exe",         PathUtil.Resolve("scripts\..\a.exe"),          sd "\a.exe")

T.Eq("ResolveProgram: нет в папке скрипта - как есть", PathUtil.ResolveProgram("notepad.exe"), "notepad.exe")
T.Eq("ResolveProgram: пусто",             PathUtil.ResolveProgram(""),                   "")
T.Eq("ResolveProgram: с папкой",          PathUtil.ResolveProgram("tools\a.exe"),        sd "\tools\a.exe")
probe := sd "\__pt_probe.exe"
FileAppend("", probe)
T.Eq("ResolveProgram: файл лежит в папке скрипта", PathUtil.ResolveProgram("__pt_probe.exe"), probe)
FileDelete(probe)

T.Eq("IsAbsolute C:\x",                   PathUtil.IsAbsolute("C:\x"),                   true)
T.Eq("IsAbsolute scripts\x",              PathUtil.IsAbsolute("scripts\x"),              false)
T.Eq("IsAbsolute UNC",                    PathUtil.IsAbsolute("\\s\x"),                  true)
T.Eq("IsPathLike filerun.exe",            PathUtil.IsPathLike("filerun.exe"),            false)
T.Eq("IsPathLike scripts\x.exe",          PathUtil.IsPathLike("scripts\x.exe"),          true)
T.Eq("IsInside: внутри",                  PathUtil.IsInside(sd "\scripts\a.exe"),        true)
T.Eq("IsInside: снаружи",                 PathUtil.IsInside(parent "\a.exe"),            false)
T.Eq("IsInside: соседняя папка с тем же началом имени", PathUtil.IsInside(sd "_other\a.exe"), false)
T.Eq("RelativeToScript",                  PathUtil.RelativeToScript(sd "\scripts\a.exe"), "scripts\a.exe")
T.Eq("RelativeToScript: снаружи",         PathUtil.RelativeToScript(parent "\a.exe"),    "")

MsgBox("Проверок: " T.N ", провалов: " T.Fail "`n`n" T.Out, "Test_PathUtil", T.Fail ? "Iconx" : "Iconi")
