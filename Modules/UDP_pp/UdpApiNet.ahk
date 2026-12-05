; ============================================================================
;  UdpApiNet.ahk — адресация и отправка пакетов
; ============================================================================
class UdpApiNet {
    static CopyAddr(addr) {
        c := Buffer(16, 0)
        DllCall("RtlMoveMemory", "Ptr", c.Ptr, "Ptr", addr.Ptr, "Ptr", 16)
        return c
    }

    static Send(sock, addr, text) {
        try {
            raw := Buffer(StrPut(text, "UTF-8"))
            StrPut(text, raw, "UTF-8")
            sendSize := raw.Size - 1
            if (sendSize < 1)
                return

            DllCall("ws2_32\sendto", "Ptr", sock, "Ptr", raw, "Int", sendSize, "Int", 0, "Ptr", addr, "Int", 16, "Int")
        } catch as e {
            if IsSet(Logger)
                Logger.Error("UdpApiNet", "sendto exception: " e.Message)
        }
    }

    static AddrToString(addr) {
        try {
            ipInt := NumGet(addr, 4, "UInt")
            portNet := NumGet(addr, 2, "UShort")
            port := DllCall("ws2_32\ntohs", "UShort", portNet, "UShort")
            ip := DllCall("ws2_32\inet_ntoa", "UInt", ipInt, "AStr")
            if (ip == "")
                ip := "unknown"
            return ip ":" port
        } catch {
            return "unknown"
        }
    }
}