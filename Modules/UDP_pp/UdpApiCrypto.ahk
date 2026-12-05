; ============================================================================
;  UdpApiCrypto.ahk — мастер-ключ, AES-256-CBC, PBKDF2, HMAC, DPAPI
; ============================================================================
class UdpApiCrypto {
    static FilePath := A_ScriptDir "\Clients\clients.bin"
    static CachedKey := Buffer(0)
    static CachedSalt := Buffer(0)
    static CachedIterations := 100000
    static HasCached := false
    static LastError := ""

    ; ------------------------------------------------------------------------
    ; Диагностика
    ; ------------------------------------------------------------------------
    static _LogPath() {
        return A_ScriptDir "\Clients\logs\crypto.log"
    }

    static _Log(msg) {
        try {
            dir := A_ScriptDir "\Clients\logs"
            if !DirExist(dir) {
                try DirCreate(dir)
            }
            path := UdpApiCrypto._LogPath()
            if FileExist(path) && FileGetSize(path) > (5 * 1024 * 1024) {
                try FileMove(path, path ".old", 1)
            }
            line := FormatTime(, "yyyy-MM-dd HH:mm:ss") " " msg "`n"
            FileAppend(line, path, "UTF-8")
        } catch {
        }
        if IsSet(Logger) {
            try Logger.Error("UdpApiCrypto", msg)
        }
    }

    static _Nt(res) {
        return Format("0x{:08X}", res & 0xFFFFFFFF)
    }

    ; ------------------------------------------------------------------------
    ; Состояние файла
    ; ------------------------------------------------------------------------
    static GetFileState() {
        if !FileExist(UdpApiCrypto.FilePath)
            return "none"
        try {
            buf := UdpApiCrypto._ReadBuffer(UdpApiCrypto.FilePath)
            if (buf.Size < 4)
                return "unsupported"
            if (NumGet(buf, 0, "UChar") == 0x4D && NumGet(buf, 1, "UChar") == 0x4D
                && NumGet(buf, 2, "UChar") == 0x43 && NumGet(buf, 3, "UChar") == 0x42)
                return "mmcb"
            return "unsupported"
        } catch {
            return "unsupported"
        }
    }

    ; ------------------------------------------------------------------------
    ; Разблокировка
    ; ------------------------------------------------------------------------
    static TryUnlockFile(password) {
        UdpApiCrypto.LastError := ""
        state := UdpApiCrypto.GetFileState()
        if (state != "mmcb") {
            UdpApiCrypto.LastError := "file_state=" state
            UdpApiCrypto._Log("TryUnlockFile: " UdpApiCrypto.LastError)
            return ""
        }
        try {
            raw := UdpApiCrypto._ReadBuffer(UdpApiCrypto.FilePath)
            if (raw.Size < 96) {
                UdpApiCrypto.LastError := "file_too_small"
                UdpApiCrypto._Log("TryUnlockFile: " UdpApiCrypto.LastError)
                return ""
            }
            pre := UdpApiCrypto._CopyPart(raw, 0, 64)
            salt := UdpApiCrypto._CopyPart(raw, 12, 32)
            iv := UdpApiCrypto._CopyPart(raw, 44, 16)
            iterations := NumGet(raw, 60, "UInt")
            storedHmac := UdpApiCrypto._CopyPart(raw, 64, 32)
            dpapiBlob := UdpApiCrypto._CopyPart(raw, 96, raw.Size - 96)

            if (iterations <= 0) {
                UdpApiCrypto.LastError := "bad_iterations"
                UdpApiCrypto._Log("TryUnlockFile: " UdpApiCrypto.LastError)
                return ""
            }

            key := UdpApiCrypto.DeriveKey(password, salt, iterations)
            if !IsObject(key) {
                if (UdpApiCrypto.LastError == "")
                    UdpApiCrypto.LastError := "derive_failed"
                UdpApiCrypto._Log("TryUnlockFile: derive_failed")
                return ""
            }

            macData := UdpApiCrypto._Concat(pre, dpapiBlob)
            calcHmac := UdpApiCrypto._HmacSha256(key.Ptr + 32, 32, macData)
            if !IsObject(calcHmac) {
                UdpApiCrypto.LastError := "hmac_failed"
                UdpApiCrypto._Log("TryUnlockFile: hmac_failed")
                return ""
            }
            if !UdpApiCrypto._BufferEqual(calcHmac, storedHmac) {
                UdpApiCrypto.LastError := "hmac_mismatch"
                UdpApiCrypto._Log("TryUnlockFile: hmac_mismatch")
                return ""
            }

            cipher := UdpApiCrypto._DpapiUnprotect(dpapiBlob)
            if (cipher.Size == 0) {
                UdpApiCrypto.LastError := "dpapi_failed"
                UdpApiCrypto._Log("TryUnlockFile: dpapi_failed")
                return ""
            }

            plain := UdpApiCrypto._AesCrypt(key.Ptr, iv, cipher, false)
            if !IsObject(plain) {
                if (UdpApiCrypto.LastError == "")
                    UdpApiCrypto.LastError := "aes_failed"
                UdpApiCrypto._Log("TryUnlockFile: aes_failed")
                return ""
            }

            UdpApiCrypto.CachedKey := key
            UdpApiCrypto.CachedSalt := salt
            UdpApiCrypto.CachedIterations := iterations
            UdpApiCrypto.HasCached := true
            return StrGet(plain, "UTF-8")
        } catch as e {
            UdpApiCrypto.LastError := "exception:" e.Message
            UdpApiCrypto._Log("TryUnlockFile exception: " e.Message)
            return ""
        }
    }

