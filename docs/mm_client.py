#!/usr/bin/env python3
"""
mm_client.py — эталонный клиент MouseMacros UDP API (Python 3.8+, только стандартная библиотека).

Протокол: AUTH -> sessionId -> SESS (тело команды после перевода строки). Сервер слушает 127.0.0.1.

    from mm_client import MouseMacrosClient, MmError
    c = MouseMacrosClient("MyAgent", token, port)
    c.connect()
    print(c.request("GET|context"))
    print(c.request("MACRO|Ctrl+c", timeout=65))

    c.subscribe_context("chrome.exe", "any")      # события о входе в Chrome и выходе из него
    ev = c.wait_event(timeout=30)                 # {'type': 'context_changed', 'seq': 1, 'from': ..., 'to': ..., 'initial': 1}

    c.request("MACRO|Mouse(100,200,LButton,down)", timeout=65)   # нужно право hold_keys (и mouse_drag)
    print(c.held)                                 # {'LButton': 0} — что сервер держит зажатым, секунды
    c.request("MACRO|Mouse(400,300)", timeout=65) # тянем
    c.request("MACRO|Mouse(400,300,LButton,up)", timeout=65)
    c.release()                                   # или отпустить всё сразу

Самопроверка без сервера:  python mm_client.py --selftest
"""
import json, os, secrets, socket, sys, time

HOST = "127.0.0.1"


class MmError(Exception):
    def __init__(self, code, message=""):
        super().__init__(f"{code}: {message}")
        self.code, self.message = code, message


