# -*- coding: utf-8 -*-
"""
rim_watch.py — мост RimWorld (RIMAPI) -> PhoneBox.
Плюс опрос мода PhoneBoxHealth (127.0.0.1:229) для capacities и pain.
Сам выходит, если RIMAPI не отвечает 10 сек (игра закрыта).
Все curl.exe запускаются с CREATE_NO_WINDOW — без мелькания консоли.
"""
import sys
import time
import json
import subprocess
import threading
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

RIMAPI = "http://127.0.0.1:228/api/v1"
PHONEBOX_PUSH = "http://127.0.0.1:8765/api/push/rimworld"
HEALTH_API = "http://127.0.0.1:229"
CMD_PORT = 8771
POLL_INTERVAL = 2.0
CURL_TIMEOUT = 5
RIMAPI_FAIL_LIMIT = 5  # 5 * 2сек = 10 сек без RIMAPI -> выходим

CREATE_NO_WINDOW = 0x08000000

_social_probe_url = "/pawns/opinions?pawn_id={}"
_social_cache = {}
_social_cache_time = 0.0
SOCIAL_TTL = 30.0

_health_available = None


def curl_get(path):
    try:
        r = subprocess.run(
            ["curl.exe", "-s", "-m", str(CURL_TIMEOUT), RIMAPI + path],
            capture_output=True, text=True, timeout=CURL_TIMEOUT + 2,
            creationflags=CREATE_NO_WINDOW,
        )
        out = (r.stdout or "").strip()
        if not out:
            return None
        return json.loads(out)
    except Exception as e:
        print("curl_get err:", path, e)
        return None


def curl_get_abs(url, timeout=2):
    try:
        r = subprocess.run(
            ["curl.exe", "-s", "-m", str(timeout), url],
            capture_output=True, text=True, timeout=timeout + 2,
            creationflags=CREATE_NO_WINDOW,
        )
        out = (r.stdout or "").strip()
        if not out:
            return None
        return json.loads(out)
    except Exception:
        return None


def curl_post(path, payload):
    try:
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        r = subprocess.run(
            ["curl.exe", "-s", "-m", str(CURL_TIMEOUT), "-X", "POST",
             "-H", "Content-Type: application/json",
             "-d", "@-", RIMAPI + path],
            input=data, capture_output=True, timeout=CURL_TIMEOUT + 2,
            creationflags=CREATE_NO_WINDOW,
        )
        out = (r.stdout or b"").decode("utf-8", errors="replace").strip()
        return json.loads(out) if out else None
    except Exception as e:
        print("curl_post err:", path, e)
        return None


def curl_post_query(path_query):
    try:
        r = subprocess.run(
            ["curl.exe", "-s", "-m", str(CURL_TIMEOUT), "-X", "POST", RIMAPI + path_query],
            capture_output=True, text=True, timeout=CURL_TIMEOUT + 2,
            creationflags=CREATE_NO_WINDOW,
        )
        out = (r.stdout or "").strip()
        return json.loads(out) if out else None
    except Exception as e:
        print("curl_post_query err:", path_query, e)
        return None


def push_to_phonebox(value):
    try:
        payload = json.dumps({"value": value}, ensure_ascii=False).encode("utf-8")
        r = subprocess.run(
            ["curl.exe", "-s", "-m", "5", "-X", "POST",
             "-H", "Content-Type: application/json",
             "-d", "@-", PHONEBOX_PUSH],
            input=payload, capture_output=True, timeout=10,
            creationflags=CREATE_NO_WINDOW,
        )
        return r.returncode == 0
    except Exception as e:
        print("push err:", e)
        return False


def check_health_api():
    global _health_available
    r = curl_get_abs(HEALTH_API + "/health", timeout=2)
    ok = bool(r and r.get("success"))
    if _health_available is None:
        print("[PhoneBoxHealth] available=%s" % ok)
    elif _health_available != ok:
        print("[PhoneBoxHealth] status changed: %s -> %s" % (_health_available, ok))
    _health_available = ok
    return ok