    static DecryptWithCachedKey() {
        if !UdpApiCrypto.HasCached
            return ""
        state := UdpApiCrypto.GetFileState()
        if (state != "mmcb")
            return ""
        try {
            raw := UdpApiCrypto._ReadBuffer(UdpApiCrypto.FilePath)
            if (raw.Size < 96)
                return ""
            pre := UdpApiCrypto._CopyPart(raw, 0, 64)
            salt := UdpApiCrypto._CopyPart(raw, 12, 32)
            iv := UdpApiCrypto._CopyPart(raw, 44, 16)
            iterations := NumGet(raw, 60, "UInt")
            storedHmac := UdpApiCrypto._CopyPart(raw, 64, 32)
            dpapiBlob := UdpApiCrypto._CopyPart(raw, 96, raw.Size - 96)

            if (iterations != UdpApiCrypto.CachedIterations)
                return ""
            if !UdpApiCrypto._BufferEqual(salt, UdpApiCrypto.CachedSalt)
                return ""

            macData := UdpApiCrypto._Concat(pre, dpapiBlob)
            calcHmac := UdpApiCrypto._HmacSha256(UdpApiCrypto.CachedKey.Ptr + 32, 32, macData)
            if !IsObject(calcHmac)
                return ""
            if !UdpApiCrypto._BufferEqual(calcHmac, storedHmac)
                return ""

            cipher := UdpApiCrypto._DpapiUnprotect(dpapiBlob)
            if (cipher.Size == 0)
                return ""

            plain := UdpApiCrypto._AesCrypt(UdpApiCrypto.CachedKey.Ptr, iv, cipher, false)
            if !IsObject(plain)
                return ""
            return StrGet(plain, "UTF-8")
        } catch {
            return ""
        }
    }