class MouseMacrosClient:
    def __init__(self, name, token, port, host=HOST):
        self.name, self.token, self.port, self.host = name, token, port, host
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1" if host.startswith("127.") else "", 0))  # ОДИН сокет на всю сессию
        self.addr = (host, port)
        self.session = None
        self.events = []          # накопленные EVENT-пакеты (dict), см. wait_event()
        self.trace = {}           # отчёт по последнему макросу (из хвоста @trace), см. trace_text()
        self.held = {}            # что сервер держит зажатым для нас: {'Ctrl': 12, 'LButton': 3} (сек), из хвоста @held
        self._n = 0

    def _rid(self):
        self._n += 1
        return f"{os.getpid():x}-{self._n}-{secrets.token_hex(3)}"

    def _send(self, text):
        self.sock.sendto(text.encode("utf-8"), self.addr)

    def _recv(self, deadline):
        """Следующий пакет сервера или None по таймауту."""
        left = deadline - time.monotonic()
        if left <= 0:
            return None
        self.sock.settimeout(left)
        try:
            data, _ = self.sock.recvfrom(65535)
        except socket.timeout:
            return None
        return data.decode("utf-8", "replace")

    def _take_event(self, packet):
        """EVENT|тип|JSON -> self.events. Возвращает True, если пакет был событием."""
        if not packet.startswith("EVENT|"):
            return False
        _, _, rest = packet.partition("|")
        typ, _, payload = rest.partition("|")
        try:
            ev = json.loads(payload)
        except ValueError:
            ev = {"raw": payload}
        ev["type"] = typ
        self.events.append(ev)
        return True

    def _strip_held(self, packet):
        """Снимает хвостовые строки ответа: "@trace={json}" (отчёт по шагам макроса) и
        "@held=Ctrl:12s,LButton:3s" (что зажато). Обновляет self.trace и self.held."""
        self.held = {}
        self.trace = {}
        while True:
            head, sep, tail = packet.rpartition("\n")
            if sep and tail.startswith("@trace="):
                try:
                    self.trace = json.loads(tail[7:])
                except ValueError:
                    self.trace = {}
                packet = head
            elif sep and tail.startswith("@held="):
                for item in tail[6:].split(","):
                    name, _, sec = item.rpartition(":")
                    if name:
                        self.held[name] = int(sec.rstrip("s") or 0)
                packet = head
            else:
                return packet

    def connect(self, timeout=3.0, retries=2):
        """AUTH. Сервер на ошибку входа МОЛЧИТ: единственный признак — таймаут."""
        for _ in range(retries + 1):
            rid = self._rid()
            self._send(f"AUTH|{self.name}|{self.token}|{self.port}|{rid}|1")
            end = time.monotonic() + timeout
            while True:
                r = self._recv(end)
                if r is None:
                    break
                if self._take_event(r):
                    continue
                p = r.split("|", 3)             # OK|reqId|session|sessionId
                if len(p) >= 4 and p[0] == "OK" and p[1] == rid and p[2] == "session":
                    self.session = p[3].strip()
                    return self.session
        raise TimeoutError("сервер не ответил на AUTH: неверное имя/токен/порт, сервер заблокирован или недоступен")

    def request(self, body, timeout=5.0, retries=1):
        """Отправляет команду и ждёт ответ с тем же requestId.
        Возвращает (тип, остаток): ('OK', 'done|elapsed=..'), ('PONG', '2026-..').
        ERR превращается в MmError. Повтор с ТЕМ ЖЕ requestId безопасен для команд, на которые ответ уже
        отправлялся (сервер дедуплицирует), но НЕ для макросов, пока те выполняются: для них ставьте длинный timeout
        и retries=0."""
        if not self.session:
            raise MmError("no_session", "сначала connect()")
        rid = self._rid()
        for _ in range(retries + 1):
            self._send(f"SESS|{self.session}|{rid}|1\n{body}")      # \n, а не "|" !
            end = time.monotonic() + timeout
            while True:
                r = self._recv(end)
                if r is None:
                    break                       # таймаут -> повтор
                if self._take_event(r):         # событие может прийти между запросом и ответом
                    continue
                r = self._strip_held(r)
                p = r.split("|", 2)
                if len(p) >= 2 and p[1] == rid:
                    if p[0] == "ERR":
                        code, _, msg = (p[2] if len(p) > 2 else "").partition("|")
                        raise MmError(code, msg)
                    return p[0], (p[2] if len(p) > 2 else "")
        raise TimeoutError("нет ответа: сессия истекла (сервер молча отбрасывает неизвестные сессии) — вызовите connect() заново")

    def subscribe_context(self, exe=None, mode=None):
        """Подписка на смену активного приложения. Нужно право subscribe_context.
        exe=None: все переключения; exe='chrome.exe': вход (mode 'enter'), 'leave' — выход, 'any' — оба.
        Сразу после подписки приходит событие с initial=1 (если текущее состояние подходит под фильтр)."""
        body = "SUBSCRIBE|context"
        if exe:
            body += "|" + exe + ("|" + mode if mode else "")
        return self.request(body)

    def unsubscribe_context(self, exe=None, mode=None):
        body = "UNSUBSCRIBE|context"
        if exe:
            body += "|" + exe + ("|" + mode if mode else "")
        return self.request(body)

    def release(self, key="all"):
        """Отпустить всё ('all') или одну клавишу/кнопку, которую сервер держит зажатой."""
        return self.request("RELEASE|" + key)

    def trace_text(self):
        """Отчёт последнего макроса в виде короткого текста (для лога или промпта ИИ)."""
        t = self.trace
        if not t:
            return ""
        wins = {w["id"]: w for w in t.get("wins", [])}

        def w(i):
            x = wins.get(i)
            return f'{x.get("exe", "?")} "{x.get("title", "")}"' if x else "-"

        out = [f'macro: {t.get("ran", 0)} шагов, {t.get("ms", 0)} мс; окно {w(t.get("win0"))} -> {w(t.get("win1"))}'
               + (" (СМЕНИЛОСЬ)" if t.get("changed") else "")]
        for k in t.get("warns", []):
            out.append(f"  ! {k}")
        for st in t.get("steps", []):
            line = f'  #{st["n"]} {st["ty"]} {st.get("a", "")} [{st["st"]}] в {w(st.get("w"))}'
            if st.get("w2"):
                line += f' -> {w(st["w2"])}'
            if st.get("under"):
                line += f' курсор {st.get("cur")} над {w(st["under"])} rel={st.get("rel")} {st.get("cursor", "")}'
            for k in ("fc", "menu", "clip", "warn", "err"):
                if st.get(k):
                    line += f" {k}={st[k]}"
            if st.get("ev"):
                line += " ev=" + "; ".join(st["ev"])
            out.append(line)
        return "\n".join(out)

    def get_held(self):
        """{'held': [{'key': 'Ctrl', 'kind': 'key', 'sec': 12}, ...], 'max_hold_ms': 180000}"""
        return json.loads(self.request("GET|held")[1])

    def wait_event(self, timeout=10.0):
        """Следующее событие (dict) или None по таймауту. События, пришедшие во время request(), уже лежат в очереди."""
        end = time.monotonic() + timeout
        while True:
            if self.events:
                return self.events.pop(0)
            r = self._recv(end)
            if r is None:
                return None
            self._take_event(r)


