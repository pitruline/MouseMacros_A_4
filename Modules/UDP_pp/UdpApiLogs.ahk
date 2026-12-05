; ============================================================================
;  UdpApiLogs.ahk — логи, включая скрытый security log
; ============================================================================
class UdpApiLogs {
    static LogDir := A_ScriptDir "\Clients\logs"
    static Initialized := false

    static Init() {
        if UdpApiLogs.Initialized
            return
        UdpApiLogs.Initialized := true
        if !DirExist(UdpApiLogs.LogDir) {
            try DirCreate(UdpApiLogs.LogDir)
        }
    }

    static SecurityPath() {
        return UdpApiLogs.LogDir "\security.log"
    }

    static _RequestsPath(clientName) {
        return UdpApiLogs._GetClientLogDir(clientName) "\requests.log"
    }

    static _ErrorsPath(clientName) {
        return UdpApiLogs._GetClientLogDir(clientName) "\errors.log"
    }

    static _GetClientLogDir(clientName) {
        dir := UdpApiLogs.LogDir "\" clientName
        ; Пишем туда же, откуда читает GET|logs: в log_dir клиента (по умолчанию Clients\<имя>\logs).
        try {
            cl := UdpApiClients.FindByName(clientName)
            if (cl != "")
                dir := UdpApiClients.GetClientLogDir(cl)
        }
        if !DirExist(dir) {
            try DirCreate(dir)
        }
        return dir
    }

    static LogRequest(clientName, command, result) {
        path := UdpApiLogs._RequestsPath(clientName)
        line := FormatTime(, "yyyy-MM-dd HH:mm:ss") " [" clientName "] " command " -> " result "`n"
        UdpApiLogs._AppendWithRotation(path, line)
    }

    static LogError(clientName, errorText, requestId) {
        path := UdpApiLogs._ErrorsPath(clientName)
        line := FormatTime(, "yyyy-MM-dd HH:mm:ss") " [" clientName "] req=" requestId " ERROR: " errorText "`n"
        UdpApiLogs._AppendWithRotation(path, line)
    }

    static LogSecurity(source, reason, extra := "") {
        path := UdpApiLogs.SecurityPath()
        line := FormatTime(, "yyyy-MM-dd HH:mm:ss") " source=" source " reason=" reason
        if (extra != "")
            line .= " " extra
        line .= "`n"
        UdpApiLogs._AppendWithRotation(path, line)
    }

    static LogUnauthorized(port, reason, extra := "") {
        UdpApiLogs.LogSecurity("network", reason, "port=" port " " extra)
    }

    static LogPolicy(clientName, reason, details) {
        UdpApiLogs.LogSecurity("policy", reason, "client=" clientName " " details)
    }

    static _AppendWithRotation(path, line) {
        try {
            maxMb := 10
            if IsSet(UdpApiServerSettings)
                maxMb := UdpApiServerSettings.GetInt("SecurityLogMaxMb", 10)
            maxSize := maxMb * 1024 * 1024
            if FileExist(path) && FileGetSize(path) > maxSize {
                backupPath := path ".old"
                if FileExist(backupPath)
                    FileDelete(backupPath)
                FileMove(path, backupPath)
            }
            FileAppend(line, path, "UTF-8")
        } catch {
        }
    }
}