    static SaveEncrypted(jsonText) {
        UdpApiCrypto.LastError := ""
        if !UdpApiCrypto.HasCached {
            UdpApiCrypto.LastError := "no_cached_key"
            UdpApiCrypto._Log("SaveEncrypted: no_cached_key")
            return Buffer(0)
        }
        try {
            data := UdpApiCrypto._Utf8BufferWithNull(jsonText)
            iv := UdpApiCrypto.RandomBuffer(16)
            cipher := UdpApiCrypto._AesCrypt(UdpApiCrypto.CachedKey.Ptr, iv, data, true)
            if !IsObject(cipher) {
                if (UdpApiCrypto.LastError == "")
                    UdpApiCrypto.LastError := "aes_encrypt_failed"
                UdpApiCrypto._Log("SaveEncrypted: aes_encrypt_failed")
                return Buffer(0)
            }
            dpapiBlob := UdpApiCrypto._DpapiProtect(cipher)
            if (dpapiBlob.Size == 0) {
                UdpApiCrypto.LastError := "dpapi_protect_failed"
                UdpApiCrypto._Log("SaveEncrypted: dpapi_protect_failed")
                return Buffer(0)
            }
            pre := UdpApiCrypto._BuildPre(UdpApiCrypto.CachedSalt, iv, UdpApiCrypto.CachedIterations)
            macData := UdpApiCrypto._Concat(pre, dpapiBlob)
            hmac := UdpApiCrypto._HmacSha256(UdpApiCrypto.CachedKey.Ptr + 32, 32, macData)
            if !IsObject(hmac) {
                UdpApiCrypto.LastError := "hmac_failed"
                UdpApiCrypto._Log("SaveEncrypted: hmac_failed")
                return Buffer(0)
            }
            final := Buffer(pre.Size + 32 + dpapiBlob.Size)
            DllCall("RtlMoveMemory", "Ptr", final.Ptr, "Ptr", pre.Ptr, "Ptr", pre.Size)
            DllCall("RtlMoveMemory", "Ptr", final.Ptr + pre.Size, "Ptr", hmac.Ptr, "Ptr", 32)
            DllCall("RtlMoveMemory", "Ptr", final.Ptr + pre.Size + 32, "Ptr", dpapiBlob.Ptr, "Ptr", dpapiBlob.Size)
            return final
        } catch as e {
            UdpApiCrypto.LastError := "exception:" e.Message
            UdpApiCrypto._Log("SaveEncrypted exception: " e.Message)
            return Buffer(0)
        }
    }

    static Initialize(password, salt, iterations) {
        key := UdpApiCrypto.DeriveKey(password, salt, iterations)
        if !IsObject(key) {
            if (UdpApiCrypto.LastError == "")
                UdpApiCrypto.LastError := "derive_failed"
            UdpApiCrypto._Log("Initialize: derive_failed")
            return false
        }
        UdpApiCrypto.CachedKey := key
        UdpApiCrypto.CachedSalt := salt
        UdpApiCrypto.CachedIterations := iterations
        UdpApiCrypto.HasCached := true
        return true
    }

    static CreateNewKeyMaterial(password) {
        salt := UdpApiCrypto.RandomBuffer(32)
        iterations := 100000
        if IsSet(UdpApiServerSettings)
            iterations := UdpApiServerSettings.GetInt("KeyIterations", 100000)
        if (iterations < 10000)
            iterations := 10000
        return UdpApiCrypto.Initialize(password, salt, iterations)
    }

    static ClearCachedKey() {
        UdpApiCrypto._ZeroBuffer(UdpApiCrypto.CachedKey)
        UdpApiCrypto._ZeroBuffer(UdpApiCrypto.CachedSalt)
        UdpApiCrypto.CachedKey := Buffer(0)
        UdpApiCrypto.CachedSalt := Buffer(0)
        UdpApiCrypto.CachedIterations := 100000
        UdpApiCrypto.HasCached := false
    }

    ; ------------------------------------------------------------------------
    ; Генерация
    ; ------------------------------------------------------------------------
    static RandomBuffer(n) {
        buf := Buffer(n, 0)
        try {
            DllCall("bcrypt.dll\BCryptGenRandom", "Ptr", 0, "Ptr", buf.Ptr, "UInt", n, "UInt", 2)
        } catch {
            Loop n {
                NumPut("UChar", Random(0, 255), buf, A_Index - 1)
            }
        }
        return buf
    }

    static GeneratePassword(length := 24) {
        alphabet := "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789"
        rnd := UdpApiCrypto.RandomBuffer(length + 8)
        out := ""
        Loop length {
            idx := Mod(NumGet(rnd, A_Index - 1, "UChar"), StrLen(alphabet)) + 1
            out .= SubStr(alphabet, idx, 1)
        }
        return out
    }