def fetch_capacities(pawn_id):
    if _health_available is False:
        return None
    r = curl_get_abs("%s/capacities?id=%d" % (HEALTH_API, pawn_id), timeout=2)
    if not r or not r.get("success"):
        return None
    return r.get("data") or {}


def fetch_social_for_pawn(pawn_id):
    global _social_cache, _social_cache_time
    if time.time() - _social_cache_time < SOCIAL_TTL and pawn_id in _social_cache:
        return _social_cache[pawn_id]
    r = curl_get(_social_probe_url.format(pawn_id))
    data = (r.get("data") or []) if (r and r.get("success")) else []
    _social_cache[pawn_id] = data
    _social_cache_time = time.time()
    return data


def pain_label_for(p):
    if p < 0.01: return "Нет"
    if p < 0.15: return "Лёгкая"
    if p < 0.35: return "Средняя"
    if p < 0.55: return "Сильная"
    if p < 0.75: return "Острая"
    if p < 0.95: return "Невыносимая"
    return "Шок"


def simplify_colonist(c):
    try:
        ci = c.get("colonist", {}) or {}
        wi = c.get("colonist_work_info", {}) or {}

        prio = {}
        for wp in wi.get("work_priorities", []) or []:
            wt = wp.get("work_type")
            if not wt: continue
            if wp.get("is_totally_disabled"):
                prio[wt] = 0
            else:
                prio[wt] = int(wp.get("priority", 0))

        skills = []
        for s in wi.get("skills", []) or []:
            skills.append({
                "name": s.get("name", ""),
                "level": s.get("level", 0),
                "passion": s.get("passion", 0),
                "disabled": bool(s.get("permanently_disabled") or s.get("totally_disabled")),
            })

        traits = []
        for t in wi.get("traits", []) or []:
            traits.append({
                "label": t.get("label") or t.get("name") or "",
                "suppressed": bool(t.get("suppressed", False)),
            })

        pawn_id = ci.get("id")

        opinions = []
        try:
            if pawn_id is not None:
                raw_ops = fetch_social_for_pawn(pawn_id)
                for op in raw_ops or []:
                    if not isinstance(op, dict): continue
                    name = op.get("target_pawn_name") or op.get("name") or ""
                    if not name: continue
                    try: val = float(op.get("opinion", 0) or 0)
                    except Exception: val = 0.0
                    merged = {}
                    for b in op.get("breakdown", []) or []:
                        if not isinstance(b, dict): continue
                        lbl = b.get("label") or b.get("thought_def_name") or ""
                        if not lbl: continue
                        try: sc = float(b.get("score", 0) or 0)
                        except Exception: sc = 0.0
                        if lbl in merged:
                            merged[lbl]["score"] += sc
                        else:
                            merged[lbl] = {"label": lbl, "score": sc}
                    bd = sorted(merged.values(), key=lambda x: abs(x["score"]), reverse=True)
                    for x in bd: x["score"] = round(x["score"], 1)
                    opinions.append({
                        "id": op.get("target_pawn_id"),
                        "name": name,
                        "opinion": round(val, 1),
                        "breakdown": bd,
                    })
                opinions.sort(key=lambda o: abs(o["opinion"]), reverse=True)
        except Exception as e:
            print("opinions err:", e)

        si = c.get("social_info", {}) or {}
        social = {
            "relations": si.get("direct_relations") or [],
            "children": si.get("children_count", 0),
            "opinions": opinions,
        }

        mi = c.get("colonist_medical_info", {}) or {}
        hediffs_raw = mi.get("hediffs") or []

        pain_from_hediffs = 0.0
        for h in hediffs_raw:
            try: pain_from_hediffs += float(h.get("pain_offset", 0) or 0)
            except Exception: pass

        cap_data = fetch_capacities(pawn_id) if pawn_id is not None else None
        capacities = (cap_data or {}).get("capacities") or {}
        pain_total = pain_from_hediffs
        if cap_data is not None and cap_data.get("pain") is not None:
            try: pain_total = float(cap_data.get("pain"))
            except Exception: pass
        pain_total = round(pain_total, 3)

        consciousness = mi.get("consciousness", 1.0)
        moving = mi.get("moving", 1.0)
        if capacities.get("Consciousness") is not None:
            consciousness = capacities.get("Consciousness")
        if capacities.get("Moving") is not None:
            moving = capacities.get("Moving")

        medical = {
            "is_dead": bool(mi.get("is_dead", False)),
            "is_downed": bool(mi.get("is_downed", False)),
            "consciousness": round(float(consciousness or 0), 2),
            "moving": round(float(moving or 0), 2),
            "health": round(float(mi.get("health", 1.0) or 0), 2),
            "pain": pain_total,
            "pain_label": pain_label_for(pain_total),
            "is_self_tend_allowed": bool(mi.get("is_self_tend_allowed", False)),
            "medical_policy_id": mi.get("medical_policy_id"),
            "capacities": capacities,
            "hediffs": hediffs_raw,
        }

        needs = {
            "sleep": round(float(c.get("sleep", 0) or 0), 2),
            "comfort": round(float(c.get("comfort", 0) or 0), 2),
            "beauty": round(float(c.get("beauty", 0) or 0), 2),
            "joy": round(float(c.get("joy", 0) or 0), 2),
            "energy": round(float(c.get("energy", 0) or 0), 2),
            "drugs_desire": round(float(c.get("drugs_desire", 0) or 0), 2),
            "surrounding_beauty": round(float(c.get("surrounding_beauty", 0) or 0), 2),
            "fresh_air": round(float(c.get("fresh_air", 0) or 0), 2),
        }

        md = c.get("mood_details", {}) or {}
        factors = md.get("factors") or []
        factors_sorted = sorted(
            factors, key=lambda f: abs(f.get("mood_offset", 0) or 0), reverse=True
        )[:8]
        mood_details = {
            "level": round(float(md.get("current_level", ci.get("mood", 0.5)) or 0), 2),
            "target": round(float(md.get("target_level", 0.5) or 0), 2),
            "total_offset": md.get("total_thought_offset", 0) or 0,
            "factors": [
                {
                    "label": f.get("label", ""),
                    "description": f.get("description", ""),
                    "offset": f.get("mood_offset", 0),
                    "kind": f.get("kind", ""),
                }
                for f in factors_sorted
            ],
        }

        return {
            "id": pawn_id,
            "name": ci.get("name", "?"),
            "gender": ci.get("gender", ""),
            "age": ci.get("age", 0),
            "job": wi.get("current_job") or "",
            "health": round(float(ci.get("health", 1.0) or 0), 2),
            "mood": round(float(ci.get("mood", 0.5) or 0), 2),
            "prio": prio,
            "skills": skills,
            "traits": traits,
            "social": social,
            "medical": medical,
            "needs": needs,
            "mood_details": mood_details,
        }
    except Exception as e:
        print("simplify err:", e)
        traceback.print_exc()
        return None