# ------------------------------- самопроверка ---------------------------
def _selftest():
    import signal, threading
    signal.alarm(30)
    port, token = 34703, "0123456789abcdef" * 4
    ready = threading.Event()

    def server():
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.bind(("127.0.0.1", port))
        s.settimeout(0.2)
        ready.set()
        sess, seen = "s" * 64, {}
        end = time.monotonic() + 25
        while time.monotonic() < end:
            try:
                data, a = s.recvfrom(65535)
            except socket.timeout:
                continue
            t = data.decode()
            nl = t.find("\n")
            head, body = (t, "") if nl < 0 else (t[:nl], t[nl + 1:])
            h = head.split("|")
            if h[0] == "AUTH" and len(h) == 6 and h[2] == token and int(h[3]) == port:
                s.sendto(f"OK|{h[4]}|session|{sess}".encode(), a)
            elif h[0] == "SESS" and len(h) >= 4 and h[1] == sess and body:   # неверная сессия или пустое тело -> тишина
                key = h[2]
                if key in seen:
                    s.sendto(seen[key].encode(), a)
                    continue
                cmd = body.split("|")[0].lower()
                if cmd == "subscribe":
                    r = f"OK|{h[2]}|subscribed|context|chrome.exe|any"
                    seen[key] = r
                    s.sendto(r.encode(), a)
                    s.sendto(b'EVENT|context_changed|{"seq":1,"from":"","to":"chrome.exe","initial":1}', a)
                    s.sendto(b'EVENT|context_changed|{"seq":2,"from":"chrome.exe","to":"explorer.exe","initial":0}', a)
                    continue
                if cmd == "macro" and "down" in body:
                    r = f"OK|{h[2]}|done|elapsed=5ms|waited=0ms"
                    seen[key] = r
                    tr = '{"lvl":2,"ran":2,"ms":40,"win0":1,"win1":2,"changed":1,"wins":[{"id":1,"hwnd":10,"exe":"a.exe","title":"A"},{"id":2,"hwnd":11,"exe":"b.exe","title":"B"}],"steps":[{"n":1,"ty":"keyDown","a":"Ctrl","t":0,"d":1,"st":"ok","w":1},{"n":2,"ty":"mouseClick","a":"1,1,LButton,down","t":5,"d":3,"st":"ok","w":1,"w2":2,"cur":[1,1],"under":2,"rel":[3,4],"cursor":"hand","ev":["fg:b.exe:B"]}]}'
                    s.sendto((r + "\n@held=Ctrl:0s,LButton:2s\n@trace=" + tr).encode(), a)
                    continue
                if cmd == "release":
                    r = f"OK|{h[2]}|released|Ctrl,LButton"
                    seen[key] = r
                    s.sendto(r.encode(), a)
                    s.sendto(b'EVENT|hold_released|{"keys":["Ctrl"],"reason":"timeout"}', a)
                    continue
                if cmd == "ping":
                    r = f"PONG|{h[2]}|2026-01-01 00:00:00"
                elif cmd == "macro":
                    r = f"ERR|{h[2]}|no_permission|exec_raw_macro required"
                else:
                    r = f"OK|{h[2]}|{body}"
                seen[key] = r
                s.sendto(r.encode(), a)

    threading.Thread(target=server, daemon=True).start()
    ready.wait()

    c = MouseMacrosClient("T", token, port)
    assert len(c.connect(timeout=2)) == 64
    assert c.request("ping")[0] == "PONG"
    assert c.request("GET|context") == ("OK", "GET|context")
    try:
        c.request("MACRO|Ctrl+c")
        raise SystemExit("ожидался MmError")
    except MmError as e:
        assert e.code == "no_permission", e.code
    assert c.subscribe_context("chrome.exe", "any")[0] == "OK"
    e1 = c.wait_event(timeout=2)
    assert e1 and e1["type"] == "context_changed" and e1["seq"] == 1 and e1["initial"] == 1 and e1["to"] == "chrome.exe", e1
    c.request("ping")                                   # событие, пришедшее между запросами, не мешает ответу
    e2 = c.wait_event(timeout=2)
    assert e2 and e2["seq"] == 2 and e2["from"] == "chrome.exe", e2
    assert c.request("MACRO|(Ctrl)down, Mouse(1,1,LButton,down)")[1].startswith("done") and c.held == {"Ctrl": 0, "LButton": 2}, c.held
    assert c.trace["changed"] == 1 and c.trace["steps"][1]["w2"] == 2 and "b.exe" in c.trace_text(), c.trace_text()
    assert c.release() == ("OK", "released|Ctrl,LButton") and c.held == {}
    e3 = c.wait_event(timeout=2)
    assert e3 and e3["type"] == "hold_released" and e3["keys"] == ["Ctrl"], e3
    bad = MouseMacrosClient("T", "wrong" * 13, port)
    try:
        bad.connect(timeout=0.5, retries=0)
        raise SystemExit("ожидался TimeoutError")
    except TimeoutError:
        pass
    c.session = "x" * 64                                    # чужая сессия -> тишина -> TimeoutError
    try:
        c.request("ping", timeout=0.4, retries=0)
        raise SystemExit("ожидался TimeoutError")
    except TimeoutError:
        pass
    print("selftest OK")


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        _selftest()
    else:
        print(__doc__)