    ; ------------------------------------------------------------------------
    ; PBKDF2
    ; ------------------------------------------------------------------------
    static DeriveKey(password, salt, iterations) {
        try {
            pwdBuf := UdpApiCrypto._Utf8BufferNoNull(password)
            if (pwdBuf.Size <= 0) {
                UdpApiCrypto.LastError := "empty_password_buffer"
                UdpApiCrypto._Log("DeriveKey: empty_password_buffer")
                return 0
            }
            flagsList := [8, 0, 32]
            lastOpen := 0
            lastPbkdf2 := 0
            for flags in flagsList {
                hAlg := 0
                resOpen := DllCall(
                    "bcrypt.dll\BCryptOpenAlgorithmProvider",
                    "Ptr*", &hAlg,
                    "Str", "SHA256",
                    "Ptr", 0,
                    "UInt", flags
                )
                if (resOpen != 0 || hAlg == 0) {
                    lastOpen := (resOpen != 0) ? resOpen : 0xFFFFFFFF
                    continue
                }
                key := Buffer(64, 0)
                resPbkdf2 := DllCall(
                    "bcrypt.dll\BCryptDeriveKeyPBKDF2",
                    "Ptr", hAlg,
                    "Ptr", pwdBuf.Ptr,
                    "UInt", pwdBuf.Size,
                    "Ptr", salt.Ptr,
                    "UInt", salt.Size,
                    "UInt64", iterations,
                    "Ptr", key.Ptr,
                    "UInt", 64,
                    "UInt", 0
                )
                if (resPbkdf2 == 0) {
                    UdpApiCrypto._ZeroBuffer(pwdBuf)
                    DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
                    return key
                }
                lastPbkdf2 := resPbkdf2
                UdpApiCrypto._Log(
                    "DeriveKey attempt failed: flags=" flags
                    " hAlg=" Format("0x{:X}", hAlg)
                    " pbkdf2=" UdpApiCrypto._Nt(resPbkdf2)
                )
                DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
            }
            UdpApiCrypto._ZeroBuffer(pwdBuf)
            if (lastPbkdf2 != 0)
                UdpApiCrypto.LastError := "pbkdf2_failed:" UdpApiCrypto._Nt(lastPbkdf2)
            else
                UdpApiCrypto.LastError := "derive_open_failed:" UdpApiCrypto._Nt(lastOpen)
            UdpApiCrypto._Log("DeriveKey final failure: " UdpApiCrypto.LastError)
            return 0
        } catch as e {
            UdpApiCrypto.LastError := "derive_exception:" e.Message
            UdpApiCrypto._Log("DeriveKey exception: " e.Message)
            return 0
        }
    }