def fetch_work_types():
    r = curl_get("/work-list")
    if not r or not r.get("success"): return []
    data = r.get("data")
    if isinstance(data, dict):
        arr = data.get("work")
        if isinstance(arr, list):
            return [str(w) for w in arr if w]
    return []


def fetch_colonists_detailed():
    r = curl_get("/colonists/detailed")
    if not r or not r.get("success"): return []
    data = r.get("data")
    if isinstance(data, dict):
        data = data.get("colonists") or data.get("items") or []
    return data or []


def build_state(work_types):
    colonists_raw = fetch_colonists_detailed()
    colonists = []
    for c in colonists_raw:
        s = simplify_colonist(c)
        if s: colonists.append(s)

    gs = curl_get("/game/state") or {}
    dt = curl_get("/datetime") or {}
    we = curl_get("/map/weather") or {}
    al = curl_get("/ui/alerts") or {}

    al_data = al.get("data") if isinstance(al, dict) else None
    if isinstance(al_data, dict):
        alerts = al_data.get("alerts") or al_data.get("items") or []
    elif isinstance(al_data, list):
        alerts = al_data
    else:
        alerts = []

    return {
        "ok": True,
        "colonists": colonists,
        "work_types": work_types,
        "datetime": (dt.get("data") if isinstance(dt, dict) else {}) or {},
        "weather": (we.get("data") if isinstance(we, dict) else {}) or {},
        "alerts": alerts,
        "game": (gs.get("data") if isinstance(gs, dict) else {}) or {},
    }


