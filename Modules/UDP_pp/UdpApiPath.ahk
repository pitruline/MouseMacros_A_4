; ============================================================================
;  UdpApiPath.ahk — безопасные пути
; ============================================================================
class UdpApiPath {
    static Normalize(path) {
        p := StrReplace(path, "/", "\")
        p := RTrim(p, "\")
        return p
    }

    static Resolve(path) {
        p := Trim(path)
        if (p == "")
            return A_ScriptDir

        p := UdpApiPath.Normalize(p)

        if (InStr(p, ":") == 2 || InStr(p, "\\") == 1)
            return p

        return UdpApiPath.Normalize(A_ScriptDir "\" p)
    }

    static IsLocalAbsolutePath(path) {
        p := UdpApiPath.Normalize(path)
        if (InStr(p, "\\") == 1)
            return false
        if (InStr(p, ":") != 2)
            return false
        return true
    }

    static SafeFileName(fileName) {
        name := Trim(fileName)
        if (name == "")
            return ""

        if InStr(name, "\") || InStr(name, "/") || InStr(name, ":") || InStr(name, "..")
            return ""

        name := StrReplace(name, "*", "_")
        name := StrReplace(name, "?", "_")
        name := StrReplace(name, '"', "_")
        name := StrReplace(name, "<", "_")
        name := StrReplace(name, ">", "_")
        name := StrReplace(name, "|", "_")

        if (name == "" || name == "." || name == "..")
            return ""

        return name
    }

    static IsInsideDir(path, baseDir) {
        p := UdpApiPath.Normalize(path)
        b := UdpApiPath.Normalize(baseDir) "\"

        if (StrLen(p) < StrLen(b))
            return false

        return (InStr(p, b, false) == 1)
    }
}