    ; ------------------------------------------------------------------------
    ; AES
    ; ------------------------------------------------------------------------
    static _AesCrypt(keyPtr, iv, data, encrypt := true) {
        try {
            hAlg := 0
            resOpen := DllCall(
                "bcrypt.dll\BCryptOpenAlgorithmProvider",
                "Ptr*", &hAlg,
                "Str", "AES",
                "Ptr", 0,
                "UInt", 0
            )
            if (resOpen != 0) {
                UdpApiCrypto.LastError := "aes_open_failed:" UdpApiCrypto._Nt(resOpen)
                UdpApiCrypto._Log("_AesCrypt: BCryptOpenAlgorithmProvider AES failed NTSTATUS=" UdpApiCrypto._Nt(resOpen))
                return 0
            }
            propName := UdpApiCrypto._WideBuffer("ChainingMode")
            propValue := UdpApiCrypto._WideBuffer("ChainingModeCBC")
            resProp := DllCall(
                "bcrypt.dll\BCryptSetProperty",
                "Ptr", hAlg,
                "Ptr", propName.Ptr,
                "Ptr", propValue.Ptr,
                "UInt", propValue.Size,
                "UInt", 0
            )
            if (resProp != 0) {
                resProp := DllCall(
                    "bcrypt.dll\BCryptSetProperty",
                    "Ptr", hAlg,
                    "Ptr", propName.Ptr,
                    "Ptr", propValue.Ptr,
                    "UInt", propValue.Size - 2,
                    "UInt", 0
                )
            }
            if (resProp != 0) {
                UdpApiCrypto.LastError := "aes_setprop_failed:" UdpApiCrypto._Nt(resProp)
                UdpApiCrypto._Log("_AesCrypt: BCryptSetProperty failed NTSTATUS=" UdpApiCrypto._Nt(resProp))
                DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
                return 0
            }
            hKey := 0
            resKey := DllCall(
                "bcrypt.dll\BCryptGenerateSymmetricKey",
                "Ptr", hAlg,
                "Ptr*", &hKey,
                "Ptr", 0,
                "UInt", 0,
                "Ptr", keyPtr,
                "UInt", 32,
                "UInt", 0
            )
            if (resKey != 0) {
                UdpApiCrypto.LastError := "aes_keygen_failed:" UdpApiCrypto._Nt(resKey)
                UdpApiCrypto._Log("_AesCrypt: BCryptGenerateSymmetricKey failed NTSTATUS=" UdpApiCrypto._Nt(resKey))
                DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
                return 0
            }
            ivCopy := Buffer(16, 0)
            DllCall("RtlMoveMemory", "Ptr", ivCopy.Ptr, "Ptr", iv.Ptr, "Ptr", 16)
            outCap := data.Size + 32
            out := Buffer(outCap, 0)
            written := 0
            if encrypt {
                res := DllCall(
                    "bcrypt.dll\BCryptEncrypt",
                    "Ptr", hKey,
                    "Ptr", data.Ptr,
                    "UInt", data.Size,
                    "Ptr", 0,
                    "Ptr", ivCopy.Ptr,
                    "UInt", 16,
                    "Ptr", out.Ptr,
                    "UInt", outCap,
                    "UInt*", &written,
                    "UInt", 1
                )
            } else {
                res := DllCall(
                    "bcrypt.dll\BCryptDecrypt",
                    "Ptr", hKey,
                    "Ptr", data.Ptr,
                    "UInt", data.Size,
                    "Ptr", 0,
                    "Ptr", ivCopy.Ptr,
                    "UInt", 16,
                    "Ptr", out.Ptr,
                    "UInt", outCap,
                    "UInt*", &written,
                    "UInt", 1
                )
            }
            DllCall("bcrypt.dll\BCryptDestroyKey", "Ptr", hKey)
            DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
            if (res != 0 || written <= 0) {
                UdpApiCrypto.LastError := "aes_crypt_failed:" UdpApiCrypto._Nt(res)
                UdpApiCrypto._Log("_AesCrypt: BCryptEncrypt/Decrypt failed NTSTATUS=" UdpApiCrypto._Nt(res) " written=" written)
                return 0
            }
            result := Buffer(written)
            DllCall("RtlMoveMemory", "Ptr", result.Ptr, "Ptr", out.Ptr, "Ptr", written)
            return result
        } catch as e {
            UdpApiCrypto.LastError := "aes_exception:" e.Message
            UdpApiCrypto._Log("_AesCrypt exception: " e.Message)
            return 0
        }
    }