def handle_command(payload):
    cmd = (payload or {}).get("cmd", "")

    if cmd == "work-priority":
        packed = int(payload.get("packed", 0))
        pawn_id = packed // 1000
        rem = packed % 1000
        work_idx = rem // 10
        priority = rem % 10
        work_types = fetch_work_types()
        if work_idx < 0 or work_idx >= len(work_types):
            return {"ok": False, "error": f"work_idx {work_idx} вне диапазона"}
        work_name = work_types[work_idx]
        r = curl_post("/colonist/work-priority", {
            "id": pawn_id, "work": work_name, "priority": priority,
        })
        return {"ok": True, "sent": {"id": pawn_id, "work": work_name, "priority": priority}, "resp": r}

    if cmd == "speed":
        v = int(payload.get("value", 0))
        resp = curl_post_query(f"/game/speed?speed={v}")
        return {"ok": bool(resp and resp.get("success")), "resp": resp}

    if cmd == "step":
        ticks = int(payload.get("ticks", 60))
        r = curl_post("/game/step", {"ticks": ticks})
        return {"ok": bool(r and r.get("success")), "resp": r}

    if cmd == "save":
        r = curl_post("/game/save", {})
        return {"ok": bool(r and r.get("success")), "resp": r}

    return {"ok": False, "error": f"unknown cmd: {cmd}"}


class CmdHandler(BaseHTTPRequestHandler):
    def log_message(self, *args): pass

    def do_POST(self):
        try:
            length = int(self.headers.get("Content-Length", "0") or "0")
            raw = self.rfile.read(length) if length else b"{}"
            payload = json.loads(raw.decode("utf-8", errors="replace") or "{}")
            result = handle_command(payload)
            body = json.dumps(result, ensure_ascii=False).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except Exception as e:
            traceback.print_exc()
            err = json.dumps({"ok": False, "error": str(e)}).encode("utf-8")
            try:
                self.send_response(500)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(err)))
                self.end_headers()
                self.wfile.write(err)
            except Exception: pass


def start_cmd_server():
    srv = ThreadingHTTPServer(("127.0.0.1", CMD_PORT), CmdHandler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    print(f"cmd server on 127.0.0.1:{CMD_PORT}")
    return srv


def main():
    print("rim_watch started")
    start_cmd_server()
    check_health_api()

    work_types = []
    wt_last = 0.0
    health_check_last = 0.0
    rimapi_fail_count = 0

    while True:
        try:
            now = time.time()
            if now - health_check_last > 30.0:
                check_health_api()
                health_check_last = now

            probe = curl_get("/version")
            if not probe or not probe.get("success"):
                rimapi_fail_count += 1
                if rimapi_fail_count >= RIMAPI_FAIL_LIMIT:
                    print(f"RIMAPI недоступен {RIMAPI_FAIL_LIMIT * POLL_INTERVAL} сек — выходим")
                    sys.exit(0)
                time.sleep(POLL_INTERVAL)
                continue
            rimapi_fail_count = 0

            if not work_types or now - wt_last > 60.0:
                wt = fetch_work_types()
                if wt:
                    work_types = wt
                    wt_last = now
                    print("work_types loaded:", len(work_types))

            state = build_state(work_types)
            ok = push_to_phonebox(state)
            print("pushed:", len(state["colonists"]), "colonists, ok=%s, health=%s" % (ok, _health_available))
        except Exception as e:
            print("loop err:", e)
            traceback.print_exc()

        time.sleep(POLL_INTERVAL)


if __name__ == "__main__":
    try: main()
    except KeyboardInterrupt: print("stopped")
    except Exception as e:
        print("fatal:", e); traceback.print_exc(); sys.exit(1)