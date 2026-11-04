; ============================================================================
;  UdpApiJson.ahk — безопасный JSON encode/parse
; ============================================================================
class UdpApiJson {
    static Encode(value) {
        return UdpApiJson._Encode(value)
    }

    static _Encode(v) {
        t := Type(v)

        if (t == "String")
            return '"' UdpApiJson.Escape(v) '"'

        if (t == "Integer" || t == "Float")
            return String(v)

        if (v == true)
            return "true"

        if (v == false)
            return "false"

        if (v == "")
            return '""'

        if !IsObject(v)
            return "null"

        objType := Type(v)

        if (objType == "Array") {
            parts := []
            for item in v
                parts.Push(UdpApiJson._Encode(item))
            return "[" StrJoin(parts, ",") "]"
        }

        if (objType == "Map") {
            parts := []
            for k, val in v
                parts.Push('"' UdpApiJson.Escape(String(k)) '":' UdpApiJson._Encode(val))
            return "{" StrJoin(parts, ",") "}"
        }

        if (objType == "Object") {
            parts := []
            try {
                for k, val in v.OwnProps()
                    parts.Push('"' UdpApiJson.Escape(String(k)) '":' UdpApiJson._Encode(val))
            }
            return "{" StrJoin(parts, ",") "}"
        }

        return "{}"
    }

    static Escape(s) {
        out := ""
        Loop Parse, s {
            c := A_LoopField
            if (c == "\")
                out .= "\\"
            else if (c == '"')
                out .= '\"'
            else if (c == "`n")
                out .= "\n"
            else if (c == "`r")
                out .= "\r"
            else if (c == "`t")
                out .= "\t"
            else if (Ord(c) < 32)
                out .= Format("\u{:04x}", Ord(c))
            else
                out .= c
        }
        return out
    }

    static Parse(text) {
        pos := 1
        try {
            return UdpApiJson._ParseValue(text, &pos)
        } catch {
            return ""
        }
    }

    static _ParseValue(text, &pos) {
        UdpApiJson._SkipWhitespace(text, &pos)
        if (pos > StrLen(text))
            throw Error("JSON unexpected end")

        c := SubStr(text, pos, 1)

        if (c == "{")
            return UdpApiJson._ParseObject(text, &pos)

        if (c == "[")
            return UdpApiJson._ParseArray(text, &pos)

        if (c == '"')
            return UdpApiJson._ParseString(text, &pos)

        if (c == "t") {
            if (SubStr(text, pos, 4) == "true") {
                pos += 4
                return true
            }
            throw Error("JSON bad literal")
        }

        if (c == "f") {
            if (SubStr(text, pos, 5) == "false") {
                pos += 5
                return false
            }
            throw Error("JSON bad literal")
        }

        if (c == "n") {
            if (SubStr(text, pos, 4) == "null") {
                pos += 4
                return ""
            }
            throw Error("JSON bad literal")
        }

        return UdpApiJson._ParseNumber(text, &pos)
    }

    static _ParseObject(text, &pos) {
        result := Map()
        pos++ ; {
        UdpApiJson._SkipWhitespace(text, &pos)

        if (SubStr(text, pos, 1) == "}") {
            pos++
            return result
        }

        Loop {
            UdpApiJson._SkipWhitespace(text, &pos)
            key := UdpApiJson._ParseString(text, &pos)
            UdpApiJson._SkipWhitespace(text, &pos)

            if (SubStr(text, pos, 1) != ":")
                throw Error("JSON expected :")

            pos++
            value := UdpApiJson._ParseValue(text, &pos)
            result[key] := value

            UdpApiJson._SkipWhitespace(text, &pos)
            c := SubStr(text, pos, 1)

            if (c == ",") {
                pos++
                continue
            }

            if (c == "}") {
                pos++
                return result
            }

            throw Error("JSON expected , or }")
        }
    }

    static _ParseArray(text, &pos) {
        result := []
        pos++ ; [
        UdpApiJson._SkipWhitespace(text, &pos)

        if (SubStr(text, pos, 1) == "]") {
            pos++
            return result
        }

        Loop {
            value := UdpApiJson._ParseValue(text, &pos)
            result.Push(value)

            UdpApiJson._SkipWhitespace(text, &pos)
            c := SubStr(text, pos, 1)

            if (c == ",") {
                pos++
                continue
            }

            if (c == "]") {
                pos++
                return result
            }

            throw Error("JSON expected , or ]")
        }
    }

    static _ParseString(text, &pos) {
        if (SubStr(text, pos, 1) != '"')
            throw Error("JSON expected string")

        pos++
        out := ""

        Loop {
            if (pos > StrLen(text))
                throw Error("JSON unterminated string")

            c := SubStr(text, pos, 1)

            if (c == '"') {
                pos++
                return out
            }

            if (c == "\") {
                pos++
                e := SubStr(text, pos, 1)
                pos++

                if (e == '"')
                    out .= '"'
                else if (e == "\")
                    out .= "\"
                else if (e == "/")
                    out .= "/"
                else if (e == "b")
                    out .= Chr(8)
                else if (e == "f")
                    out .= Chr(12)
                else if (e == "n")
                    out .= "`n"
                else if (e == "r")
                    out .= "`r"
                else if (e == "t")
                    out .= "`t"
                else if (e == "u") {
                    hex := SubStr(text, pos, 4)
                    pos += 4
                    out .= Chr(Integer("0x" hex))
                } else {
                    throw Error("JSON bad escape")
                }

                continue
            }

            out .= c
            pos++
        }
    }

    static _ParseNumber(text, &pos) {
        rest := SubStr(text, pos)
        if !RegExMatch(rest, "^-?\d+(\.\d+)?([eE][+-]?\d+)?", &m)
            throw Error("JSON bad number")

        numText := m[0]
        pos += StrLen(numText)

        if InStr(numText, ".") || InStr(numText, "e") || InStr(numText, "E")
            return Number(numText)

        return Integer(numText)
    }

    static _SkipWhitespace(text, &pos) {
        while (pos <= StrLen(text)) {
            c := SubStr(text, pos, 1)
            if (c == " " || c == "`t" || c == "`r" || c == "`n")
                pos++
            else
                break
        }
    }
}