    ; ------------------------------------------------------------------------
    ; HMAC-SHA256
    ; ------------------------------------------------------------------------
    static _HmacSha256(keyPtr, keyLen, data) {
        try {
            blockSize := 64
            keyBuf := Buffer(blockSize, 0)
            if (keyLen > blockSize) {
                temp := Buffer(keyLen, 0)
                DllCall("RtlMoveMemory", "Ptr", temp.Ptr, "Ptr", keyPtr, "Ptr", keyLen)
                keyHash := UdpApiCrypto._Sha256(temp)
                if !IsObject(keyHash) {
                    UdpApiCrypto._Log("_HmacSha256: key hash failed")
                    return 0
                }
                DllCall("RtlMoveMemory", "Ptr", keyBuf.Ptr, "Ptr", keyHash.Ptr, "Ptr", keyHash.Size)
            } else if (keyLen > 0) {
                DllCall("RtlMoveMemory", "Ptr", keyBuf.Ptr, "Ptr", keyPtr, "Ptr", keyLen)
            }
            ipad := Buffer(blockSize, 0)
            opad := Buffer(blockSize, 0)
            Loop blockSize {
                i := A_Index - 1
                b := NumGet(keyBuf, i, "UChar")
                NumPut("UChar", b ^ 0x36, ipad, i)
                NumPut("UChar", b ^ 0x5C, opad, i)
            }
            inner := Buffer(blockSize + data.Size, 0)
            DllCall("RtlMoveMemory", "Ptr", inner.Ptr, "Ptr", ipad.Ptr, "Ptr", blockSize)
            if (data.Size > 0)
                DllCall("RtlMoveMemory", "Ptr", inner.Ptr + blockSize, "Ptr", data.Ptr, "Ptr", data.Size)
            innerHash := UdpApiCrypto._Sha256(inner)
            if !IsObject(innerHash) {
                UdpApiCrypto._Log("_HmacSha256: inner hash failed")
                return 0
            }
            outer := Buffer(blockSize + innerHash.Size, 0)
            DllCall("RtlMoveMemory", "Ptr", outer.Ptr, "Ptr", opad.Ptr, "Ptr", blockSize)
            DllCall("RtlMoveMemory", "Ptr", outer.Ptr + blockSize, "Ptr", innerHash.Ptr, "Ptr", innerHash.Size)
            result := UdpApiCrypto._Sha256(outer)
            if !IsObject(result)
                UdpApiCrypto._Log("_HmacSha256: outer hash failed")
            return result
        } catch as e {
            UdpApiCrypto._Log("_HmacSha256 exception: " e.Message)
            return 0
        }
    }

    static _Sha256(data) {
        try {
            hAlg := 0
            resOpen := DllCall(
                "bcrypt.dll\BCryptOpenAlgorithmProvider",
                "Ptr*", &hAlg,
                "Str", "SHA256",
                "Ptr", 0,
                "UInt", 0
            )
            if (resOpen != 0) {
                UdpApiCrypto._Log("_Sha256: BCryptOpenAlgorithmProvider failed NTSTATUS=" UdpApiCrypto._Nt(resOpen))
                return 0
            }
            hHash := 0
            resCreate := DllCall(
                "bcrypt.dll\BCryptCreateHash",
                "Ptr", hAlg,
                "Ptr*", &hHash,
                "Ptr", 0,
                "UInt", 0,
                "Ptr", 0,
                "UInt", 0,
                "UInt", 0
            )
            if (resCreate != 0) {
                UdpApiCrypto._Log("_Sha256: BCryptCreateHash failed NTSTATUS=" UdpApiCrypto._Nt(resCreate))
                DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
                return 0
            }
            if (data.Size > 0) {
                resData := DllCall(
                    "bcrypt.dll\BCryptHashData",
                    "Ptr", hHash,
                    "Ptr", data.Ptr,
                    "UInt", data.Size,
                    "UInt", 0
                )
                if (resData != 0) {
                    UdpApiCrypto._Log("_Sha256: BCryptHashData failed NTSTATUS=" UdpApiCrypto._Nt(resData))
                    DllCall("bcrypt.dll\BCryptDestroyHash", "Ptr", hHash)
                    DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
                    return 0
                }
            }
            out := Buffer(32, 0)
            resFinish := DllCall(
                "bcrypt.dll\BCryptFinishHash",
                "Ptr", hHash,
                "Ptr", out.Ptr,
                "UInt", 32,
                "UInt", 0
            )
            if (resFinish != 0) {
                UdpApiCrypto._Log("_Sha256: BCryptFinishHash failed NTSTATUS=" UdpApiCrypto._Nt(resFinish))
                DllCall("bcrypt.dll\BCryptDestroyHash", "Ptr", hHash)
                DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
                return 0
            }
            DllCall("bcrypt.dll\BCryptDestroyHash", "Ptr", hHash)
            DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
            return out
        } catch as e {
            UdpApiCrypto._Log("_Sha256 exception: " e.Message)
            return 0
        }
    }

    ; ------------------------------------------------------------------------
    ; DPAPI
    ; ------------------------------------------------------------------------
    static _DpapiProtect(data) {
        try {
            blobSize := (A_PtrSize == 8) ? 16 : 8
            offPtr := (A_PtrSize == 8) ? 8 : 4
            inBlob := Buffer(blobSize, 0)
            NumPut("UInt", data.Size, inBlob, 0)
            NumPut("Ptr", data.Ptr, inBlob, offPtr)
            outBlob := Buffer(blobSize, 0)
            res := DllCall(
                "crypt32\CryptProtectData",
                "Ptr", inBlob.Ptr,
                "Ptr", 0,
                "Ptr", 0,
                "Ptr", 0,
                "Ptr", 0,
                "UInt", 0x1,
                "Ptr", outBlob.Ptr
            )
            if (!res) {
                err := DllCall("GetLastError")
                UdpApiCrypto._Log("_DpapiProtect failed WinError=" err)
                return Buffer(0)
            }
            outSize := NumGet(outBlob, 0, "UInt")
            outPtr := NumGet(outBlob, offPtr, "Ptr")
            result := Buffer(outSize)
            DllCall("RtlMoveMemory", "Ptr", result.Ptr, "Ptr", outPtr, "Ptr", outSize)
            DllCall("ole32\CoTaskMemFree", "Ptr", outPtr)
            return result
        } catch as e {
            UdpApiCrypto._Log("_DpapiProtect exception: " e.Message)
            return Buffer(0)
        }
    }

    static _DpapiUnprotect(data) {
        try {
            blobSize := (A_PtrSize == 8) ? 16 : 8
            offPtr := (A_PtrSize == 8) ? 8 : 4
            inBlob := Buffer(blobSize, 0)
            NumPut("UInt", data.Size, inBlob, 0)
            NumPut("Ptr", data.Ptr, inBlob, offPtr)
            outBlob := Buffer(blobSize, 0)
            res := DllCall(
                "crypt32\CryptUnprotectData",
                "Ptr", inBlob.Ptr,
                "Ptr", 0,
                "Ptr", 0,
                "Ptr", 0,
                "Ptr", 0,
                "UInt", 0x1,
                "Ptr", outBlob.Ptr
            )
            if (!res) {
                err := DllCall("GetLastError")
                UdpApiCrypto._Log("_DpapiUnprotect failed WinError=" err)
                return Buffer(0)
            }
            outSize := NumGet(outBlob, 0, "UInt")
            outPtr := NumGet(outBlob, offPtr, "Ptr")
            result := Buffer(outSize)
            DllCall("RtlMoveMemory", "Ptr", result.Ptr, "Ptr", outPtr, "Ptr", outSize)
            DllCall("ole32\CoTaskMemFree", "Ptr", outPtr)
            return result
        } catch as e {
            UdpApiCrypto._Log("_DpapiUnprotect exception: " e.Message)
            return Buffer(0)
        }
    }

    ; ------------------------------------------------------------------------
    ; Base64
    ; ------------------------------------------------------------------------
    static Base64EncodeString(text) {
        buf := UdpApiCrypto._Utf8BufferWithNull(text)
        return UdpApiCrypto.Base64EncodeBuffer(buf)
    }

    static Base64EncodeBuffer(buf) {
        try {
            len := 0
            DllCall("crypt32\CryptBinaryToStringW", "Ptr", buf.Ptr, "UInt", buf.Size, "UInt", 1, "Ptr", 0, "UInt*", &len)
            out := Buffer((len + 8) * 2, 0)
            DllCall("crypt32\CryptBinaryToStringW", "Ptr", buf.Ptr, "UInt", buf.Size, "UInt", 1, "Ptr", out.Ptr, "UInt*", &len)
            s := StrGet(out.Ptr, len, "UTF-16")
            s := StrReplace(s, "`r", "")
            s := StrReplace(s, "`n", "")
            return s
        } catch {
            return ""
        }
    }

    static Base64DecodeToString(b64) {
        try {
            b64 := Trim(b64, " `t`r`n")
            if (b64 == "")
                return ""
            size := 0
            if !DllCall("crypt32\CryptStringToBinaryW", "Str", b64, "UInt", 0, "UInt", 1, "Ptr", 0, "UInt*", &size, "Ptr", 0, "Ptr", 0)
                return ""
            buf := Buffer(size, 0)
            if !DllCall("crypt32\CryptStringToBinaryW", "Str", b64, "UInt", 0, "UInt", 1, "Ptr", buf.Ptr, "UInt*", &size, "Ptr", 0, "Ptr", 0)
                return ""
            return StrGet(buf.Ptr, size, "UTF-8")
        } catch {
            return ""
        }
    }

    static _ReadBuffer(path) {
        size := FileGetSize(path)
        f := FileOpen(path, "r")
        buf := Buffer(size)
        f.RawRead(buf, size)
        f.Close()
        return buf
    }

    static WriteBufferAtomic(path, buf) {
        parentDir := SubStr(path, 1, InStr(path, "\", , -1) - 1)
        if !DirExist(parentDir) {
            try DirCreate(parentDir)
        }
        temp := path ".tmp"
        if FileExist(temp) {
            try FileDelete(temp)
        }
        f := FileOpen(temp, "w")
        f.RawWrite(buf)
        f.Close()
        if FileExist(path) {
            try FileCopy(path, path ".bak", 1)
        }
        FileMove(temp, path, 1)
    }

    static _BuildPre(salt, iv, iterations) {
        pre := Buffer(64, 0)
        NumPut("UChar", 0x4D, pre, 0)
        NumPut("UChar", 0x4D, pre, 1)
        NumPut("UChar", 0x43, pre, 2)
        NumPut("UChar", 0x42, pre, 3)
        NumPut("UInt", 1, pre, 4)
        NumPut("UInt", 0, pre, 8)
        DllCall("RtlMoveMemory", "Ptr", pre.Ptr + 12, "Ptr", salt.Ptr, "Ptr", 32)
        DllCall("RtlMoveMemory", "Ptr", pre.Ptr + 44, "Ptr", iv.Ptr, "Ptr", 16)
        NumPut("UInt", iterations, pre, 60)
        return pre
    }

    static _CopyPart(src, offset, size) {
        dst := Buffer(size, 0)
        DllCall("RtlMoveMemory", "Ptr", dst.Ptr, "Ptr", src.Ptr + offset, "Ptr", size)
        return dst
    }

    static _Concat(a, b) {
        out := Buffer(a.Size + b.Size, 0)
        DllCall("RtlMoveMemory", "Ptr", out.Ptr, "Ptr", a.Ptr, "Ptr", a.Size)
        DllCall("RtlMoveMemory", "Ptr", out.Ptr + a.Size, "Ptr", b.Ptr, "Ptr", b.Size)
        return out
    }

    static _BufferEqual(a, b) {
        if (a.Size != b.Size)
            return false
        Loop a.Size {
            if (NumGet(a, A_Index - 1, "UChar") != NumGet(b, A_Index - 1, "UChar"))
                return false
        }
        return true
    }

    static _ZeroBuffer(buf) {
        if !IsObject(buf)
            return
        try {
            Loop buf.Size
                NumPut("UChar", 0, buf, A_Index - 1)
        }
    }

    static _WideBuffer(s) {
        buf := Buffer((StrLen(s) + 1) * 2, 0)
        StrPut(s, buf, "UTF-16")
        return buf
    }

    static _Utf8BufferNoNull(text) {
        tempSize := StrLen(text) * 4 + 4
        temp := Buffer(tempSize, 0)
        StrPut(text, temp, "UTF-8")
        len := 0
        Loop tempSize {
            if (NumGet(temp, A_Index - 1, "UChar") == 0) {
                len := A_Index - 1
                break
            }
        }
        if (len <= 0) {
            UdpApiCrypto._ZeroBuffer(temp)
            return Buffer(0)
        }
        out := Buffer(len)
        DllCall("RtlMoveMemory", "Ptr", out.Ptr, "Ptr", temp.Ptr, "Ptr", len)
        UdpApiCrypto._ZeroBuffer(temp)
        return out
    }

    static _Utf8BufferWithNull(text) {
        noNull := UdpApiCrypto._Utf8BufferNoNull(text)
        out := Buffer(noNull.Size + 1, 0)
        if (noNull.Size > 0)
            DllCall("RtlMoveMemory", "Ptr", out.Ptr, "Ptr", noNull.Ptr, "Ptr", noNull.Size)
        return out
    }
}